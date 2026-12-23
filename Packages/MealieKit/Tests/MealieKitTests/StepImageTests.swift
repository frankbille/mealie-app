import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import MealieKit

private func png(width: Int, height: Int, gray: CGFloat = 0.5) -> Data {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    context?.setFillColor(CGColor(red: gray, green: gray, blue: gray, alpha: 1))
    context?.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let data = NSMutableData()
    guard let image = context?.makeImage(), let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return Data() }
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
    return data as Data
}

private func mealieTag(_ recipe: UUID, _ file: String = "a.png") -> String {
    "<img src=\"/api/media/recipes/\(recipe.uuidString.lowercased())/assets/\(file)\" height=\"100%\" width=\"100%\"/>"
}

private func randomHost(_ prefix: String) -> String { "\(prefix)\(UUID().uuidString.prefix(8).lowercased()).test" }

struct StepImageParsingTests {
    @Test func htmlAndMarkdownImagesBecomeBlocksInOrder() {
        let text = """
        Fold it.<img width='100%' alt='Folded &amp; shaped' src='/api/media/recipes/x/assets/a.png?v=1&amp;w=2'> Then rest.
        - Cut ![the cuts](https://example.com/b%20(1).jpg "title")
        - <IMG height="100%" SRC="c.png"/>
        [![linked](d.png)](https://example.com)
        """
        #expect(MarkdownBlocks.parse(text) == [
            .paragraph("Fold it."), .image(source: "/api/media/recipes/x/assets/a.png?v=1&w=2", alt: "Folded & shaped"), .paragraph("Then rest."),
            .bullet("Cut"), .image(source: "https://example.com/b%20(1).jpg", alt: "the cuts"),
            .image(source: "c.png", alt: ""), .image(source: "d.png", alt: "linked"),
        ])
        #expect(MarkdownBlocks.imageSources(text).count == 4)
    }

    @Test func plainAndCleanTextCarryNoMarkupOrAddresses() {
        let text = "Bake <img data-src=\"nope\" src=\"/api/media/recipes/x/assets/10 min.png\"> for [a while](https://example.com/20-minutes) ![30 minutes](y.png)"
        for result in [MarkdownBlocks.plain(text), MarkdownBlocks.clean(text)] {
            #expect(!result.contains("img") && !result.contains("api") && !result.contains(".png") && !result.contains("\u{E000}"))
        }
        #expect(!MarkdownBlocks.plain(text).contains("example.com"))
        #expect(StepTimerParser.timers(in: MarkdownBlocks.clean(text)).isEmpty || MarkdownBlocks.clean(text).contains("20-minutes"))
        #expect(MarkdownBlocks.imageSources(text) == ["/api/media/recipes/x/assets/10 min.png", "y.png"])
    }

    @Test func aStepWithOnlyAPictureIsNotEmpty() {
        #expect(MarkdownBlocks.parse("<p><img src=\"a.png\"></p>") == [.image(source: "a.png", alt: "")])
        #expect(MarkdownBlocks.plain("<img src=\"a.png\">").isEmpty)
        #expect(MarkdownBlocks.parse("<img alt=\"no address\">").isEmpty)
    }

    @Test func addressesResolve() {
        func location(_ s: String) -> ImageLocation? { ImageLocation.of(s) }
        let media = ImageLocation.server(path: "/api/media/recipes/x/assets/a.png", query: [])
        #expect(location("/api/media/recipes/x/assets/a.png") == media)
        #expect(location("api/media/recipes/x/assets/a.png") == media)
        #expect(location("http://localhost:9000/api/media/recipes/x/assets/a.png") == media)
        #expect(location("https://old.example.com/mealie/api/media/recipes/x/assets/a.png") == media)
        #expect(location("/api/media/recipes/x/assets/my photo.png") == .server(path: "/api/media/recipes/x/assets/my%20photo.png", query: []))
        #expect(location("https://cdn.example.com/a.png") == .external(URL(string: "https://cdn.example.com/a.png")!))
        #expect(location("//cdn.example.com/a.png") == .external(URL(string: "https://cdn.example.com/a.png")!))
        #expect(location("data:image/png;base64,aGVq") == .inline(Data("hej".utf8)))
        for ignored in ["ftp://example.com/a.png", "file:///etc/passwd", "javascript:alert(1)", "a.png", "/static/a.png",
                        "/api/media/recipes/../../users/self", "/api/media/recipes/%2e%2e/x", "data:text/html;base64,aGVq"] {
            #expect(location(ignored) == nil, "\(ignored)")
        }
    }
}

