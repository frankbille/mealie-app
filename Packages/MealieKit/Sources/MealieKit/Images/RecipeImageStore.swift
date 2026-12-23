import CoreGraphics
import Foundation
import ImageIO
import os

public enum RecipeImageSize: Sendable { case thumbnail, full }

/// Memory + disk cache for recipe photos, decoded and downsampled off the main thread.
///
/// Files live in Application Support (iOS purges Caches) so photos stay available offline.
public final class RecipeImageStore: Sendable {
    let directory: URL?
    let client: APIClient?
    let memory = MemoryCache()
    let state = OSAllocatedUnfairLock(initialState: State())
    let network: NetworkPolicy
    /// Progress of the up-front download; see `startSync`.
    let syncStates: AsyncStream<ImageSyncState>
    let syncContinuation: AsyncStream<ImageSyncState>.Continuation

    /// Memory-only, for previews.
    init() {
        directory = nil; client = nil; network = NetworkPolicy(monitoring: false)
        (syncStates, syncContinuation) = AsyncStream.makeStream(of: ImageSyncState.self, bufferingPolicy: .bufferingNewest(1))
    }

    init(directory: URL, client: APIClient, network: NetworkPolicy = NetworkPolicy()) {
        self.directory = directory
        self.client = client
        self.network = network
        (syncStates, syncContinuation) = AsyncStream.makeStream(of: ImageSyncState.self, bufferingPolicy: .bufferingNewest(1))
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var url = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    deinit { network.stop(); syncContinuation.finish(); state.withLock { $0.sync?.cancel() } }

    struct State: Sendable {
        var decoding: [String: Task<CGImage?, Never>] = [:]
        var downloading: [String: Task<ImageFetch, Never>] = [:]
        var sync: Task<Void, Never>?
        var generation = 0
    }

    private static let maxPixels: [RecipeImageSize: Int] = [.thumbnail: 600, .full: 1600]

    /// Already-decoded image, for flicker-free first frames while scrolling.
    /// For `.full`, a decoded thumbnail stands in until the full image is loaded.
    public func cachedImage(for id: UUID, version: String?, size: RecipeImageSize) -> CGImage? {
        memory[Self.key(id, version, size)] ?? (size == .full ? memory[Self.key(id, version, .thumbnail)] : nil)
    }

    /// Memory, then disk, then network. Nil if there is no photo or it is unavailable offline;
    /// `.full` falls back to the thumbnail when only that is available.
    public func image(for id: UUID, version: String?, size: RecipeImageSize) async -> CGImage? {
        guard version != nil else { return nil }
        let key = Self.key(id, version, size)
        if let hit = memory[key] { return hit }
        let task: Task<CGImage?, Never> = state.withLock { s in
            if let running = s.decoding[key] { return running }
            let task = Task { [self] in
                let image = await load(id, version, size)
                self.state.withLock { _ = $0.decoding.removeValue(forKey: key) }
                return image
            }
            s.decoding[key] = task
            return task
        }
        return await task.value
    }

    // MARK: Loading

    private func load(_ id: UUID, _ version: String?, _ size: RecipeImageSize) async -> CGImage? {
        guard directory != nil else { return nil }
        if size == .full {
            let onDisk = exists(file(id, version, .full)) ? true : await download(id, version, .full) == .stored
            if onDisk {
                if let image = Self.decode(file(id, version, .full), maxPixels: Self.maxPixels[.full] ?? 1600) { memory[Self.key(id, version, .full)] = image; return image }
            }
            if let thumbnail = memory[Self.key(id, version, .thumbnail)] { return thumbnail }
        }
        if !exists(file(id, version, .thumbnail)) { _ = await download(id, version, .thumbnail) }
        guard let image = Self.decode(file(id, version, .thumbnail), maxPixels: Self.maxPixels[.thumbnail] ?? 600) else { return nil }
        memory[Self.key(id, version, .thumbnail)] = image
        return image
    }

    static func decode(_ url: URL?, maxPixels: Int) -> CGImage? {
        guard let url, let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    // MARK: Disk

    private static func key(_ id: UUID, _ version: String?, _ size: RecipeImageSize) -> String {
        "\(id.uuidString)_\(version ?? "0")_\(size == .full ? "full" : "min")"
    }

    private func file(_ id: UUID, _ version: String?, _ size: RecipeImageSize, ext: String = "webp") -> URL? {
        directory?.appending(path: Self.key(id, version, size) + "." + ext)
    }

    private func exists(_ url: URL?) -> Bool { url.map { FileManager.default.fileExists(atPath: $0.path) } ?? false }

    func needsPhoto(_ id: UUID, _ version: String, _ size: RecipeImageSize) -> Bool {
        !exists(file(id, version, size)) && !exists(file(id, version, size, ext: "404"))
    }

    /// Concurrent requests for one file share a download.
    func shared(_ key: String, _ work: @escaping @Sendable () async -> ImageFetch) async -> ImageFetch {
        let task: Task<ImageFetch, Never> = state.withLock { s in
            if let running = s.downloading[key] { return running }
            let task = Task { [self] in
                let result = await work()
                self.state.withLock { _ = $0.downloading.removeValue(forKey: key) }
                return result
            }
            s.downloading[key] = task
            return task
        }
        return await task.value
    }

    /// Ensures the file is on disk; a 404 is remembered per version.
    @discardableResult
    func download(_ id: UUID, _ version: String?, _ size: RecipeImageSize) async -> ImageFetch {
        guard let client, let target = file(id, version, size), !exists(file(id, version, size, ext: "404")) else { return .missing }
        if exists(target) { return .stored }
        return await shared(Self.key(id, version, size)) { [self] in
            let name = size == .full ? "original" : "min-original"
            do {
                let data = try await client.send("/api/media/recipes/\(id.uuidString.lowercased())/images/\(name).webp",
                                                 query: version.map { [.init(name: "version", value: $0)] } ?? []).data
                guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else { return .failed }
                try data.write(to: target, options: .atomic)
                removeOtherVersions(of: id, keeping: version)
                return .stored
            } catch MealieError.notFound {
                if let marker = file(id, version, size, ext: "404") { try? Data().write(to: marker) }
                return .missing
            } catch let error as MealieError where error.stopsSync { return .unreachable }
            catch { return .failed }
        }
    }

    private func removeOtherVersions(of id: UUID, keeping version: String?) {
        guard let directory, let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        let prefix = id.uuidString + "_", keep = prefix + (version ?? "0") + "_"
        for name in names where name.hasPrefix(prefix) && !name.hasPrefix(keep) && !name.hasPrefix(prefix + "step-") {
            try? FileManager.default.removeItem(at: directory.appending(path: name))
        }
    }

}

/// NSCache holds decoded images by byte cost, so memory use stays bounded however large the library is.
final class MemoryCache: @unchecked Sendable {
    private let cache = NSCache<NSString, CGImageBox>()
    init() { cache.totalCostLimit = 96 * 1024 * 1024; cache.countLimit = 600 }
    subscript(key: String) -> CGImage? {
        get { cache.object(forKey: key as NSString)?.image }
        set {
            guard let image = newValue else { cache.removeObject(forKey: key as NSString); return }
            cache.setObject(CGImageBox(image), forKey: key as NSString, cost: image.width * image.height * 4)
        }
    }
}

private final class CGImageBox { let image: CGImage; init(_ image: CGImage) { self.image = image } }
