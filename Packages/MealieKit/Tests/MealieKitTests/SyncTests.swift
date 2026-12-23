import Foundation
import Testing
@testable import MealieKit

@Suite(.serialized) @MainActor struct SyncTests {
    @Test func firstSyncStoresSummariesAndDetails() async throws {
        let h = Harness(recipes: 450); defer { h.cleanup() }
        let store = try await h.signedInStore()
        #expect(store.recipes.count == 450) // paging over 200/page
        #expect(store.syncState == .idle)
        #expect(store.lastSync != nil)
        let first = try #require(store.recipes.first)
        let detail = try #require(store.detail(for: first.id))
        #expect(detail.ingredients.first?.food?.name == "flour")
        #expect(detail.steps.first?.heading == "Bake")
        #expect(h.fake.state.withLock { $0.detailFetches.count } == 450)
    }

    @Test func secondSyncFetchesOnlyChangedDetails() async throws {
        let h = Harness(recipes: 5); defer { h.cleanup() }
        let store = try await h.signedInStore()
        h.fake.state.withLock { $0.detailFetches = []; $0.recipes[2].updated = "2026-02-01T10:00:00+00:00"; $0.recipes[2].name = "Recipe 2" }
        await store.sync(force: true)
        #expect(h.fake.state.withLock { $0.detailFetches } == ["recipe-2"])
    }

    @Test func throttleSkipsRecentSyncUnlessForced() async throws {
        let h = Harness(recipes: 2); defer { h.cleanup() }
        let store = try await h.signedInStore()
        let before = h.fake.state.withLock { $0.requests.count }
        await store.sync()
        #expect(h.fake.state.withLock { $0.requests.count } == before)
        await store.sync(force: true)
        #expect(h.fake.state.withLock { $0.requests.count } > before)
    }

    @Test func failedListingNeverDeletes() async throws {
        let h = Harness(recipes: 450); defer { h.cleanup() }
        let store = try await h.signedInStore()
        h.fake.state.withLock { $0.failListingPage = 2; $0.recipes.removeLast(1) }
        await store.sync(force: true)
        #expect(store.recipes.count == 450)
        if case .failed = store.syncState {} else { Issue.record("expected failed, got \(store.syncState)") }
    }

    @Test func incompleteListingNeverDeletes() async throws {
        // The server claims more recipes than it returned (items shifted while paging).
        let h = Harness(recipes: 10); defer { h.cleanup() }
        let store = try await h.signedInStore()
        h.fake.state.withLock { $0.listingStatus = .json(["page": 1, "per_page": 200, "total": 10, "total_pages": 1,
                                                          "items": $0.recipes.prefix(4).map { h.fake.summaryJSON($0) }]) }
        await store.sync(force: true)
        #expect(store.recipes.count == 10)
    }

    @Test func completeListingDeletesRemovedRecipes() async throws {
        let h = Harness(recipes: 10); defer { h.cleanup() }
        let store = try await h.signedInStore()
        let removed = try #require(store.recipes.first { $0.name == "Recipe 3" })
        h.fake.state.withLock { _ = $0.recipes.remove(at: 3) }
        await store.sync(force: true)
        #expect(store.recipes.count == 9)
        #expect(store.detail(for: removed.id) == nil)
        #expect(await store.search("Recipe 3").isEmpty)
    }

    @Test func malformedRecipeDoesNotFailSync() async throws {
        let h = Harness(recipes: 5); defer { h.cleanup() }
        h.fake.state.withLock { $0.recipes[1].malformed = true }
        let store = try await h.signedInStore()
        #expect(store.syncState == .idle)
        #expect(store.recipes.count == 5)
        let bad = try #require(store.recipes.first { $0.name == "Recipe 1" })
        #expect(store.detail(for: bad.id) == nil) // stays missing, retried next sync
        let good = try #require(store.recipes.first { $0.name == "Recipe 0" })
        #expect(store.detail(for: good.id) != nil)
        #expect(h.fake.state.withLock { $0.detailFetches.filter { $0 == "recipe-1" }.count } == 1)
    }

    @Test func unauthorizedKeepsDataAndFlagsReauthentication() async throws {
        let h = Harness(recipes: 3); defer { h.cleanup() }
        let store = try await h.signedInStore()
        h.fake.state.withLock { $0.allStatus = .json(["detail": "Unauthorized"], status: 401) }
        await store.sync(force: true)
        #expect(h.session.needsReauthentication)
        #expect(store.recipes.count == 3)
        #expect(store.detail(for: store.recipes[0].id) != nil)
    }

