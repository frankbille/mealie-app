import Foundation
import Testing
@testable import MealieKit

@Suite(.serialized) @MainActor struct MadeTests {
    private let offline = MockResponse.fail(.notConnectedToInternet)
    /// Refused without stopping the sync, so the rest of it still runs.
    private let failing = MockResponse.json(["detail": "boom"], status: 500)

    private func eventually(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<300 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("condition not met in time", sourceLocation: sourceLocation)
    }

    private func setUp() async throws -> (h: Harness, store: RecipeStore, id: UUID) {
        let h = Harness(recipes: 3)
        let store = try await h.signedInStore()
        return (h, store, try #require(store.recipes.first { $0.name == "Recipe 1" }).id)
    }

    private func relaunch(_ h: Harness, _ store: RecipeStore) throws -> RecipeStore {
        store.shutdown()
        let again = Harness(fake: h.fake, credentials: h.credentials, directory: h.directory)
        guard case .signedIn(let reopened) = again.session.phase else { throw MealieError.badResponse }
        return reopened
    }

    private func date(_ text: String) throws -> Date { try Date(text, strategy: .iso8601) }
    private func events(_ h: Harness) -> [FakeMealie.Event] { h.fake.state.withLock { $0.events } }
    private func calls(_ h: Harness) -> [String] { h.fake.state.withLock { $0.madeCalls } }
    private func serverDate(_ h: Harness, _ id: UUID) -> String? { h.fake.state.withLock { $0.lastMade[id] } }

    @Test func recordSendsOneEventAndTheDate() async throws {
        let (h, store, id) = try await setUp(); defer { h.cleanup() }
        store.recordMade(id)
        let entry = try #require(store.madeEntry(for: id))
        #expect(store.summary(for: id)?.lastMade == entry.madeAt)
        try await eventually { serverDate(h, id) != nil }
        await store.sync(force: true)
        let event = try #require(events(h).first)
        #expect(events(h).count == 1)
        #expect(event.recipeID == id)
        #expect(event.subject.contains("Change Me"))
        #expect(try date(event.timestamp) == entry.madeAt)
        #expect(serverDate(h, id) == event.timestamp)
        #expect(calls(h) == ["POST event", "PATCH last-made"])
        #expect(store.summary(for: id)?.lastMade == entry.madeAt)
    }

    @Test func offlineRecordSurvivesRelaunchAndIsSentLater() async throws {
        let (h, store, id) = try await setUp(); defer { h.cleanup() }
        h.fake.state.withLock { $0.madeStatus = offline }
        store.recordMade(id)
        let entry = try #require(store.madeEntry(for: id))
        await store.sync(force: true)
        #expect(store.syncState == .offline)
        h.fake.state.withLock { $0.madeStatus = failing }
        await store.sync(force: true)
        #expect(store.syncState == .idle)
        #expect(store.summary(for: id)?.lastMade == entry.madeAt)

        let reopened = try relaunch(h, store)
        #expect(reopened.madeEntry(for: id) == entry)
        #expect(reopened.summary(for: id)?.lastMade == entry.madeAt)
        #expect(events(h).isEmpty)
        h.fake.state.withLock { $0.madeStatus = nil }
        await reopened.sync(force: true)
        #expect(events(h).count == 1)
        #expect(serverDate(h, id) != nil)
        #expect(reopened.summary(for: id)?.lastMade == entry.madeAt)
    }

    @Test func noteChangedAfterSendingUsesPUT() async throws {
        let (h, store, id) = try await setUp(); defer { h.cleanup() }
        store.recordMade(id)
        await store.sync(force: true)
        store.setMadeNote("  Needs more salt \n", for: id)
        #expect(store.madeEntry(for: id)?.note == "Needs more salt")
        try await eventually { events(h).first?.message == "Needs more salt" }
        #expect(events(h).count == 1)
        #expect(calls(h) == ["POST event", "PATCH last-made", "PUT event"])
        #expect(try relaunch(h, store).madeEntry(for: id)?.note == "Needs more salt")
    }

    @Test func noteOnAnEventDeletedInMealieDoesNotBringItBack() async throws {
        let (h, store, id) = try await setUp(); defer { h.cleanup() }
        store.recordMade(id)
        await store.sync(force: true)
        h.fake.state.withLock { $0.events = [] }
        store.setMadeNote("Good", for: id)
        await store.sync(force: true)
        await store.sync(force: true)
        #expect(events(h).isEmpty)
        #expect(calls(h) == ["POST event", "PATCH last-made"])
    }

    @Test func undoBeforeSendingSendsNothing() async throws {
        let (h, store, id) = try await setUp(); defer { h.cleanup() }
        store.recordMade(id)
        store.undoMade(id) // before the background send had a chance to start
        #expect(store.madeEntry(for: id) == nil)
        #expect(store.summary(for: id)?.lastMade == nil)
        await store.sync(force: true)
        #expect(calls(h).isEmpty)
    }

    @Test func undoOfAnUnsentCookingChangesNothingOnTheServer() async throws {
        let (h, store, id) = try await setUp(); defer { h.cleanup() }
        h.fake.state.withLock { $0.madeStatus = failing }
        store.recordMade(id)
        await store.sync(force: true)
        store.undoMade(id)
        #expect(store.summary(for: id)?.lastMade == nil)
        h.fake.state.withLock { $0.madeStatus = nil }
        await store.sync(force: true)
        #expect(calls(h).isEmpty)
        #expect(store.summary(for: id)?.lastMade == nil)
    }

    @Test func undoAfterSendingDeletesTheEventAndRestoresTheDate() async throws {
        let (h, store, id) = try await setUp(); defer { h.cleanup() }
        h.fake.state.withLock { $0.lastMade[id] = "2026-01-05T12:00:00Z" }
        store.recordMade(id)
        await store.sync(force: true)
        #expect(events(h).count == 1)
        h.fake.state.withLock { $0.madeStatus = failing }
        store.undoMade(id)
        let earlier = try date("2026-01-05T12:00:00Z")
        #expect(store.summary(for: id)?.lastMade == earlier)
        await store.sync(force: true)
        #expect(store.summary(for: id)?.lastMade == earlier) // still waiting to be sent
        let second = try relaunch(h, store)
        #expect(second.summary(for: id)?.lastMade == earlier)

        h.fake.state.withLock { $0.madeStatus = nil }
        let reopened = try relaunch(h, second) // one open database at a time, as in the app
        await reopened.sync(force: true)
        #expect(events(h).isEmpty)
        #expect(serverDate(h, id) == "2026-01-05T12:00:00Z")
        #expect(reopened.summary(for: id)?.lastMade == earlier)
        #expect(reopened.madeEntry(for: id) == nil)
    }

    @Test func undoOfTheFirstCookingClearsTheDate() async throws {
        let (h, store, id) = try await setUp(); defer { h.cleanup() }
        store.recordMade(id)
        await store.sync(force: true)
        store.undoMade(id)
        #expect(store.summary(for: id)?.lastMade == nil)
        try await eventually { events(h).isEmpty && serverDate(h, id) == nil }
        await store.sync(force: true)
        #expect(store.summary(for: id)?.lastMade == nil)
    }

    @Test func undoWhileTheEventIsBeingSentDeletesIt() async throws {
        let (h, store, id) = try await setUp(); defer { h.cleanup() }
        h.fake.state.withLock { $0.eventDelay = 0.2 }
        store.recordMade(id)
        try await eventually { events(h).count == 1 }
        store.undoMade(id)
        try await eventually { events(h).isEmpty }
        await store.sync(force: true)
        #expect(calls(h) == ["POST event", "DELETE event"])
        #expect(serverDate(h, id) == nil)
        #expect(store.summary(for: id)?.lastMade == nil)
    }

    @Test func lostResponseDoesNotCreateADuplicate() async throws {
        let (h, store, id) = try await setUp(); defer { h.cleanup() }
        h.fake.state.withLock { $0.losesEventResponse = true }
        store.recordMade(id)
        try await eventually { events(h).count == 1 }
        store.setMadeNote("Good", for: id)
        await store.sync(force: true) // may only join the failing send
        await store.sync(force: true)
        #expect(events(h).count == 1)
        #expect(events(h).first?.message == "Good")
        #expect(calls(h).filter { $0 == "POST event" }.count == 1)
        #expect(serverDate(h, id) != nil)
    }

    @Test func aLaterDateOnTheServerIsNotMovedBack() async throws {
        let (h, store, id) = try await setUp(); defer { h.cleanup() }
        h.fake.state.withLock { $0.lastMade[id] = "2099-01-01T23:59:59Z" }
        store.recordMade(id)
        await store.sync(force: true)
        #expect(events(h).count == 1)
        #expect(!calls(h).contains("PATCH last-made"))
        #expect(store.summary(for: id)?.lastMade == (try date("2099-01-01T23:59:59Z")))
        store.undoMade(id)
        await store.sync(force: true)
        #expect(events(h).isEmpty)
        #expect(serverDate(h, id) == "2099-01-01T23:59:59Z")
    }

    @Test func serversWithoutHouseholdRecipesStillGetTheDate() async throws {
        let (h, store, id) = try await setUp(); defer { h.cleanup() }
        h.fake.state.withLock { $0.noHouseholdRecipes = true }
        store.recordMade(id)
        await store.sync(force: true)
        #expect(serverDate(h, id) != nil)
        store.undoMade(id)
        await store.sync(force: true)
        #expect(events(h).isEmpty)
        #expect(serverDate(h, id) == nil)
    }

    @Test func cookingAgainWithinTwelveHoursIsTheSameCooking() async throws {
        let (h, store, id) = try await setUp(); defer { h.cleanup() }
        let start = Date.now.addingTimeInterval(-13 * 3600)
        store.recordMade(id, now: start)
        store.recordMade(id, now: start.addingTimeInterval(11 * 3600))
        await store.sync(force: true)
        #expect(events(h).count == 1)
        store.recordMade(id)
        await store.sync(force: true)
        #expect(events(h).count == 2)
        #expect(store.summary(for: id)?.lastMade == store.madeEntry(for: id)?.madeAt)
    }

    @Test func ratingIsSentAndRemovalSendsZero() async throws {
        let (h, store, id) = try await setUp(); defer { h.cleanup() }
        store.setRating(4, for: id)
        #expect(store.summary(for: id)?.userRating == 4)
        try await eventually { h.fake.state.withLock { $0.ratings[id] } == 4 }
        await store.sync(force: true)
        #expect(store.summary(for: id)?.userRating == 4)

        h.fake.state.withLock { $0.madeStatus = failing }
        store.setRating(nil, for: id)
        await store.sync(force: true) // the server still has 4
        #expect(store.summary(for: id)?.userRating == nil)
        #expect(store.summary(for: id)?.rating == nil)
        let reopened = try relaunch(h, store)
        #expect(reopened.summary(for: id)?.userRating == nil)
        h.fake.state.withLock { $0.madeStatus = nil }
        await reopened.sync(force: true)
        #expect(calls(h) == ["POST rating 4", "POST rating 0"])
        #expect(h.fake.state.withLock { $0.ratings[id] } == nil)
        #expect(reopened.summary(for: id)?.userRating == nil)
    }

    @Test func ratingsOfRecipesThatAreNotFavoritesAreRead() async throws {
        let (h, store, id) = try await setUp(); defer { h.cleanup() }
        h.fake.state.withLock { $0.ratings[id] = 3 }
        await store.sync(force: true)
        #expect(store.summary(for: id)?.userRating == 3)
        #expect(store.summary(for: id)?.rating == 3)
        #expect(store.summary(for: id)?.isFavorite == false)
    }

    @Test func refreshPicksUpTheDateAndListingsKeepIt() async throws {
        let (h, store, id) = try await setUp(); defer { h.cleanup() }
        store.refreshInterval = 0
        h.fake.state.withLock { $0.lastMade[id] = "2026-03-01T17:00:00Z" }
        await store.refreshRecipe(id) // the recipe itself is unchanged
        let made = try date("2026-03-01T17:00:00Z")
        #expect(store.summary(for: id)?.lastMade == made)
        h.fake.state.withLock { $0.recipes[1].updated = "2026-02-01T10:00:00+00:00" }
        await store.sync(force: true) // the listing has no date
        #expect(store.summary(for: id)?.lastMade == made)
        h.fake.state.withLock { $0.madeStatus = failing }
        await store.refreshRecipe(id)
        #expect(store.summary(for: id)?.lastMade == made)
        h.fake.state.withLock { $0.madeStatus = nil; $0.lastMade[id] = nil }
        await store.refreshRecipe(id)
        #expect(store.summary(for: id)?.lastMade == nil)
    }

    @Test func aSyncStartedDuringAFailingSendTriesAgain() async throws {
        let (h, store, id) = try await setUp(); defer { h.cleanup() }
        var held = offline
        held.delay = 0.2
        let slow = held
        h.fake.state.withLock { $0.madeStatus = slow; $0.requests = [] }
        store.recordMade(id)
        try await eventually { h.fake.state.withLock { $0.requests.contains { $0.url?.path == "/api/recipes/timeline/events" } } }
        h.fake.state.withLock { $0.madeStatus = nil } // the connection is back before the first request gives up
        await store.sync(force: true)
        #expect(store.syncState == .idle)
        #expect(events(h).count == 1)
    }

    @Test func aChangeMadeDuringASendIsSentWithoutAnotherSync() async throws {
        let (h, store, id) = try await setUp(); defer { h.cleanup() }
        h.fake.state.withLock { $0.eventDelay = 0.2 }
        store.recordMade(id)
        try await eventually { events(h).count == 1 }
        store.setMadeNote("Good", for: id)
        store.setRating(5, for: id)
        try await eventually { events(h).first?.message == "Good" && h.fake.state.withLock { $0.ratings[id] } == 5 }
        #expect(calls(h).filter { $0 == "POST event" }.count == 1)
    }
}
