import Foundation
import Testing
@testable import MealieKit

@Suite struct URLNormalisationTests {
    @Test(arguments: [
        ("mealie.example.com", ["https://mealie.example.com", "http://mealie.example.com"]),
        ("  Mealie.Example.com/  ", ["https://mealie.example.com", "http://mealie.example.com"]),
        ("192.168.1.20:9000", ["http://192.168.1.20:9000", "https://192.168.1.20:9000"]),
        ("mealie.local", ["http://mealie.local", "https://mealie.local"]),
        ("localhost:9925", ["http://localhost:9925", "https://localhost:9925"]),
        ("http://nas:9000/", ["http://nas:9000"]),
        ("https://example.com/mealie/", ["https://example.com/mealie"]),
        ("https://example.com/mealie/g/home/r/pasta?x=1#top", ["https://example.com/mealie"]),
        ("https://example.com/login", ["https://example.com"]),
        ("example.com/api/docs", ["https://example.com", "http://example.com"]),
    ])
    func candidates(input: String, expected: [String]) {
        #expect(ServerProbe.candidates(from: input).map(\.absoluteString) == expected)
    }

    @Test func garbage() { #expect(ServerProbe.candidates(from: "").isEmpty && ServerProbe.candidates(from: "   ").isEmpty) }
}

@Suite(.serialized) struct ProbeTests {
    @Test func httpsFirstThenHttp() async throws {
        let host = "p\(UUID().uuidString.prefix(6).lowercased()).example.com"
        let seen = LockedArray<String>()
        MockURLProtocol.register(host: host) { request in
            seen.append(request.url?.scheme ?? "")
            if request.url?.scheme == "https" { return .fail(.cannotConnectToHost) }
            return .json(["production": true, "version": "v1.12.0", "allowSignup": false])
        }
        let info = try await ServerProbe.probe(server: host, headers: [], protocols: [MockURLProtocol.self])
        #expect(seen.values == ["https", "http"])
        #expect(info.url.scheme == "http" && info.version == "v1.12.0" && info.allowsPassword)
    }

    @Test func notMealieAndProxyAnswers() async {
        let host = "n\(UUID().uuidString.prefix(6).lowercased()).example.com"
        MockURLProtocol.register(host: host) { _ in .json(["hello": "world"]) }
        await #expect(throws: MealieError.notMealie) { try await ServerProbe.probe(server: "https://\(host)", headers: [], protocols: [MockURLProtocol.self]) }
        MockURLProtocol.register(host: host) { _ in .html() }
        await #expect(throws: MealieError.blockedByProxy) { try await ServerProbe.probe(server: "https://\(host)", headers: [], protocols: [MockURLProtocol.self]) }
    }

    @Test func oidcNativeConfigAndOlderServers() async throws {
        let host = "o\(UUID().uuidString.prefix(6).lowercased()).example.com"
        let about = MockResponse.json(["production": true, "version": "v3.5.0", "enableOidc": true, "oidcProviderName": "Authentik", "allowPasswordLogin": false] as [String: Any])
        MockURLProtocol.register(host: host) { request in
            request.url?.path == "/api/auth/oauth/native/config"
                ? .json(["authorization_endpoint": "https://idp.test/auth", "client_id": "mealie", "scope": "openid email"]) : about
        }
        var info = try await ServerProbe.probe(server: "https://\(host)", headers: [], protocols: [MockURLProtocol.self])
        #expect(info.oidcProviderName == "Authentik" && !info.allowsPassword)
        #expect(info.nativeOIDC?.clientID == "mealie" && info.nativeOIDC?.authorizationEndpoint.host() == "idp.test")
        MockURLProtocol.register(host: host) { request in request.url?.path == "/api/auth/oauth/native/config" ? .notFound : about }
        info = try await ServerProbe.probe(server: "https://\(host)", headers: [], protocols: [MockURLProtocol.self])
        #expect(info.nativeOIDC == nil && info.oidcProviderName == "Authentik")
    }

    @Test func customHeadersAreSentToTheServer() async throws {
        let host = "h\(UUID().uuidString.prefix(6).lowercased()).example.com"
        let value = LockedArray<String>()
        MockURLProtocol.register(host: host) { request in
            value.append(request.value(forHTTPHeaderField: "CF-Access-Client-Id") ?? "none")
            return .json(["production": true, "version": "v3"])
        }
        _ = try await ServerProbe.probe(server: "https://\(host)", headers: [.init(name: "CF-Access-Client-Id", value: "abc")], protocols: [MockURLProtocol.self])
        #expect(value.values == ["abc"])
    }

