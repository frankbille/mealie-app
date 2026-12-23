import Foundation
import Observation
import os
#if canImport(UIKit)
import UIKit
#endif

/// The UI's single source of recipe data. Always answers from local storage; the network only refreshes it.
@MainActor @Observable
public final class RecipeStore {
    public private(set) var recipes: [RecipeSummary] = []
    public private(set) var categories: [Organizer] = []
    public private(set) var tags: [Organizer] = []
    public private(set) var tools: [Organizer] = []
    public private(set) var cookbooks: [Cookbook] = []
    public private(set) var syncState: SyncState = .idle
    public private(set) var lastSync: Date?
    /// Bytes used by the database and photos.
    public private(set) var storageBytes: Int64 = 0
    /// Download full-size photos for the whole library, not just thumbnails. Persisted; default true.
    public var downloadsAllPhotos = true {
        didSet {
            guard downloadsAllPhotos != oldValue else { return }
            UserDefaults.standard.set(downloadsAllPhotos, forKey: Self.photosKey)
            if downloadsAllPhotos { images.startPrefetch(recipes, includeFull: true) }
        }
    }
    @ObservationIgnored public let images: RecipeImageStore
    @ObservationIgnored private var previewDetails: [UUID: RecipeDetail] = [:]
    @ObservationIgnored private var cache: [UUID: RecipeDetail] = [:]
    @ObservationIgnored private var index: [UUID: Int]?
    @ObservationIgnored private let backend: Backend?
    @ObservationIgnored private var listener: Task<Void, Never>?
    @ObservationIgnored private var applied = 0
    private static let photosKey = "downloadsAllPhotos"

    struct Backend {
        var database: AppDatabase
        var engine: SyncEngine
        var client: APIClient
        var needsReauthentication: @MainActor () -> Void
    }

    init(images: RecipeImageStore) { self.images = images; backend = nil }

    init(backend: Backend, images: RecipeImageStore) {
        self.backend = backend
        self.images = images
        if UserDefaults.standard.object(forKey: Self.photosKey) != nil { downloadsAllPhotos = UserDefaults.standard.bool(forKey: Self.photosKey) }
        // Synchronous so the first frame already shows the library.
        if let library = try? backend.database.loadLibrary() { assign(library) }
        lastSync = backend.database.meta("lastSync").flatMap(Double.init).map { Date(timeIntervalSince1970: $0) }
        let events = backend.engine.events
        listener = Task { [weak self] in
            for await event in events { self?.apply(event) }
        }
        Task.detached(priority: .utility) { [engine = backend.engine] in
            let bytes = engine.storageBytes()
            await engine.publishStorage(bytes)
        }
    }

    // MARK: Reading

    public func summary(for id: UUID) -> RecipeSummary? {
        if index == nil { index = Dictionary(recipes.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a }) }
        return index?[id].map { recipes[$0] }
    }

    /// Synchronous local read (indexed SQLite lookup), so pushing a recipe never shows a spinner.
    /// Nil only when the recipe has not been downloaded yet; then use `loadDetail`.
    public func detail(for id: UUID) -> RecipeDetail? {
        guard let backend else { return previewDetails[id] }
        if let hit = cache[id] { return hit }
        guard let detail = backend.database.detail(for: id) else { return nil }
        if cache.count > 40 { cache.removeAll() }
        cache[id] = detail
        return detail
    }

    /// Local detail, else fetched from the server and stored.
    public func loadDetail(for id: UUID) async throws -> RecipeDetail {
        if let local = detail(for: id) { return local }
        guard let backend, let summary = summary(for: id) else { throw MealieError.notFound }
        let dto = try await backend.client.recipeDetail(slug: summary.slug)
        let detail = RecipeMapper.detail(dto)
        let database = backend.database
        try await Task.detached { try database.saveDetails([(detail, summary.updatedAt)]) }.value
        cache[id] = detail
        return detail
    }

    /// Full-text prefix search over names, descriptions, ingredients, steps, tags. Best match first.
    public func search(_ text: String) async -> [UUID] {
        guard let backend else { return recipes.filter { $0.name.localizedStandardContains(text) }.map(\.id) }
        return await backend.database.search(text)
    }

    // MARK: Changing

    /// Applies immediately; queued and sent when the server is reachable.
    public func toggleFavorite(_ id: UUID) {
        guard summary(for: id) != nil, let position = index?[id] else { return }
        recipes[position].isFavorite.toggle()
        guard let backend else { return }
        try? backend.database.queueFavorite(id, recipes[position].isFavorite)
        Task { await backend.engine.flushQuietly() }
    }

    /// Incremental refresh. Cheap when nothing changed; coalesces concurrent calls. Without `force`,
    /// does nothing if the last sync was under a minute ago.
    public func sync(force: Bool = false) async {
        guard let engine = backend?.engine else { return }
        #if canImport(UIKit)
        let assertion = BackgroundAssertion { Task { await engine.cancel() } }
        defer { assertion.end() }
        #endif
        await engine.sync(force: force)
        // Return only once the results are visible in the properties above.
        let target = await engine.emitted
        var spins = 0
        while applied < target, spins < 2000, listener?.isCancelled == false { await Task.yield(); spins += 1 }
    }

    /// Stops background work and closes the database; called before local data is deleted.
    func shutdown() {
        listener?.cancel()
        images.stopPrefetch()
        guard let backend else { return }
        Task { await backend.engine.shutdown() }
        backend.database.close()
    }

    // MARK: Engine events

    private func apply(_ event: SyncEngine.Event) {
        defer { applied += 1 }
        switch event {
        case .state(let state): if state != syncState { syncState = state }
        case .library(var library):
            // A snapshot loaded just before a toggle must not undo it.
            for entry in (try? backend?.database.outbox()) ?? [] {
                if let i = library.recipes.firstIndex(where: { $0.id == entry.id }) { library.recipes[i].isFavorite = entry.favorite }
            }
            assign(library)
        case .lastSync(let date): lastSync = date
        case .needsReauthentication: backend?.needsReauthentication()
        case .storage(let bytes): if bytes != storageBytes { storageBytes = bytes }
        case .synced:
            cache.removeAll()
            images.startPrefetch(recipes, includeFull: downloadsAllPhotos)
        }
    }

    private func assign(_ library: AppDatabase.Library) {
        if recipes != library.recipes { recipes = library.recipes; index = nil }
        if categories != library.categories { categories = library.categories }
        if tags != library.tags { tags = library.tags }
        if tools != library.tools { tools = library.tools }
        if cookbooks != library.cookbooks { cookbooks = library.cookbooks }
    }

    // MARK: Preview

    /// Sample library with no server, for previews and UI work.
    public static func preview() -> RecipeStore {
        let store = RecipeStore(images: RecipeImageStore())
        store.previewDetails = Dictionary(uniqueKeysWithValues: SampleData.details.map { ($0.id, $0) })
        store.recipes = SampleData.summaries
        store.categories = SampleData.categories
        store.tags = SampleData.tags
        store.cookbooks = SampleData.cookbooks
        return store
    }
}

#if canImport(UIKit)
/// Lets a sync finish after the app leaves the foreground, for as long as the system allows.
@MainActor
private final class BackgroundAssertion {
    private var task = UIBackgroundTaskIdentifier.invalid

    init(onExpiration: @escaping @MainActor () -> Void) {
        task = UIApplication.shared.beginBackgroundTask(withName: "Mealie sync") { [weak self] in
            MainActor.assumeIsolated { onExpiration(); self?.end() }
        }
    }

    func end() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}
#endif
