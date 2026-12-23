import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A picture inside a recipe's step or note text.
public struct StepImageRef: Hashable, Sendable {
    public var recipeID: UUID
    /// The address as written in the text.
    public var source: String
    /// The recipe's last change; a cached copy older than this is fetched again.
    public var updatedAt: Date?
    public init(recipeID: UUID, source: String, updatedAt: Date? = nil) {
        self.recipeID = recipeID; self.source = source; self.updatedAt = updatedAt
    }
}

/// Where a picture is loaded from.
enum ImageLocation: Equatable {
    /// A Mealie media file: always from the account's current server, with its credentials.
    case server(path: String, query: [URLQueryItem])
    /// Any other web address: fetched without any credentials or Mealie headers.
    case external(URL)
    case inline(Data)

    static func of(_ source: String, serverScheme: String = "https") -> ImageLocation? {
        if source.lowercased().hasPrefix("data:") {
            guard source.lowercased().hasPrefix("data:image/"), source.utf8.count < 8_000_000,
                  let comma = source.firstIndex(of: ","), source[..<comma].lowercased().hasSuffix(";base64"),
                  let data = Data(base64Encoded: String(source[source.index(after: comma)...]), options: .ignoreUnknownCharacters)
            else { return nil }
            return .inline(data)
        }
        guard let url = URL(string: source), var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let scheme = components.scheme?.lowercased()
        guard scheme == nil || scheme == "http" || scheme == "https" else { return nil }
        var path = components.percentEncodedPath
        if scheme == nil, components.host == nil, !path.hasPrefix("/") { path = "/" + path }
        if let media = path.range(of: "/api/media/recipes/") {
            let rest = String(path[media.lowerBound...])
            guard !(rest.removingPercentEncoding ?? rest).components(separatedBy: "/").contains("..") else { return nil }
            return .server(path: rest, query: components.queryItems ?? [])
        }
        guard components.host?.isEmpty == false else { return nil }
        if components.scheme == nil { components.scheme = serverScheme }
        return components.url.map(ImageLocation.external)
    }
}

extension RecipeImageStore {
    /// Step pictures are stored no larger than this.
    static let storedStepPixels = 2048
    private static let largestDownload = 25_000_000

    // MARK: Reading

    /// Already-decoded picture, for a first frame without a placeholder.
    public func cachedStepImage(_ ref: StepImageRef) -> CGImage? { memory[Self.stepKey(ref)] }