    @Test func proxyLoginPagesNeverFlagReauthenticationOrDelete() async throws {
        for response in [MockResponse.html(status: 401), .html(status: 403), .html(status: 200), .redirect(to: "http://sso.test/login")] {
            let h = Harness(recipes: 3); defer { h.cleanup() }
            let store = try await h.signedInStore()
            MockURLProtocol.register(host: "sso.test") { _ in .html() }
            h.fake.state.withLock { $0.allStatus = response }
            await store.sync(force: true)
            #expect(!h.session.needsReauthentication)
            #expect(store.recipes.count == 3)
            if case .failed = store.syncState {} else { Issue.record("expected failure for \(response.status): \(store.syncState)") }
        }
    }

    @Test func offlineStateAndShortFailure() async throws {
        let h = Harness(recipes: 3); defer { h.cleanup() }
        let store = try await h.signedInStore()
        h.fake.state.withLock { $0.allStatus = .fail(.notConnectedToInternet) }
        await store.sync(force: true)
        #expect(store.syncState == .offline)
        #expect(store.recipes.count == 3)
    }

    @Test func concurrentSyncsCoalesce() async throws {
        let h = Harness(recipes: 20); defer { h.cleanup() }
        let store = try await h.signedInStore()
        h.fake.state.withLock { $0.requests = [] }
        async let a: Void = store.sync(force: true)
        async let b: Void = store.sync(force: true)
        async let c: Void = store.sync(force: true)
        _ = await (a, b, c)
        #expect(h.fake.state.withLock { $0.requests.filter { $0.url?.path == "/api/recipes" }.count } == 1)
    }

    // MARK: Favorites outbox

    @Test func favoriteIsOptimisticQueuedAndFlushed() async throws {
        let h = Harness(recipes: 3); defer { h.cleanup() }
        let store = try await h.signedInStore()
        h.fake.state.withLock { $0.favoritesOffline = true }
        let id = store.recipes[1].id
        store.toggleFavorite(id)
        #expect(store.summary(for: id)?.isFavorite == true)
        try await Task.sleep(for: .milliseconds(200))
        // Offline: the server still says no, but a sync must not overwrite the pending change.
        await store.sync(force: true)
        #expect(store.summary(for: id)?.isFavorite == true)
        h.fake.state.withLock { $0.favoritesOffline = false }
        await store.sync(force: true)
        #expect(h.fake.state.withLock { $0.favoriteCalls.contains("POST recipe-1") })
        #expect(store.summary(for: id)?.isFavorite == true)
        // And it survives a relaunch from disk.
        store.shutdown()
        let again = Harness(fake: h.fake, credentials: h.credentials, directory: h.directory)
        guard case .signedIn(let reopened) = again.session.phase else { Issue.record("not restored"); return }
        #expect(reopened.summary(for: id)?.isFavorite == true)
    }

    // MARK: Persistence

    @Test func libraryIsAvailableSynchronouslyAfterRestore() async throws {
        let h = Harness(recipes: 30); defer { h.cleanup() }
        let store = try await h.signedInStore()
        store.shutdown()
        h.fake.state.withLock { $0.allStatus = .fail(.notConnectedToInternet) }
        let again = Harness(fake: h.fake, credentials: h.credentials, directory: h.directory)
        guard case .signedIn(let reopened) = again.session.phase else { Issue.record("not restored"); return }
        #expect(reopened.recipes.count == 30)
        #expect(reopened.detail(for: reopened.recipes[0].id) != nil)
        #expect(again.session.account?.username == "admin")
    }

    @Test func corruptDatabaseIsRecreated() async throws {
        let h = Harness(recipes: 5); defer { h.cleanup() }
        let store = try await h.signedInStore()
        store.shutdown()
        let db = try #require(FileManager.default.enumerator(at: h.directory, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }.first { $0.lastPathComponent == "library.sqlite" })
        try Data(repeating: 7, count: 8192).write(to: db)
        for suffix in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: db.path + suffix) }
        let again = Harness(fake: h.fake, credentials: h.credentials, directory: h.directory)
        guard case .signedIn(let reopened) = again.session.phase else { Issue.record("not restored"); return }
        #expect(reopened.recipes.isEmpty)
        await reopened.sync(force: true)
        #expect(reopened.recipes.count == 5)
    }
}
