import CoreGraphics
import Foundation
import ImageIO
import Network
import os

public enum RecipeImageSize: Sendable { case thumbnail, full }

/// Memory + disk cache for recipe photos, decoded and downsampled off the main thread.
///
/// Files live in Application Support (iOS purges Caches) so photos stay available offline.
public final class RecipeImageStore: Sendable {
    private struct State: Sendable {
        var decoding: [String: Task<CGImage?, Never>] = [:]
        var downloading: [String: Task<Bool, Never>] = [:]
        var prefetch: Task<Void, Never>?
    }

    private let directory: URL?
    private let client: APIClient?
    private let memory = MemoryCache()
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let network = NetworkPolicy()

    /// Memory-only, for previews.
    init() { directory = nil; client = nil }

    init(directory: URL, client: APIClient) {
        self.directory = directory
        self.client = client
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var url = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    deinit { network.stop(); state.withLock { $0.prefetch?.cancel() } }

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
            let onDisk = exists(file(id, version, .full)) ? true : await download(id, version, .full)
            if onDisk {
                if let image = decode(file(id, version, .full), .full) { memory[Self.key(id, version, .full)] = image; return image }
            }
            if let thumbnail = memory[Self.key(id, version, .thumbnail)] { return thumbnail }
        }
        if !exists(file(id, version, .thumbnail)) { _ = await download(id, version, .thumbnail) }
        guard let image = decode(file(id, version, .thumbnail), .thumbnail) else { return nil }
        memory[Self.key(id, version, .thumbnail)] = image
        return image
    }

    private func decode(_ url: URL?, _ size: RecipeImageSize) -> CGImage? {
        guard let url, let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: Self.maxPixels[size] ?? 600,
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

    /// Ensures the file is on disk. Identical concurrent requests share one download; a 404 is remembered per version.
    @discardableResult
    func download(_ id: UUID, _ version: String?, _ size: RecipeImageSize) async -> Bool {
        let key = Self.key(id, version, size)
        guard let client, let target = file(id, version, size), !exists(file(id, version, size, ext: "404")) else { return false }
        if exists(target) { return true }
        let task: Task<Bool, Never> = state.withLock { s in
            if let running = s.downloading[key] { return running }
            let task = Task { [self] in
                defer { self.state.withLock { _ = $0.downloading.removeValue(forKey: key) } }
                let name = size == .full ? "original" : "min-original"
                do {
                    let data = try await client.send("/api/media/recipes/\(id.uuidString.lowercased())/images/\(name).webp",
                                                     query: version.map { [.init(name: "version", value: $0)] } ?? []).data
                    guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else { return false }
                    try data.write(to: target, options: .atomic)
                    removeOtherVersions(of: id, keeping: version)
                    return true
                } catch MealieError.notFound {
                    if let marker = file(id, version, size, ext: "404") { try? Data().write(to: marker) }
                    return false
                } catch { return false }
            }
            s.downloading[key] = task
            return task
        }
        return await task.value
    }

    private func removeOtherVersions(of id: UUID, keeping version: String?) {
        guard let directory, let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        let prefix = id.uuidString + "_", keep = prefix + (version ?? "0") + "_"
        for name in names where name.hasPrefix(prefix) && !name.hasPrefix(keep) {
            try? FileManager.default.removeItem(at: directory.appending(path: name))
        }
    }

    // MARK: Prefetch

    /// Downloads thumbnails for the library, then full photos when allowed. Resumable: existing files are skipped.
    func startPrefetch(_ recipes: [RecipeSummary], includeFull: Bool) {
        guard directory != nil else { return }
        let task = Task(priority: .utility) { [self] in
            removeOrphans(keeping: Set(recipes.map(\.id)))
            await fetchAll(recipes, .thumbnail, requireCheapNetwork: false)
            if includeFull { await fetchAll(recipes, .full, requireCheapNetwork: true) }
        }
        state.withLock { $0.prefetch?.cancel(); $0.prefetch = task }
    }

    func stopPrefetch() { state.withLock { $0.prefetch?.cancel(); $0.prefetch = nil } }

    private func fetchAll(_ recipes: [RecipeSummary], _ size: RecipeImageSize, requireCheapNetwork: Bool) async {
        let todo = recipes.filter { r in
            r.imageVersion != nil && !exists(file(r.id, r.imageVersion, size)) && !exists(file(r.id, r.imageVersion, size, ext: "404"))
        }
        await withTaskGroup(of: Void.self) { group in
            var iterator = todo.makeIterator()
            func next() {
                guard !Task.isCancelled, !(requireCheapNetwork && network.isExpensive), let r = iterator.next() else { return }
                group.addTask { [self] in await download(r.id, r.imageVersion, size) }
            }
            for _ in 0..<4 { next() }
            while await group.next() != nil { next() }
        }
    }

    private func removeOrphans(keeping ids: Set<UUID>) {
        guard let directory, let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        for name in names {
            guard let id = UUID(uuidString: String(name.prefix(36))), !ids.contains(id) else { continue }
            try? FileManager.default.removeItem(at: directory.appending(path: name))
        }
    }
}

/// NSCache holds decoded images by byte cost, so memory use stays bounded however large the library is.
private final class MemoryCache: @unchecked Sendable {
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

/// Tracks whether the current network is expensive (cellular, hotspot) or in Low Data Mode.
private final class NetworkPolicy: Sendable {
    private let monitor = NWPathMonitor()
    private let flag = OSAllocatedUnfairLock(initialState: false)
    init() {
        let flag = flag
        monitor.pathUpdateHandler = { path in flag.withLock { $0 = path.isExpensive || path.isConstrained } }
        monitor.start(queue: DispatchQueue(label: "mealie.network-policy", qos: .utility))
    }
    var isExpensive: Bool { flag.withLock { $0 } }
    func stop() { monitor.cancel() }
}