    /// Pixel size if the picture is on this device, so the layout is right before it is decoded. Reads only the header.
    public func stepImageSize(_ ref: StepImageRef) -> CGSize? {
        if let image = cachedStepImage(ref) { return CGSize(width: image.width, height: image.height) }
        guard let url = stepFile(ref), let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Double, let height = properties[kCGImagePropertyPixelHeight] as? Double
        else { return nil }
        let rotated = (properties[kCGImagePropertyOrientation] as? Int ?? 1) > 4
        return rotated ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    /// Memory, then disk (however old), then network. Nil if unavailable.
    public func stepImage(_ ref: StepImageRef) async -> CGImage? {
        if let hit = cachedStepImage(ref) { return hit }
        guard let file = stepFile(ref) else { return nil }
        if !FileManager.default.fileExists(atPath: file.path) {
            guard await downloadStep(ref) == .stored else { return nil }
        }
        return await decodeStep(ref)
    }

    /// Fetches a picture again when the recipe changed after it was saved. Nil unless there is a new one to show;
    /// the old copy stays whenever that fails.
    public func refreshStepImage(_ ref: StepImageRef) async -> CGImage? {
        guard isStale(ref), await downloadStep(ref) == .stored else { return nil }
        return await decodeStep(ref)
    }

    private func decodeStep(_ ref: StepImageRef) async -> CGImage? {
        let file = stepFile(ref)
        let image = await Task.detached(priority: .userInitiated) { Self.decode(file, maxPixels: Self.storedStepPixels) }.value
        if let image { memory[Self.stepKey(ref)] = image }
        return image
    }

    // MARK: Disk

    /// Starts with the recipe's id, like the photos, so pictures of deleted recipes are removed with them.
    static func stepName(_ source: String) -> String {
        "step-" + SHA256.hash(data: Data(source.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
    }

    static func stepKey(_ ref: StepImageRef) -> String { "\(ref.recipeID.uuidString)_\(stepName(ref.source))" }

    func stepFile(_ ref: StepImageRef, ext: String = "img") -> URL? { directory?.appending(path: Self.stepKey(ref) + "." + ext) }

    /// The file's date is the recipe change it was downloaded for, so the server's and the device's clocks never meet.
    private func isOlder(_ url: URL?, than updatedAt: Date?) -> Bool {
        guard let url, let updatedAt,
              let saved = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date else { return false }
        return updatedAt.timeIntervalSince(saved) > 0.5
    }

    private func stamp(_ url: URL, _ date: Date?) {
        if let date { try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path) }
    }

    func isStale(_ ref: StepImageRef) -> Bool { isOlder(stepFile(ref), than: ref.updatedAt) }

    /// Not on disk or outdated, and not known to be gone.
    func needsDownload(_ ref: StepImageRef) -> Bool {
        guard let client, let file = stepFile(ref), let marker = stepFile(ref, ext: "404"),
              ImageLocation.of(ref.source, serverScheme: client.baseURL.scheme ?? "https") != nil else { return false }
        if FileManager.default.fileExists(atPath: file.path) { return isStale(ref) }
        return !FileManager.default.fileExists(atPath: marker.path) || isOlder(marker, than: ref.updatedAt)
    }

    /// Removes the pictures a recipe no longer refers to.
    func removeStepImages(of id: UUID, keeping sources: [String]) {
        guard let directory, let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        let prefix = "\(id.uuidString)_step-", keep = Set(sources.map { "\(id.uuidString)_\(Self.stepName($0))" })
        for name in names where name.hasPrefix(prefix) && !keep.contains(String(name.prefix { $0 != "." })) {
            try? FileManager.default.removeItem(at: directory.appending(path: name))
        }
    }

    // MARK: Downloading

    /// Identical concurrent requests share one download.
    func downloadStep(_ ref: StepImageRef) async -> ImageFetch {
        guard let client, stepFile(ref) != nil, needsDownload(ref) else {
            return stepFile(ref).map { FileManager.default.fileExists(atPath: $0.path) } == true ? .stored : .missing
        }
        return await shared(Self.stepKey(ref)) { [self] in await fetchStep(ref, client: client) }
    }

    private func fetchStep(_ ref: StepImageRef, client: APIClient) async -> ImageFetch {
        guard let file = stepFile(ref), let marker = stepFile(ref, ext: "404"),
              let location = ImageLocation.of(ref.source, serverScheme: client.baseURL.scheme ?? "https") else { return .missing }
        /// There is no usable picture at this address; ask again only when the recipe changes. An old copy stays.
        func missing() -> ImageFetch {
            if FileManager.default.fileExists(atPath: file.path) { stamp(file, ref.updatedAt) }
            else { try? Data().write(to: marker); stamp(marker, ref.updatedAt) }
            return .missing
        }
        let data: Data
        switch location {
        case .inline(let inline): data = inline
        case .server(let path, let query):
            do { data = try await client.send(path, query: query).data }
            catch MealieError.notFound { return missing() }
            catch let error as MealieError where error.stopsSync { return .unreachable }
            catch { return .failed }
        case .external(let url):
            do {
                let (body, status) = try await client.external(url, limit: Self.largestDownload)
                if (400..<500).contains(status) { return missing() }
                guard (200..<300).contains(status) else { return .failed }
                guard let body else { return missing() }
                data = body
            } catch let error as URLError where error.code == .notConnectedToInternet { return .unreachable }
            catch { return .failed }
        }
        guard data.count <= Self.largestDownload, let stored = Self.sizeLimited(data) else { return missing() }
        do { try stored.write(to: file, options: .atomic) } catch { return .failed }
        stamp(file, ref.updatedAt)
        try? FileManager.default.removeItem(at: marker)
        memory[Self.stepKey(ref)] = nil
        return .stored
    }

    /// The data as is when small enough, else scaled down; nil if it is not an image.
    static func sizeLimited(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        if max(width, height) <= storedStepPixels, data.count <= 1_500_000 { return data }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: storedStepPixels]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let opaque = !(properties[kCGImagePropertyHasAlpha] as? Bool ?? false)
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, (opaque ? UTType.jpeg : UTType.png).identifier as CFString, 1, nil) else { return data }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? out as Data : data
    }
}
