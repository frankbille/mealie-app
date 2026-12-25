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
    /// Newest entry per recipe; read through `madeEntry(for:)`, which leaves out those too old to change.
    private var made: [UUID: MadeEntry] = [:]
    public private(set) var syncState: SyncState = .idle
    public private(set) var lastSync: Date?
    /// Bytes used by the database and photos.
    public private(set) var storageBytes: Int64 = 0
    public private(set) var imageSync: ImageSyncState = .idle
    /// Recipes or images have been coming in for a moment; drives the small indicator. Short bursts don't show.
    public private(set) var showsSyncActivity = false
    /// Images are part of synchronization: all of them are downloaded up front. Otherwise each one is
    /// saved when first shown. Persisted; default true.
    public var downloadsAllPhotos = true {
        didSet {
            guard downloadsAllPhotos != oldValue else { return }
            UserDefaults.standard.set(downloadsAllPhotos, forKey: Self.photosKey)
            if downloadsAllPhotos { syncImages() } else { images.stopSync() }
        }
    }
    @ObservationIgnored public let images: RecipeImageStore
    @ObservationIgnored private var previewDetails: [UUID: RecipeDetail] = [:]
    @ObservationIgnored private var cache: [UUID: RecipeDetail] = [:]
    @ObservationIgnored private var index: [UUID: Int]?
    @ObservationIgnored private let backend: Backend?
    @ObservationIgnored private var listener: Task<Void, Never>?
    @ObservationIgnored private var applied = 0
    @ObservationIgnored private var imageListener: Task<Void, Never>?
    @ObservationIgnored private var reveal: Task<Void, Never>?
    @ObservationIgnored private var settle: Task<Void, Never>?
    /// Image runs started so far.
    @ObservationIgnored private var imageRuns = 0
    /// Recipes cooked or rated since launch: a library snapshot may be older than that.
    @ObservationIgnored private var changed: Set<UUID> = []
    @ObservationIgnored private var refreshedAt: [UUID: Date] = [:]
    /// How often opening a recipe asks the server about it.
    @ObservationIgnored var refreshInterval: TimeInterval = 60
    private static let photosKey = "downloadsAllPhotos"

    struct Backend {
        var database: AppDatabase
        var engine: SyncEngine
        var client: APIClient
        /// Goes into the subject of timeline entries.
        var displayName: String
        var needsReauthentication: @MainActor () -> Void
    }

    init(images: RecipeImageStore) { self.images = images; backend = nil }

    init(backend: Backend, images: RecipeImageStore) {
        self.backend = backend
        self.images = images
        if UserDefaults.standard.object(forKey: Self.photosKey) != nil { downloadsAllPhotos = UserDefaults.standard.bool(forKey: Self.photosKey) }
        // Synchronous so the first frame already shows the library.
        if let library = try? backend.database.loadLibrary() { assign(library) }
        for entry in backend.database.madeEntries(after: Date().addingTimeInterval(-MadeEntry.lifetime)) { made[entry.recipeID] = entry }
        lastSync = backend.database.meta("lastSync").flatMap(Double.init).map { Date(timeIntervalSince1970: $0) }
        let events = backend.engine.events
        listener = Task { [weak self] in
            for await event in events { self?.apply(event) }
        }
        imageListener = Task { [weak self, states = images.syncStates] in
            for await state in states { self?.apply(state) }
        }
        measureStorage()
    }

    private func measureStorage() {
        guard let engine = backend?.engine else { return }
        Task.detached(priority: .utility) { await engine.publishStorage(engine.storageBytes()) }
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

    /// Asks the server whether this one recipe changed, and saves it if so. Call when a recipe is opened,
    /// after showing what is stored. At most once a minute per recipe; silent when offline.
    public func refreshRecipe(_ id: UUID) async {
        guard let engine = backend?.engine, summary(for: id) != nil else { return }
        if let last = refreshedAt[id], Date().timeIntervalSince(last) < refreshInterval { return }
        refreshedAt[id] = Date()
        await engine.refresh(id)
        await catchUp()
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
        sendQueued()
    }

    /// The latest cooking registered on this device, while it can still be changed.
    public func madeEntry(for recipeID: UUID, now: Date = .now) -> MadeEntry? {
        made[recipeID].flatMap { now.timeIntervalSince($0.madeAt) < MadeEntry.lifetime ? $0 : nil }
    }

    /// Registers that the recipe was cooked. Does nothing when that cooking is already registered.
    public func recordMade(_ recipeID: UUID, now: Date = .now) {
        guard let position = position(of: recipeID), madeEntry(for: recipeID, now: now) == nil else { return }
        let entry = MadeEntry(recipeID: recipeID, madeAt: now)
        made[recipeID] = entry
        guard let backend else {
            recipes[position].lastMade = max(entry.madeAt, recipes[position].lastMade ?? .distantPast)
            return
        }
        let name = backend.displayName
        try? backend.database.insertMade(entry, subject: String(localized: "\(name) made this", bundle: .module))
        showStored(recipeID)
        sendQueued()
    }

    /// Takes back `recordMade`, note included.
    public func undoMade(_ recipeID: UUID) {
        guard let entry = madeEntry(for: recipeID), let position = position(of: recipeID) else { return }
        made[recipeID] = nil
        guard let backend else { recipes[position].lastMade = nil; return }
        try? backend.database.undoMade(entry.id)
        showStored(recipeID)
        sendQueued()
    }

    /// How it turned out; an empty note removes it. Needs an entry that can still be changed.
    public func setMadeNote(_ note: String, for recipeID: UUID) {
        guard var entry = madeEntry(for: recipeID) else { return }
        entry.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        made[recipeID] = entry
        guard let backend else { return }
        try? backend.database.setMadeNote(entry.id, entry.note)
        sendQueued()
    }

    /// The user's own rating in whole stars; nil removes it.
    public func setRating(_ stars: Int?, for recipeID: UUID) {
        guard let position = position(of: recipeID) else { return }
        let value = stars.map { Double(min(max($0, 1), 5)) }
        guard let backend else {
            recipes[position].userRating = value
            recipes[position].rating = value
            return
        }
        try? backend.database.queueRating(recipeID, value ?? 0)
        showStored(recipeID)
        sendQueued()
    }

    /// Takes one recipe's cooked date and rating from the database, with what is waiting to be sent.
    private func showStored(_ id: UUID) {
        changed.insert(id)
        guard let position = position(of: id), let values = backend?.database.shownValues(of: id) else { return }
        recipes[position].lastMade = values.lastMade
        recipes[position].userRating = values.userRating
        recipes[position].rating = values.rating
    }

    /// Sends in the background, also when the phone is locked right after.
    private func sendQueued() {
        guard let engine = backend?.engine else { return }
        #if canImport(UIKit)
        let assertion = BackgroundAssertion {}
        #endif
        Task {
            await engine.flushQuietly()
            #if canImport(UIKit)
            assertion.end()
            #endif
        }
    }

    private func position(of id: UUID) -> Int? { summary(for: id) == nil ? nil : index?[id] }

    /// Incremental refresh. Cheap when nothing changed; coalesces concurrent calls. Without `force`,
    /// does nothing if the last sync was under a minute ago.
    public func sync(force: Bool = false) async {
        guard let engine = backend?.engine else { return }
        #if canImport(UIKit)
        let assertion = BackgroundAssertion { Task { await engine.cancel() } }
        defer { assertion.end() }
        #endif
        let runs = imageRuns
        await engine.sync(force: force)
        await catchUp()
        // Too soon to sync again, but the app may have been closed or suspended halfway through the images.
        if runs == imageRuns, syncState == .idle, imageSync == .idle, lastSync != nil, downloadsAllPhotos { syncImages() }
    }

    /// Returns only once what the engine has sent is visible in the properties above.
    private func catchUp() async {
        guard let engine = backend?.engine else { return }
        let target = await engine.emitted
        var spins = 0
        while applied < target, spins < 2000, listener?.isCancelled == false { await Task.yield(); spins += 1 }
    }

    /// Stops background work and closes the database; called before local data is deleted.
    func shutdown() {
        listener?.cancel()
        imageListener?.cancel()
        reveal?.cancel(); settle?.cancel()
        images.stopSync()
        guard let backend else { return }
        Task { await backend.engine.shutdown() }
        backend.database.close()
    }

    // MARK: Engine events

    private func apply(_ event: SyncEngine.Event) {
        defer { applied += 1 }
        switch event {
        case .state(let state): if state != syncState { syncState = state; updateActivity() }
        case .library(var library):
            // A snapshot loaded just before a toggle must not undo it.
            for entry in (try? backend?.database.outbox()) ?? [] {
                if let i = library.recipes.firstIndex(where: { $0.id == entry.id }) { library.recipes[i].isFavorite = entry.favorite }
            }
            assign(library)
            for id in changed { showStored(id) }
        case .lastSync(let date): lastSync = date
        case .needsReauthentication: backend?.needsReauthentication()
        case .storage(let bytes): if bytes != storageBytes { storageBytes = bytes }
        case .synced:
            cache.removeAll()
            syncImages()
        case .recipe(let detail):
            cache[detail.id] = detail
            Task.detached(priority: .utility) { [images] in images.removeStepImages(of: detail.id, keeping: detail.imageSources) }
        }
    }

    // MARK: Images

    private func syncImages() {
        guard let database = backend?.database else { return }
        imageRuns += 1
        let index = StepImageIndex(all: { database.stepImageSources() }, recipe: { database.detail(for: $0)?.imageSources })
        images.startSync(recipes, downloads: downloadsAllPhotos, steps: index)
    }

    private func apply(_ state: ImageSyncState) {
        guard state != imageSync else { return }
        if case .downloading = imageSync {
            if case .downloading = state {} else { measureStorage() }
        }
        imageSync = state
        updateActivity()
    }

    /// Shown after 0.7 s of activity and hidden after 0.4 s of quiet, so routine syncs don't flash it and
    /// the step from recipes to images doesn't make it flicker.
    private func updateActivity() {
        var busy = false
        if case .syncing = syncState { busy = true }
        if case .downloading = imageSync { busy = true }
        if busy {
            settle?.cancel(); settle = nil
            guard !showsSyncActivity, reveal == nil else { return }
            reveal = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(700))
                guard let self, !Task.isCancelled else { return }
                reveal = nil
                if settle == nil { showsSyncActivity = true }
            }
        } else if settle == nil, reveal != nil || showsSyncActivity {
            settle = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(400))
                guard let self, !Task.isCancelled else { return }
                reveal?.cancel(); reveal = nil; settle = nil
                showsSyncActivity = false
            }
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