@Suite(.serialized) struct StepImageStoreTests {
    private let host = randomHost("srv"), foreign = randomHost("cdn")
    private let requests = LockedArray<URLRequest>()

    private func makeStore(headers: [HTTPHeader] = [], network: NetworkPolicy = NetworkPolicy(monitoring: false),
                           handler: @escaping @Sendable (URLRequest) -> MockResponse) -> (RecipeImageStore, URL) {
        let requests = requests
        for name in [host, foreign] {
            MockURLProtocol.register(host: name) { request in requests.append(request); return handler(request) }
        }
        let dir = FileManager.default.temporaryDirectory.appending(path: "mealie-step-\(UUID().uuidString)")
        let client = APIClient(baseURL: URL(string: "http://\(host)/mealie")!, headers: headers, token: "secret-token", protocols: [MockURLProtocol.self])
        return (RecipeImageStore(directory: dir, client: client, network: network), dir)
    }

    private func files(_ dir: URL) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted() }

    @Test func mealieFilesComeFromTheCurrentServerAndForeignOnesGetNoCredentials() async throws {
        let data = png(width: 3000, height: 1500)
        let (store, dir) = makeStore(headers: [HTTPHeader(name: "CF-Access-Client-Secret", value: "shh")]) { _ in MockResponse(body: data) }
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = UUID()
        let own = StepImageRef(recipeID: id, source: "https://other-name.test/api/media/recipes/\(id)/assets/a.png")
        async let first = store.stepImage(own)
        async let second = store.stepImage(own)
        let (image, again) = await (first, second)
        #expect(again != nil && requests.values.count == 1) // one shared download
        #expect(try #require(image).width == 2048) // stored and shown at a limited size
        #expect(store.stepImageSize(own) == CGSize(width: 2048, height: 1024))
        let request = try #require(requests.values.first)
        #expect(request.url?.host() == host && request.url?.path == "/mealie/api/media/recipes/\(id)/assets/a.png")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer secret-token")

        #expect(await store.stepImage(StepImageRef(recipeID: id, source: "http://\(foreign)/b.png")) != nil)
        let outside = try #require(requests.values.last)
        #expect(outside.url?.host() == foreign)
        #expect(outside.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(outside.value(forHTTPHeaderField: "CF-Access-Client-Secret") == nil)
    }

    @Test func keptOfflineAndRefreshedOnlyWhenTheRecipeIsNewer() async throws {
        let body = OSAllocatedData(png(width: 40, height: 20))
        let (store, dir) = makeStore { _ in body.response }
        defer { try? FileManager.default.removeItem(at: dir) }
        var ref = StepImageRef(recipeID: UUID(), source: "/api/media/recipes/x/assets/a.png", updatedAt: Date(timeIntervalSince1970: 1_000_000))
        #expect(await store.stepImage(ref)?.width == 40)
        body.set(.fail(.notConnectedToInternet))
        let count = requests.values.count
        #expect(await store.stepImage(ref)?.width == 40)
        #expect(await store.refreshStepImage(ref) == nil && requests.values.count == count) // not newer: no request
        ref.updatedAt = Date(timeIntervalSince1970: 2_000_000)
        #expect(await store.refreshStepImage(ref) == nil) // newer but offline: the old one stays
        #expect(await store.stepImage(ref)?.width == 40)
        body.set(.notFound)
        #expect(await store.refreshStepImage(ref) == nil)
        #expect(await store.stepImage(ref)?.width == 40)
        ref.updatedAt = Date(timeIntervalSince1970: 3_000_000)
        body.set(MockResponse(body: png(width: 80, height: 20)))
        #expect(await store.stepImage(ref)?.width == 40) // the old one is shown first
        #expect(await store.refreshStepImage(ref)?.width == 80)
        #expect(await store.stepImage(ref)?.width == 80)
    }

    @Test func missingPicturesAreRememberedUntilTheRecipeChanges() async {
        let (store, dir) = makeStore { _ in .notFound }
        defer { try? FileManager.default.removeItem(at: dir) }
        var ref = StepImageRef(recipeID: UUID(), source: "/api/media/recipes/x/assets/a.png", updatedAt: Date(timeIntervalSince1970: 1_000_000))
        #expect(await store.stepImage(ref) == nil)
        #expect(await store.stepImage(ref) == nil && requests.values.count == 1)
        ref.updatedAt = Date(timeIntervalSince1970: 2_000_000)
        #expect(await store.stepImage(ref) == nil && requests.values.count == 2)
    }

    @Test func cleanupRemovesOnlyWhatIsNoLongerUsed() async throws {
        let data = png(width: 20, height: 20)
        let (store, dir) = makeStore { _ in MockResponse(body: data) }
        defer { try? FileManager.default.removeItem(at: dir) }
        let kept = UUID(), deleted = UUID()
        let refs = ["a.png", "b.png"].map { StepImageRef(recipeID: kept, source: "/api/media/recipes/x/assets/\($0)") }
        for ref in refs + [StepImageRef(recipeID: deleted, source: refs[0].source)] { _ = await store.stepImage(ref) }
        // A new photo version must not take the step pictures with it.
        _ = await store.image(for: kept, version: "v1", size: .thumbnail)
        _ = await store.image(for: kept, version: "v2", size: .thumbnail)
        #expect(files(dir).filter { $0.contains("_step-") }.count == 3)

        let source = refs[0].source
        store.startSync([RecipeSummary(id: kept, slug: "k", name: "K", imageVersion: "v2")], downloads: false,
                        steps: StepImageIndex(all: { [kept: [source]] }, recipe: { _ in [source] }))
        await store.waitForSync()
        #expect(files(dir) == ["\(kept.uuidString)_\(RecipeImageStore.stepName(source)).img", "\(kept.uuidString)_v2_min.webp"].sorted())
        // Without the recipe's text nothing can be said about its pictures, so they stay.
        store.startSync([RecipeSummary(id: kept, slug: "k", name: "K")], downloads: false, steps: StepImageIndex(all: { [:] }, recipe: { _ in nil }))
        await store.waitForSync()
        #expect(files(dir).count == 2)
    }

    @Test func largeImagesWaitForWiFiAndResume() async throws {
        let data = png(width: 20, height: 20)
        let network = NetworkPolicy(monitoring: false)
        network.set(expensive: true)
        let (store, dir) = makeStore(network: network) { _ in MockResponse(body: data) }
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = UUID(), source = "/api/media/recipes/x/assets/a.png"
        let recipes = [RecipeSummary(id: id, slug: "s", name: "S", imageVersion: "v1")]
        let steps = StepImageIndex(all: { [id: [source]] }, recipe: { _ in [source] })
        var states = store.syncStates.makeAsyncIterator()
        store.startSync(recipes, downloads: true, steps: steps)
        var seen = await states.next()
        while seen != .waitingForWiFi { seen = await states.next() }
        #expect(files(dir) == ["\(id.uuidString)_v1_min.webp"])
        network.set(expensive: false)
        await store.waitForSync()
        #expect(await states.next() == .idle)
        #expect(files(dir).count == 3)
        // Nothing missing: no progress at all.
        let count = requests.values.count
        store.startSync(recipes, downloads: true, steps: steps)
        await store.waitForSync()
        #expect(await states.next() == .idle && requests.values.count == count)
    }

    @Test func anUnreachableServerEndsTheRun() async {
        let (store, dir) = makeStore { _ in .fail(.notConnectedToInternet) }
        defer { try? FileManager.default.removeItem(at: dir) }
        let recipes = (0..<50).map { RecipeSummary(id: UUID(), slug: "\($0)", name: "\($0)", imageVersion: "v1") }
        store.startSync(recipes, downloads: true, steps: StepImageIndex(all: { [:] }, recipe: { _ in nil }))
        await store.waitForSync()
        #expect(requests.values.count <= 4)
        var states = store.syncStates.makeAsyncIterator()
        #expect(await states.next() == .idle)
    }
}

