import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import MealieKit

private func pngData(side: Int) -> Data {
    let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    context?.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    context?.fill(CGRect(x: 0, y: 0, width: side, height: side))
    let data = NSMutableData()
    guard let image = context?.makeImage(), let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return Data() }
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
    return data as Data
}

@Suite(.serialized) struct ImageStoreTests {
    private func makeStore(host: String, handler: @escaping @Sendable (URLRequest) -> MockResponse) -> (RecipeImageStore, URL) {
        MockURLProtocol.register(host: host, handler)
        let dir = FileManager.default.temporaryDirectory.appending(path: "mealie-img-\(UUID().uuidString)")
        let client = APIClient(baseURL: URL(string: "http://\(host)")!, token: "t", protocols: [MockURLProtocol.self])
        return (RecipeImageStore(directory: dir, client: client), dir)
    }

    @Test func downsamplesCoalescesAndCaches() async throws {
        let host = "img\(UUID().uuidString.prefix(6).lowercased()).test"
        let hits = LockedArray<String>()
        let png = pngData(side: 2000)
        let (store, dir) = makeStore(host: host) { request in
            hits.append(request.url?.path ?? "")
            return MockResponse(headers: ["Content-Type": "image/webp"], body: png)
        }
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = UUID()
        async let a = store.image(for: id, version: "v1", size: .thumbnail)
        async let b = store.image(for: id, version: "v1", size: .thumbnail)
        let (first, second) = await (a, b)
        let thumb = try #require(first)
        #expect(second != nil && hits.values.count == 1)
        #expect(max(thumb.width, thumb.height) == 600)
        #expect(store.cachedImage(for: id, version: "v1", size: .thumbnail) != nil)
        let full = try #require(await store.image(for: id, version: "v1", size: .full))
        #expect(max(full.width, full.height) == 1600)
        #expect(hits.values.last?.hasSuffix("/original.webp") == true)
        // A new photo version replaces the old files.
        _ = await store.image(for: id, version: "v2", size: .thumbnail)
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(files.allSatisfy { $0.contains("_v2_") } && !files.isEmpty)
    }

    @Test func missingPhotoIsRememberedAndOfflineFullFallsBackToThumbnail() async throws {
        let host = "img\(UUID().uuidString.prefix(6).lowercased()).test"
        let count = LockedArray<String>()
        let png = pngData(side: 300)
        let (store, dir) = makeStore(host: host) { request in
            count.append(request.url?.path ?? "")
            return request.url?.path.contains("/gone/") == true || request.url?.path.contains("original.webp") == true && !request.url!.path.contains("min-")
                ? .notFound : MockResponse(body: png)
        }
        defer { try? FileManager.default.removeItem(at: dir) }
        let ghost = UUID()
        #expect(await store.image(for: ghost, version: nil, size: .thumbnail) == nil) // no version means no photo, no request
        #expect(count.values.isEmpty)
        let id = UUID()
        let image = await store.image(for: id, version: "v1", size: .full) // full 404s, thumbnail works
        #expect(image != nil)
        let before = count.values.count
        _ = await store.image(for: id, version: "v1", size: .full)
        #expect(count.values.count == before) // memory hit, and the 404 is remembered
    }
}