    @Test func redirectToAnotherOriginDropsTokenAndHeaders() async throws {
        let a = "a\(UUID().uuidString.prefix(6).lowercased()).test", b = "b\(UUID().uuidString.prefix(6).lowercased()).test"
        let atB = LockedArray<[String: String]>(), sameOrigin = LockedArray<[String: String]>()
        MockURLProtocol.register(host: a) { request in
            if request.url?.path == "/api/x" { return .redirect(to: "http://\(b)/landing") }
            if request.url?.path == "/api/y" { return .redirect(to: "/api/z") }
            sameOrigin.append(request.allHTTPHeaderFields ?? [:])
            return .json([:])
        }
        MockURLProtocol.register(host: b) { request in atB.append(request.allHTTPHeaderFields ?? [:]); return .json([:]) }
        let client = APIClient(baseURL: URL(string: "http://\(a)")!, headers: [.init(name: "X-Proxy", value: "secret")], token: "tok", protocols: [MockURLProtocol.self])
        _ = try await client.send("/api/x")
        #expect(atB.values.count == 1)
        #expect(atB.values[0]["Authorization"] == nil && atB.values[0]["X-Proxy"] == nil)
        _ = try await client.send("/api/y")
        #expect(sameOrigin.values.last?["Authorization"] == "Bearer tok" && sameOrigin.values.last?["X-Proxy"] == "secret")
    }
}

@Suite(.serialized) @MainActor struct SignInTests {
    @Test func passwordMintsLongLivedToken() async throws {
        let h = Harness(recipes: 1); defer { h.cleanup() }
        try await h.signIn(headers: [.init(name: "X-Proxy", value: "p")])
        let stored = try #require(h.credentials.load())
        #expect(stored.token == "api-token-1" && stored.isLongLived && stored.mintedTokenID == 1)
        #expect(stored.headers == [.init(name: "X-Proxy", value: "p")])
        #expect(stored.account.username == "admin" && stored.account.displayName == "Change Me")
        let requests = h.fake.state.withLock { $0.requests }
        let login = try #require(requests.first { $0.url?.path == "/api/auth/token" })
        let body = String(data: login.httpBody ?? Data(), encoding: .utf8) ?? ""
        #expect(body.contains("remember_me=true") && body.contains("username=admin") && login.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        #expect(login.value(forHTTPHeaderField: "X-Proxy") == "p")
        let mint = try #require(requests.first { $0.url?.path == "/api/users/api-tokens" })
        #expect(mint.value(forHTTPHeaderField: "Authorization") == "Bearer session-token")
        #expect(String(data: mint.httpBody ?? Data(), encoding: .utf8)?.contains("generic") == true)
    }

    @Test func wrongPassword() async {
        let h = Harness(recipes: 0); defer { h.cleanup() }
        await #expect(throws: MealieError.invalidCredentials) {
            try await h.session.signIn(to: h.info, headers: [], method: .password(username: "a", password: "wrong"))
        }
        #expect(h.credentials.load() == nil)
    }

    @Test func passwordWithSpecialCharactersIsEncoded() async throws {
        let h = Harness(recipes: 0); defer { h.cleanup() }
        _ = try? await h.session.signIn(to: h.info, headers: [], method: .password(username: "a+b@x.dk", password: "p&ss=w+rd æ"))
        let body = h.fake.state.withLock { $0.requests.first { $0.url?.path == "/api/auth/token" }?.httpBody }.flatMap { String(data: $0, encoding: .utf8) }
        #expect(body == "username=a%2Bb%40x.dk&password=p%26ss%3Dw%2Brd%20%C3%A6&remember_me=true")
    }

    @Test func mintFailureKeepsSessionTokenAndRefreshesOnSync() async throws {
        let h = Harness(recipes: 1); defer { h.cleanup() }
        h.fake.state.withLock { $0.mintFails = true }
        let store = try await h.signedInStore()
        let stored = try #require(h.credentials.load())
        #expect(!stored.isLongLived && stored.token == "refreshed-token" && stored.mintedTokenID == nil)
        #expect(store.recipes.count == 1)
        #expect(h.fake.state.withLock { $0.requests.contains { $0.url?.path == "/api/auth/refresh" } })
    }

    @Test func apiTokenIsUsedAsGivenWithoutMinting() async throws {
        let h = Harness(recipes: 0); defer { h.cleanup() }
        try await h.session.signIn(to: h.info, headers: [], method: .apiToken("  Bearer my-token "))
        #expect(h.credentials.load()?.token == "my-token" && h.credentials.load()?.isLongLived == true)
        #expect(!h.fake.state.withLock { $0.requests.contains { $0.url?.path == "/api/users/api-tokens" } })
    }