/// A response that a test can change while the handler is registered.
private final class OSAllocatedData: @unchecked Sendable {
    private let lock = NSLock()
    private var value: MockResponse
    init(_ data: Data) { value = MockResponse(body: data) }
    var response: MockResponse { lock.withLock { value } }
    func set(_ response: MockResponse) { lock.withLock { value = response } }
}

/// The whole chain through the store. Serialized because the image setting is kept in user defaults.
@Suite(.serialized) @MainActor struct ImageSyncStoreTests {
    private let key = "downloadsAllPhotos"

    private func harness(_ count: Int = 3) -> Harness {
        let h = Harness(recipes: count)
        h.fake.state.withLock { s in
            s.media = png(width: 20, height: 20)
            for i in s.recipes.indices { s.recipes[i].steps = ["Do it. " + mealieTag(s.recipes[i].id)] }
        }
        return h
    }

    private func mediaRequests(_ h: Harness) -> [String] {
        h.fake.state.withLock { $0.requests.compactMap { $0.url?.path }.filter { $0.contains("/api/media/") } }
    }

    private func settle(_ store: RecipeStore) async {
        await store.images.waitForSync()
        for _ in 0..<200 where store.imageSync != .idle { try? await Task.sleep(for: .milliseconds(5)) }
    }

    @Test func offDownloadsNothingUpFrontAndOnDownloadsEverything() async throws {
        UserDefaults.standard.set(false, forKey: key)
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let h = harness(); defer { h.cleanup() }
        let store = try await h.signedInStore()
        await settle(store)
        #expect(!store.downloadsAllPhotos && mediaRequests(h).isEmpty)
        // Seen once, kept.
        let recipe = try #require(store.recipes.first)
        let step = try #require(store.detail(for: recipe.id)?.steps.first)
        let source = try #require(MarkdownBlocks.imageSources(step.text).first)
        let ref = StepImageRef(recipeID: recipe.id, source: source, updatedAt: recipe.updatedAt)
        #expect(await store.images.stepImage(ref) != nil && mediaRequests(h).count == 1)

        store.downloadsAllPhotos = true
        await settle(store)
        #expect(mediaRequests(h).count == 9) // thumbnail, photo and step picture for each, the seen one not again
        #expect(store.imageSync == .idle)
        for _ in 0..<200 where store.storageBytes == 0 { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(store.storageBytes > 0)
        await store.sync(force: true)
        await settle(store)
        #expect(mediaRequests(h).count == 9)
        #expect(!store.showsSyncActivity)
    }

    @Test func anInterruptedDownloadGoesOnWhenTheAppOpensAgain() async throws {
        let h = harness()
        defer { h.cleanup() }
        let store = try await h.signedInStore()
        store.downloadsAllPhotos = true
        await settle(store)
        let images = try #require(FileManager.default.enumerator(at: h.directory, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.lastPathComponent.hasSuffix(".webp") })
        #expect(!images.isEmpty)
        for file in images { try FileManager.default.removeItem(at: file) }

        await store.sync() // within a minute of the last one, so the recipes are not asked for
        await settle(store)
        for file in images { #expect(FileManager.default.fileExists(atPath: file.path)) }
    }

    @Test func openingARecipeFetchesANewerVersion() async throws {
        UserDefaults.standard.set(false, forKey: key)
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let h = harness(2); defer { h.cleanup() }
        let store = try await h.signedInStore()
        let id = try #require(store.recipes.first).id
        store.refreshInterval = 0
        h.fake.state.withLock { $0.detailFetches = [] }
        await store.refreshRecipe(id) // unchanged
        #expect(h.fake.state.withLock { $0.detailFetches } == ["recipe-0"])
        #expect(store.detail(for: id)?.steps.first?.text.contains("Do it") == true)

        h.fake.state.withLock { $0.favoritesOffline = true }
        store.toggleFavorite(id)
        h.fake.state.withLock { $0.recipes[0].steps = ["Changed"]; $0.recipes[0].updated = "2026-02-01T10:00:00.000000+00:00" }
        await store.refreshRecipe(id)
        #expect(store.detail(for: id)?.steps.first?.text == "Changed")
        #expect(store.summary(for: id)?.updatedAt == ISO8601DateFormatter().date(from: "2026-02-01T10:00:00+00:00"))
        #expect(store.summary(for: id)?.isFavorite == true) // still queued, not undone

        // The next sync agrees and has nothing left to fetch.
        h.fake.state.withLock { $0.detailFetches = [] }
        await store.sync(force: true)
        #expect(h.fake.state.withLock { $0.detailFetches }.isEmpty)

        // Failures are silent, and a second look within the minute asks nothing.
        h.fake.state.withLock { $0.allStatus = .fail(.notConnectedToInternet) }
        await store.refreshRecipe(id)
        #expect(store.detail(for: id)?.steps.first?.text == "Changed")
        store.refreshInterval = 60
        let count = h.fake.state.withLock { $0.requests.count }
        await store.refreshRecipe(id)
        #expect(h.fake.state.withLock { $0.requests.count } == count)
    }

    @Test func briefSyncsNeverShowTheIndicatorAndSlowOnesDo() async throws {
        UserDefaults.standard.set(false, forKey: key)
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let h = harness(2); defer { h.cleanup() }
        let store = try await h.signedInStore()
        try await Task.sleep(for: .seconds(1))
        #expect(!store.showsSyncActivity)
        // Every request now takes a while.
        MockURLProtocol.register(host: h.fake.host) { [fake = h.fake] in Thread.sleep(forTimeInterval: 0.4); return fake.handle($0) }
        let sync = Task { await store.sync(force: true) }
        var appeared = false
        for _ in 0..<300 where !appeared { try await Task.sleep(for: .milliseconds(10)); appeared = store.showsSyncActivity }
        #expect(appeared)
        await sync.value
        try await Task.sleep(for: .seconds(1))
        #expect(!store.showsSyncActivity)
    }
}
