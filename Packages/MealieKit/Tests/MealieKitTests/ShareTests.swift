import Foundation
import Testing
@testable import MealieKit

@MainActor @Suite struct ShareTests {
    private let recipe = UUID()

    private func posts(_ fake: FakeMealie) -> Int {
        fake.state.withLock { $0.requests.filter { $0.httpMethod == "POST" && $0.url?.path == "/api/shared/recipes" }.count }
    }

    private func signedIn() async throws -> Harness {
        let h = Harness()
        try await h.signIn()
        return h
    }

    private func add(_ h: Harness, days: Double, recipeID: UUID? = nil) -> UUID {
        let id = UUID(), recipeID = recipeID ?? recipe
        h.fake.state.withLock { $0.shares.append((id, recipeID, Date.now.addingTimeInterval(days * 86_400))) }
        return id
    }

    private func link(_ h: Harness, _ token: UUID) -> String { "http://\(h.fake.host)/g/home/shared/r/\(token.uuidString.lowercased())" }

    @Test func createsWhenNoneThenReuses() async throws {
        let h = try await signedIn()
        defer { h.cleanup() }
        let first = try await h.session.shareLink(for: recipe)
        let token = try #require(h.fake.state.withLock { $0.shares.first?.id })
        #expect(first.absoluteString == link(h, token))
        #expect(try await h.session.shareLink(for: recipe) == first)
        #expect(posts(h.fake) == 1)
    }

    @Test func reusesTheLongestLived() async throws {
        let h = try await signedIn()
        defer { h.cleanup() }
        _ = add(h, days: 15)
        let longest = add(h, days: 29)
        _ = add(h, days: 90, recipeID: UUID())
        #expect(try await h.session.shareLink(for: recipe).absoluteString == link(h, longest))
        #expect(posts(h.fake) == 0)
    }

    @Test(arguments: [13.0, -1])
    func ignoresExpiringAndExpired(days: Double) async throws {
        let h = try await signedIn()
        defer { h.cleanup() }
        let old = add(h, days: days)
        #expect(try await h.session.shareLink(for: recipe).absoluteString != link(h, old))
        #expect(posts(h.fake) == 1)
    }

    @Test(arguments: [404, 500])
    func createsWhenListingFails(status: Int) async throws {
        let h = try await signedIn()
        defer { h.cleanup() }
        h.fake.state.withLock { $0.shareListingStatus = .json(["detail": "no"], status: status) }
        _ = try await h.session.shareLink(for: recipe)
        #expect(posts(h.fake) == 1)
    }

    @Test func urlKeepsSubpathAndGroup() {
        let token = UUID()
        var account = Account(serverURL: URL(string: "https://example.com/mealie")!, userID: UUID(), username: "a", displayName: "A", groupSlug: "family")
        #expect(account.sharedRecipeURL(token: token).absoluteString == "https://example.com/mealie/g/family/shared/r/\(token.uuidString.lowercased())")
        account.groupSlug = nil
        #expect(account.sharedRecipeURL(token: token).absoluteString == "https://example.com/mealie/g/home/shared/r/\(token.uuidString.lowercased())")
    }

    @Test func unauthorizedFlagsReauthentication() async throws {
        let h = try await signedIn()
        defer { h.cleanup() }
        h.fake.state.withLock { $0.allStatus = .json(["detail": "Unauthorized"], status: 401) }
        await #expect(throws: MealieError.unauthorized) { try await h.session.shareLink(for: recipe) }
        #expect(h.session.needsReauthentication)
    }

    @Test func offlineWithoutClient() async {
        let h = Harness()
        defer { h.cleanup() }
        await #expect(throws: MealieError.offline) { try await h.session.shareLink(for: recipe) }
        await #expect(throws: MealieError.offline) { try await AppSession.preview().shareLink(for: recipe) }
    }
}
