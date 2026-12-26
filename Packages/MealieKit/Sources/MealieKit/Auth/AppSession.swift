import CryptoKit
import Foundation
import Observation

/// Owns sign-in state. Every method ends in a long-lived API token stored in the Keychain.
@MainActor @Observable
public final class AppSession {
    public enum Phase { case signedOut, signedIn(RecipeStore) }

    public private(set) var phase: Phase
    public private(set) var account: Account?
    /// The server rejected our token. Local recipes stay usable; the UI offers to sign in again.
    public private(set) var needsReauthentication = false

    @ObservationIgnored private let credentials: CredentialStore
    @ObservationIgnored private let baseDirectory: URL
    @ObservationIgnored private let protocols: [AnyClass]
    @ObservationIgnored private var stored: StoredSession?
    @ObservationIgnored private var client: APIClient?
    /// Exposed so tests can wait for the sync that signing in starts, and for the best-effort token revocation.
    @ObservationIgnored private(set) var firstSync: Task<Void, Never>?
    @ObservationIgnored var revocation: Task<Void, Never>?

    private init(phase: Phase) {
        self.phase = phase
        credentials = InMemoryCredentialStore()
        baseDirectory = FileManager.default.temporaryDirectory
        protocols = []
    }

    init(credentials: CredentialStore, baseDirectory: URL, protocols: [AnyClass] = []) {
        self.credentials = credentials
        self.baseDirectory = baseDirectory
        self.protocols = protocols
        phase = .signedOut
        // A Keychain item can outlive a reinstall while the data directory does not; the store then simply resyncs.
        if let saved = credentials.load(), let store = makeStore(for: saved) {
            stored = saved
            account = saved.account
            phase = .signedIn(store)
        }
    }

    /// Restores the stored account synchronously, so launch goes straight to recipes even offline.
    public static func live() -> AppSession {
        let support = URL.applicationSupportDirectory.appending(path: "Mealie", directoryHint: .isDirectory)
        #if DEBUG
        let offline = ProcessInfo.processInfo.arguments.contains("-offline")
        if ProcessInfo.processInfo.arguments.contains("-slowSync") {
            for account in (try? FileManager.default.contentsOfDirectory(at: support, includingPropertiesForKeys: nil)) ?? [] {
                try? FileManager.default.removeItem(at: account.appending(path: "images"))
            }
            return AppSession(credentials: KeychainCredentialStore(), baseDirectory: support, protocols: [SlowProtocol.self])
        }
        return AppSession(credentials: KeychainCredentialStore(), baseDirectory: support, protocols: offline ? [OfflineProtocol.self] : [])
        #else
        return AppSession(credentials: KeychainCredentialStore(), baseDirectory: support)
        #endif
    }

    public static func preview() -> AppSession { AppSession(phase: .signedIn(.preview())) }

    /// Accepts sloppy input ("mealie.local:9925", trailing slashes, pasted page URLs); tries https then http.
    /// Throws `LocalizedError` with messages fit for display.
    public func probe(server: String, headers: [HTTPHeader]) async throws -> ServerInfo {
        try await ServerProbe.probe(server: server, headers: headers, protocols: protocols)
    }

    /// Signs in, or refreshes credentials when `needsReauthentication`. Throws `LocalizedError`.
    public func signIn(to server: ServerInfo, headers: [HTTPHeader], method: SignInMethod) async throws {
        let client = APIClient(baseURL: server.url, headers: headers, protocols: protocols)
        let sessionToken = try await obtainToken(client, method)
        client.update(token: sessionToken)
        let user: UserDTO
        do { user = try await client.get("/api/users/self") } catch MealieError.unauthorized {
            throw MealieError.invalidToken
        }

        var token = sessionToken, mintedID: Int?
        if case .apiToken = method {} else if let minted = try? await mintToken(client) {
            token = minted.token; mintedID = minted.id
        }
        let account = Account(serverURL: server.url, userID: user.id, username: user.username,
                              displayName: user.fullName.nonEmpty ?? user.username, groupSlug: user.groupSlug)
        let session = StoredSession(account: account, token: token, headers: headers, isLongLived: mintedID != nil || isAPIToken(method),
                                    mintedTokenID: mintedID ?? (stored?.account.isSameUser(as: account) == true ? stored?.mintedTokenID : nil))
        try credentials.save(session)

        if let old = stored, old.account.isSameUser(as: account), case .signedIn = phase, let live = self.client {
            // Same user, same server: keep the store and data, just swap the credentials.
            live.update(token: token, headers: headers)
            if let oldID = old.mintedTokenID, mintedID != nil { await revoke(oldID, using: live) }
        } else {
            teardownStore()
            guard let store = makeStore(for: session) else { throw MealieError.badResponse }
            // Another user or server: nothing from the previous account may remain.
            if let siblings = try? FileManager.default.contentsOfDirectory(at: baseDirectory, includingPropertiesForKeys: nil) {
                for url in siblings where url.lastPathComponent != accountDirectory(account).lastPathComponent { try? FileManager.default.removeItem(at: url) }
            }
            phase = .signedIn(store)
            firstSync = Task { await store.sync(force: true) }
        }
        stored = session
        self.account = account
        needsReauthentication = false
    }

    /// A public link to the recipe, made with Mealie's share tokens.
    public func shareLink(for recipeID: UUID) async throws -> URL {
        guard let client, let account else { throw MealieError.offline }
        do {
            return account.sharedRecipeURL(token: try await shareToken(for: recipeID, using: client))
        } catch MealieError.unauthorized {
            needsReauthentication = true
            throw MealieError.unauthorized
        }
    }