    @Test func webSessionAndNativeOIDCExchange() async throws {
        let h = Harness(recipes: 0); defer { h.cleanup() }
        try await h.session.signIn(to: h.info, headers: [], method: .webSession(token: "cookie-token"))
        #expect(h.credentials.load()?.mintedTokenID == 1)
        let seen = LockedArray<Data>()
        let host = "oidc\(UUID().uuidString.prefix(6).lowercased()).test"
        let inner = h.fake
        MockURLProtocol.register(host: host) { request in
            if request.url?.path == "/api/auth/oauth/native/token" {
                seen.append(request.httpBody ?? Data())
                return .json(["access_token": "oidc-session"])
            }
            return inner.handle(request)
        }
        let oidc = OIDCAuthorizationRequest(config: .init(authorizationEndpoint: URL(string: "https://idp.test/a")!, clientID: "c", scope: "openid"))
        let info = ServerInfo(url: URL(string: "http://\(host)")!, version: "3", allowsPassword: false)
        try await h.session.signIn(to: info, headers: [], method: .nativeOIDC(code: "abc", request: oidc))
        let raw = try #require(seen.values.first)
        let body = try #require(JSONSerialization.jsonObject(with: raw) as? [String: Any])
        #expect(body["code"] as? String == "abc" && body["code_verifier"] as? String == oidc.codeVerifier)
        #expect(body["nonce"] as? String == oidc.nonce && body["redirect_uri"] as? String == OIDCAuthorizationRequest.redirectURI)
    }

    @Test func sameUserKeepsDataDifferentServerWipes() async throws {
        let h = Harness(recipes: 4); defer { h.cleanup() }
        let store = try await h.signedInStore()
        #expect(store.recipes.count == 4)
        h.fake.state.withLock { $0.allStatus = .json(["detail": "x"], status: 401) }
        await store.sync(force: true)
        #expect(h.session.needsReauthentication)
        h.fake.state.withLock { $0.allStatus = nil }
        try await h.signIn()
        #expect(!h.session.needsReauthentication)
        guard case .signedIn(let same) = h.session.phase else { Issue.record("signed out"); return }
        #expect(same === store && same.recipes.count == 4)
        // The old minted token was revoked in favour of the new one.
        #expect(h.fake.state.withLock { Set($0.tokens.keys) } == [2])
        // Another server: nothing is kept.
        let other = FakeMealie(recipes: FakeMealie.recipes(1))
        try await h.session.signIn(to: ServerInfo(url: other.base, version: "3", allowsPassword: true), headers: [], method: .password(username: "x", password: "secret"))
        guard case .signedIn(let fresh) = h.session.phase else { Issue.record("signed out"); return }
        #expect(fresh !== store)
        await fresh.sync(force: true)
        #expect(fresh.recipes.count == 1)
        let dirs = try FileManager.default.contentsOfDirectory(atPath: h.directory.path)
        #expect(dirs.count == 1, "\(dirs)")
    }

    @Test func signOutRevokesTokenAndDeletesEverything() async throws {
        let h = Harness(recipes: 2); defer { h.cleanup() }
        _ = try await h.signedInStore()
        #expect(h.fake.state.withLock { $0.tokens.count } == 1)
        h.session.signOut()
        await h.session.revocation?.value
        #expect(h.fake.state.withLock { $0.tokens.isEmpty })
        #expect(h.credentials.load() == nil && h.session.account == nil)
        #expect(!FileManager.default.fileExists(atPath: h.directory.path))
        guard case .signedOut = h.session.phase else { Issue.record("still signed in"); return }
    }

    @Test func restoreWithoutLocalDataJustResyncs() async throws {
        let h = Harness(recipes: 3); defer { h.cleanup() }
        _ = try await h.signedInStore()
        try? FileManager.default.removeItem(at: h.directory) // simulates a reinstall that kept the Keychain
        let again = Harness(fake: h.fake, credentials: h.credentials, directory: h.directory)
        guard case .signedIn(let store) = again.session.phase else { Issue.record("not restored"); return }
        #expect(store.recipes.isEmpty)
        await store.sync(force: true)
        #expect(store.recipes.count == 3)
    }
}

final class LockedArray<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [T] = []
    func append(_ value: T) { lock.lock(); storage.append(value); lock.unlock() }
    var values: [T] { lock.lock(); defer { lock.unlock() }; return storage }
}
