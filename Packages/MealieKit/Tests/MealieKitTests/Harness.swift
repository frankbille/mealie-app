import Foundation
@testable import MealieKit

@MainActor
struct Harness {
    let fake: FakeMealie
    let session: AppSession
    let credentials: InMemoryCredentialStore
    let directory: URL

    init(recipes: Int = 0, fake: FakeMealie? = nil, credentials: InMemoryCredentialStore = InMemoryCredentialStore(), directory: URL? = nil) {
        self.fake = fake ?? FakeMealie(recipes: FakeMealie.recipes(recipes))
        self.credentials = credentials
        self.directory = directory ?? FileManager.default.temporaryDirectory.appending(path: "mealie-test-\(UUID().uuidString)")
        session = AppSession(credentials: credentials, baseDirectory: self.directory, protocols: [MockURLProtocol.self])
    }

    var info: ServerInfo { ServerInfo(url: fake.base, version: "v3", allowsPassword: true) }

    func signIn(headers: [HTTPHeader] = []) async throws {
        try await session.signIn(to: info, headers: headers, method: .password(username: "admin", password: "secret"))
    }

    /// Signs in and waits for the sync that sign-in starts.
    func signedInStore(headers: [HTTPHeader] = []) async throws -> RecipeStore {
        try await signIn(headers: headers)
        guard case .signedIn(let store) = session.phase else { throw MealieError.badResponse }
        // Not one of its own: that could come just after this one, and then everything would be asked twice.
        await session.firstSync?.value
        return store
    }

    func cleanup() { try? FileManager.default.removeItem(at: directory) }
}