    /// Deletes credentials and all local data.
    public func signOut() {
        let old = stored, oldClient = client
        teardownStore()
        credentials.delete()
        stored = nil
        phase = .signedOut
        account = nil
        needsReauthentication = false
        try? FileManager.default.removeItem(at: baseDirectory)
        // Best effort: revoke the token we minted so it doesn't linger on the server.
        if let id = old?.mintedTokenID, let oldClient { revocation = Task { await revoke(id, using: oldClient) } }
    }

    // MARK: Internals

    private func isAPIToken(_ method: SignInMethod) -> Bool { if case .apiToken = method { true } else { false } }

    private func obtainToken(_ client: APIClient, _ method: SignInMethod) async throws -> String {
        struct Token: Decodable {
            var token: String
            init(from decoder: Decoder) throws {
                guard let t = try decoder.fields().string("access_token") else { throw MealieError.badResponse }
                token = t
            }
        }
        switch method {
        case .apiToken(let token), .webSession(let token):
            let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "Bearer ", with: "")
            guard !trimmed.isEmpty else { throw MealieError.invalidToken }
            return trimmed
        case .password(let username, let password):
            let unreserved = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
            let body = Data([("username", username), ("password", password), ("remember_me", "true")].map {
                "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: unreserved) ?? "")"
            }.joined(separator: "&").utf8)
            do {
                let data = try await client.send("/api/auth/token", method: "POST", body: body,
                                                 contentType: "application/x-www-form-urlencoded", authenticated: false).data
                return try APIClient.decode(Token.self, from: data).token
            } catch MealieError.unauthorized { throw MealieError.invalidCredentials }
        case .nativeOIDC(let code, let request):
            do {
                return try await client.post("/api/auth/oauth/native/token", json: [
                    "code": code, "code_verifier": request.codeVerifier, "redirect_uri": OIDCAuthorizationRequest.redirectURI, "nonce": request.nonce,
                ], authenticated: false, as: Token.self).token
            } catch MealieError.unauthorized { throw MealieError.invalidCredentials }
        }
    }

    private func mintToken(_ client: APIClient) async throws -> (token: String, id: Int?) {
        struct Minted: Decodable {
            var token: String, id: Int?
            init(from decoder: Decoder) throws {
                let c = try decoder.fields()
                guard let t = c.string("token") else { throw MealieError.tokenCreationFailed }
                token = t; id = c.int("id")
            }
        }
        let minted: Minted = try await client.post("/api/users/api-tokens", json: ["name": "Mealie iOS app", "integrationId": "generic"])
        return (minted.token, minted.id)
    }

    /// Reuses a link with enough life left, so repeated or cancelled shares don't pile up on the server.
    private nonisolated func shareToken(for recipeID: UUID, using client: APIClient) async throws -> UUID {
        struct Share: Decodable {
            var id: UUID, recipeID: UUID?, expiresAt: Date?
            init(from decoder: Decoder) throws {
                let c = try decoder.fields()
                guard let id = c.uuid("id") else { throw MealieError.badResponse }
                self.id = id
                recipeID = c.uuid("recipeId", "recipe_id")
                expiresAt = c.date("expiresAt", "expires_at")
            }
        }
        let recipe = recipeID.uuidString.lowercased()
        var existing: [Share] = []
        do {
            existing = try await client.get("/api/shared/recipes", query: [URLQueryItem(name: "recipe_id", value: recipe)],
                                            as: [Lossy<Share>].self).compactMap(\.value)
        } catch MealieError.notFound {} catch MealieError.server {}
        let minimumExpiry = Date.now.addingTimeInterval(14 * 86_400)
        let reusable = existing.filter { $0.recipeID == recipeID && ($0.expiresAt ?? .distantPast) >= minimumExpiry }
            .max { ($0.expiresAt ?? .distantPast) < ($1.expiresAt ?? .distantPast) }
        if let reusable { return reusable.id }
        return try await client.post("/api/shared/recipes", json: ["recipeId": recipe], as: Share.self).id
    }

    private nonisolated func revoke(_ id: Int, using client: APIClient) async {
        _ = try? await client.send("/api/users/api-tokens/\(id)", method: "DELETE")
    }

    private func accountDirectory(_ account: Account) -> URL {
        let digest = SHA256.hash(data: Data("\(account.serverURL.absoluteString.lowercased())|\(account.userID)".utf8))
        return baseDirectory.appending(path: digest.prefix(8).map { String(format: "%02x", $0) }.joined(), directoryHint: .isDirectory)
    }

    private func makeStore(for session: StoredSession) -> RecipeStore? {
        let directory = accountDirectory(session.account)
        guard let database = try? AppDatabase.open(directory: directory) else { return nil }
        var excluded = baseDirectory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? excluded.setResourceValues(values)
        let client = APIClient(baseURL: session.account.serverURL, headers: session.headers, token: session.token, protocols: protocols)
        let engine = SyncEngine(database: database, client: client, userID: session.account.userID, refreshesToken: !session.isLongLived) { [weak self] token in
            Task { @MainActor in self?.persist(token: token) }
        }
        let images = RecipeImageStore(directory: directory.appending(path: "images", directoryHint: .isDirectory), client: client)
        self.client = client
        return RecipeStore(backend: .init(database: database, engine: engine, client: client,
                                          displayName: session.account.displayName,
                                          needsReauthentication: { [weak self] in self?.needsReauthentication = true }), images: images)
    }

    private func persist(token: String) {
        guard var current = stored else { return }
        current.token = token
        stored = current
        try? credentials.save(current)
    }

    private func teardownStore() {
        if case .signedIn(let store) = phase { store.shutdown() }
        client = nil
    }
}
