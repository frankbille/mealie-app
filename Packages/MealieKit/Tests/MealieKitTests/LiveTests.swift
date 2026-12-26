import Foundation
import Testing
@testable import MealieKit

/// Runs only with MEALIE_TEST_URL (and optionally MEALIE_TEST_USER / MEALIE_TEST_PASSWORD) set.
private let liveURL = ProcessInfo.processInfo.environment["MEALIE_TEST_URL"]

@Suite(.enabled(if: liveURL != nil), .serialized) @MainActor struct LiveTests {
    @Test func signInSyncSearchAndSignOut() async throws {
        let env = ProcessInfo.processInfo.environment
        let dir = FileManager.default.temporaryDirectory.appending(path: "mealie-live-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let credentials = InMemoryCredentialStore()
        let session = AppSession(credentials: credentials, baseDirectory: dir)
        let info = try await session.probe(server: liveURL ?? "", headers: [])
        #expect(info.allowsPassword)
        try await session.signIn(to: info, headers: [], method: .password(username: env["MEALIE_TEST_USER"] ?? "changeme@example.com",
                                                                          password: env["MEALIE_TEST_PASSWORD"] ?? "MyPassword"))
        guard case .signedIn(let store) = session.phase else { Issue.record("not signed in"); return }
        #expect(credentials.load()?.mintedTokenID != nil)
        await store.sync(force: true)
        #expect(store.syncState == .idle)
        #expect(!store.recipes.isEmpty)
        #expect(!store.categories.isEmpty)
        let first = try #require(store.recipes.first)
        let detail = try await store.loadDetail(for: first.id)
        #expect(!detail.steps.isEmpty || !detail.ingredients.isEmpty)
        #expect(store.detail(for: first.id) != nil)
        #expect(await store.search(String(first.name.prefix(4))).contains(first.id))
        // Second sync is a no-op fetch-wise and must keep everything.
        let count = store.recipes.count
        await store.sync(force: true)
        #expect(store.recipes.count == count)
        // Favorites round trip.
        let before = first.isFavorite
        store.toggleFavorite(first.id)
        await store.sync(force: true)
        #expect(store.summary(for: first.id)?.isFavorite == !before)
        store.toggleFavorite(first.id)
        await store.sync(force: true)
        #expect(store.summary(for: first.id)?.isFavorite == before)
        // Photos.
        if let withPhoto = store.recipes.first(where: { $0.imageVersion != nil }) {
            let image = await store.images.image(for: withPhoto.id, version: withPhoto.imageVersion, size: .thumbnail)
            #expect(image != nil)
        }
        session.signOut()
        await session.revocation?.value
        guard case .signedOut = session.phase else { Issue.record("still signed in"); return }
        #expect(credentials.load() == nil)
        #expect(!FileManager.default.fileExists(atPath: dir.path))
    }

    @Test func recordNoteRateAndUndo() async throws {
        let env = ProcessInfo.processInfo.environment
        let dir = FileManager.default.temporaryDirectory.appending(path: "mealie-live-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let credentials = InMemoryCredentialStore()
        let session = AppSession(credentials: credentials, baseDirectory: dir)
        let info = try await session.probe(server: liveURL ?? "", headers: [])
        try await session.signIn(to: info, headers: [], method: .password(username: env["MEALIE_TEST_USER"] ?? "changeme@example.com",
                                                                          password: env["MEALIE_TEST_PASSWORD"] ?? "MyPassword"))
        guard case .signedIn(let store) = session.phase, let stored = credentials.load() else { Issue.record("not signed in"); return }
        let client = APIClient(baseURL: stored.account.serverURL, token: stored.token)
        await store.sync(force: true)
        // One nobody has rated, so there is something well defined to put back.
        let recipe = try #require(store.recipes.last { $0.userRating == nil })
        let dateBefore = try await client.householdRecipe(slug: recipe.slug).lastMade

        store.recordMade(recipe.id)
        let entry = try #require(store.madeEntry(for: recipe.id))
        await store.sync(force: true)
        let event = try await client.madeEvent(recipeID: recipe.id, madeAt: entry.madeAt, userID: stored.account.userID)
        #expect(event != nil)
        #expect(try await client.householdRecipe(slug: recipe.slug).lastMade == entry.madeAt)

        store.setMadeNote("Live test note", for: recipe.id)
        store.setRating(4, for: recipe.id)
        await store.sync(force: true)
        #expect(try await client.madeEvent(recipeID: recipe.id, madeAt: entry.madeAt, userID: stored.account.userID)?.message == "Live test note")
        #expect(try await client.favorites(userID: stored.account.userID).ratings[recipe.id] == 4)
        #expect(store.summary(for: recipe.id)?.userRating == 4)

        store.undoMade(recipe.id)
        store.setRating(nil, for: recipe.id)
        await store.sync(force: true)
        #expect(try await client.madeEvent(recipeID: recipe.id, madeAt: entry.madeAt, userID: stored.account.userID) == nil)
        #expect(try await client.householdRecipe(slug: recipe.slug).lastMade == dateBefore)
        #expect(try await client.favorites(userID: stored.account.userID).ratings[recipe.id] == nil)
        #expect(store.summary(for: recipe.id)?.userRating == nil)
        #expect(store.summary(for: recipe.id)?.lastMade == dateBefore)
        session.signOut()
        await session.revocation?.value
    }
}
