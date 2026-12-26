import Foundation

/// Refreshes the local database from the server. Owns all sync state; the store only observes `events`.
actor SyncEngine {
    enum Event: Sendable {
        case state(SyncState)
        case library(AppDatabase.Library)
        case lastSync(Date)
        case needsReauthentication
        case storage(Int64)
        /// A sync finished without a fatal error; images can be fetched now.
        case synced
        /// One recipe was fetched on its own and saved; sent before the library that reflects it.
        case recipe(RecipeDetail)
    }

    let database: AppDatabase
    let client: APIClient
    let userID: UUID
    let events: AsyncStream<Event>
    private let continuation: AsyncStream<Event>.Continuation
    /// Called with a fresh token when a short-lived session token was refreshed.
    private let tokenRefreshed: (@Sendable (String) -> Void)?
    private var running: Task<Void, Never>?
    private var flushing: Task<Void, Error>?
    /// Something was queued while a flush was running.
    private var flushAgain = false
    /// Events sent so far; lets the store wait until it has applied everything from a sync.
    private(set) var emitted = 0
    private var lastSyncAt: Date?
    private var published: AppDatabase.Library?
    static let concurrency = 6

    init(database: AppDatabase, client: APIClient, userID: UUID, refreshesToken: Bool, tokenRefreshed: (@Sendable (String) -> Void)?) {
        self.database = database; self.client = client; self.userID = userID
        self.tokenRefreshed = refreshesToken ? tokenRefreshed : nil
        (events, continuation) = AsyncStream.makeStream(of: Event.self, bufferingPolicy: .unbounded)
        lastSyncAt = database.meta("lastSync").flatMap(Double.init).map { Date(timeIntervalSince1970: $0) }
    }

    private func send(_ event: Event) { emitted += 1; continuation.yield(event) }

    var isSyncing: Bool { running != nil }

    func cancel() { running?.cancel() }

    func shutdown() { running?.cancel(); continuation.finish() }

    func sync(force: Bool) async {
        if let running { await running.value; return }
        if !force, let last = lastSyncAt, Date().timeIntervalSince(last) < 60 { return }
        // Unstructured on purpose: cancelling a caller (pull-to-refresh released, view gone) must not abort a half-done sync.
        let task = Task { await self.performSync(); self.running = nil }
        running = task
        await task.value
    }

    private func performSync() async {
        send(.state(.syncing(progress: nil)))
        do {
            try await flushOutbox()
            await refreshTokenIfNeeded()
            try await syncSummaries()
            try await syncSmallResources()
            try await syncDetails()
            try await flushOutbox()
            let now = Date()
            lastSyncAt = now
            try? database.setMeta("lastSync", String(now.timeIntervalSince1970))
            send(.lastSync(now))
            send(.state(.idle))
            send(.storage(storageBytes()))
            send(.synced)
        } catch is CancellationError {
            send(.state(.idle))
        } catch {
            fail(error)
        }
    }

    private func fail(_ error: Error) {
        switch error as? MealieError {
        case .unauthorized?:
            send(.needsReauthentication)
            send(.state(.failed(message: MealieError.unauthorized.localizedDescription)))
        case let e? where e.isConnectivity: send(.state(.offline))
        default: send(.state(.failed(message: error.localizedDescription)))
        }
    }

    // MARK: One recipe

    /// Fetches a single recipe and saves it if the server has a newer version, and asks when the household last made it,
    /// which changes without the recipe changing. Silent about failures.
    /// Favorites are not touched, so a toggle still waiting to be sent stays.
    func refresh(_ id: UUID) async {
        guard let slug = database.slug(for: id) else { return }
        let before = database.serverLastMade(of: id)
        let client = self.client
        async let household = try? client.householdRecipe(slug: slug)
        await refreshDetail(id, slug: slug)
        if let household = await household, database.setServerLastMade(id, household.lastMade, expecting: before) { publishLibrary() }
    }

    private func refreshDetail(_ id: UUID, slug: String) async {
        let dto: RecipeDetailDTO
        do {
            // A renamed recipe has a new slug, but its id still works.
            do { dto = try await client.recipeDetail(slug: slug) } catch MealieError.notFound {
                dto = try await client.recipeDetail(slug: id.uuidString.lowercased())
            }
        } catch MealieError.unauthorized { send(.needsReauthentication); return } catch { return }
        guard dto.summary.id == id, let updated = dto.summary.updatedAt else { return }
        let local = database.updatedAt(for: id) ?? .distantPast
        guard updated.timeIntervalSince(local) > 0.001 || database.detail(for: id) == nil else { return }
        let detail = RecipeMapper.detail(dto)
        do {
            try database.upsertSummaries([dto.summary])
            try database.saveDetails([(detail, dto.summary.updatedAt)])
        } catch { return }
        send(.recipe(detail))
        publishLibrary()
    }

    // MARK: Steps

    private func syncSummaries() async throws {
        let listing = try await client.listSummaries()
        try database.upsertSummaries(listing.items)
        publishLibrary()
        let seen = Set(listing.items.map(\.id))
        let local = try database.localIDs()
        var gone = local.subtracting(seen)
        // Recipes shifting between pages can hide a live recipe from one pass, so a deletion needs two complete listings to agree.
        guard listing.isComplete, !gone.isEmpty, !(seen.isEmpty && local.count > 5) else { return }
        let second = try await client.listSummaries()
        guard second.isComplete else { return }
        gone.subtract(Set(second.items.map(\.id)).union(second.items.isEmpty ? local : []))
        if !gone.isEmpty { try database.delete(ids: Array(gone)); publishLibrary() }
    }

    /// Organizers, cookbooks and favorites are small and optional: only connectivity or auth failures stop the sync.
    private func syncSmallResources() async throws {
        try await optional {
            async let categories = self.client.organizers("categories")
            async let tags = self.client.organizers("tags")
            async let tools = self.client.organizers("tools")
            try self.database.replaceOrganizers(categories: try await categories, tags: try await tags, tools: try await tools)
        }
        try await optional {
            let previous = Dictionary(uniqueKeysWithValues: (self.published?.cookbooks ?? []).map { ($0.id, $0.recipeIDs) })
            var cookbooks: [Cookbook] = []
            for dto in try await self.client.cookbooks() {
                let key = dto.slug.nonEmpty ?? dto.id.uuidString
                let ids = try? await self.client.listAll("/api/recipes", query: [.init(name: "cookbook", value: key)], as: IDDTO.self).items.map(\.id)
                cookbooks.append(Cookbook(id: dto.id, name: dto.name, slug: dto.slug, summary: dto.summary, recipeIDs: ids ?? previous[dto.id] ?? []))
            }
            try self.database.replaceCookbooks(cookbooks)
        }
        try await optional {
            let favorites = try await self.client.favorites(userID: self.userID)
            try self.database.applyFavorites(favorites.favorites, ratings: favorites.ratings)
        }
        publishLibrary()
    }

    private func optional(_ body: () async throws -> Void) async throws {
        do { try await body() } catch let error as MealieError where !error.stopsSync {}
    }

    private func syncDetails() async throws {
        let jobs = try database.pendingDetails()
        guard !jobs.isEmpty else { return }
        var done = 0
        var buffer: [(detail: RecipeDetail, stamp: Date?)] = []
        var lastFlush = Date()
        var fatal: Error?
        func flush() {
            guard !buffer.isEmpty else { return }
            try? database.saveDetails(buffer)
            buffer.removeAll(keepingCapacity: true)
            lastFlush = Date()
            send(.state(.syncing(progress: Double(done) / Double(jobs.count))))
        }
        let client = self.client
        await withTaskGroup(of: Result<(RecipeDetail, Date?)?, Error>.self) { group in
            var next = 0
            func launch() {
                guard next < jobs.count else { return }
                let job = jobs[next]; next += 1
                group.addTask {
                    do {
                        let dto = try await client.recipeDetail(slug: job.slug)
                        return .success((RecipeMapper.detail(dto), job.stamp))
                    } catch let error as MealieError where !error.stopsSync { return .success(nil) } catch { return .failure(error) }
                }
            }
            for _ in 0..<Self.concurrency { launch() }
            while let result = await group.next() {
                done += 1
                switch result {
                case .success(let item?): buffer.append((item.0, item.1))
                case .success(nil): break
                case .failure(let error): fatal = fatal ?? error; group.cancelAll()
                }
                if buffer.count >= 25 || Date().timeIntervalSince(lastFlush) > 0.5 { flush() }
                if fatal == nil, !Task.isCancelled { launch() } else { group.cancelAll() }
            }
            flush()
        }
        if let fatal { throw fatal }
        try Task.checkCancellation()
    }

    // MARK: Outbox

    /// Sends everything queued. A call during a flush makes it go round once more, and waits for it. That also holds
    /// when the pass under way fails: its request may be from before the connection came back.
    func flushOutbox() async throws {
        if let flushing {
            flushAgain = true
            return try await flushing.value
        }
        let task = Task {
            // No suspension between the last look at the flag and this, so a request can't slip in between.
            defer { flushing = nil }
            repeat {
                flushAgain = false
                do {
                    try await sendFavorites()
                    try await sendMadeAndRatings()
                } catch where flushAgain {}
            } while flushAgain
        }
        flushing = task
        try await task.value
    }

    private func sendFavorites() async throws {
        for entry in try database.outbox() {
            guard let slug = database.slug(for: entry.id) else { try? database.clearOutbox(entry.id, sent: entry.favorite); continue }
            do {
                try await client.setFavorite(userID: userID, slug: slug, to: entry.favorite)
                try database.clearOutbox(entry.id, sent: entry.favorite)
            } catch MealieError.notFound {
                try? database.clearOutbox(entry.id, sent: entry.favorite)
            } catch let error as MealieError where !error.stopsSync {
                continue
            }
        }
    }

    /// Fire-and-forget flush after a toggle. Failures stay queued for the next sync.
    func flushQuietly() async {
        do { try await flushOutbox() } catch MealieError.unauthorized { send(.needsReauthentication) } catch {}
    }

    private func refreshTokenIfNeeded() async {
        guard let tokenRefreshed, let token = try? await client.refreshToken() else { return }
        client.update(token: token)
        tokenRefreshed(token)
    }

    // MARK: Publishing

    func publishLibrary() {
        guard let library = try? database.loadLibrary(), library != published else { return }
        published = library
        send(.library(library))
    }

    nonisolated func storageBytes() -> Int64 {
        guard let files = FileManager.default.enumerator(at: database.directory, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else { return 0 }
        return files.compactMap { ($0 as? URL).flatMap { try? $0.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize } }.reduce(0) { $0 + Int64($1) }
    }
}

extension SyncEngine {
    func publishStorage(_ bytes: Int64) { send(.storage(bytes)) }
}
