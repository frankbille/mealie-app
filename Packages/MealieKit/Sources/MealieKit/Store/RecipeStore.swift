import Foundation
import Observation

/// The UI's single source of recipe data. Always answers from local storage; the network only refreshes it.
///
/// STUB: public signatures are the contract; the core agent replaces the internals.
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
    public var downloadsAllPhotos = true
    @ObservationIgnored public let images: RecipeImageStore
    @ObservationIgnored private var details: [UUID: RecipeDetail] = [:]

    init(images: RecipeImageStore) { self.images = images }

    public func summary(for id: UUID) -> RecipeSummary? { recipes.first { $0.id == id } }

    /// Synchronous local read (indexed SQLite lookup), so pushing a recipe never shows a spinner.
    /// Nil only when the recipe has not been downloaded yet; then use `loadDetail`.
    public func detail(for id: UUID) -> RecipeDetail? { details[id] }

    /// Local detail, else fetched from the server and stored.
    public func loadDetail(for id: UUID) async throws -> RecipeDetail {
        guard let detail = details[id] else { throw URLError(.resourceUnavailable) }
        return detail
    }

    /// Full-text prefix search over names, descriptions, ingredients, steps, tags. Best match first.
    public func search(_ text: String) async -> [UUID] {
        recipes.filter { $0.name.localizedStandardContains(text) }.map(\.id)
    }

    /// Applies immediately; queued and sent when the server is reachable.
    public func toggleFavorite(_ id: UUID) {
        guard let index = recipes.firstIndex(where: { $0.id == id }) else { return }
        recipes[index].isFavorite.toggle()
    }

    /// Incremental refresh. Cheap when nothing changed; coalesces concurrent calls. Without `force`,
    /// does nothing if the last sync was under a minute ago.
    public func sync(force: Bool = false) async {}

    /// Sample library with no server, for previews and UI work.
    public static func preview() -> RecipeStore {
        let store = RecipeStore(images: RecipeImageStore())
        store.details = Dictionary(uniqueKeysWithValues: SampleData.details.map { ($0.id, $0) })
        store.recipes = SampleData.summaries
        store.categories = SampleData.categories
        store.tags = SampleData.tags
        store.cookbooks = SampleData.cookbooks
        return store
    }
}
