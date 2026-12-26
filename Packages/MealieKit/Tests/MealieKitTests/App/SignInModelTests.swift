import AuthenticationServices
import Foundation
import Testing
@testable import AppLogic
@testable import MealieKit

@MainActor struct SignInModelTests {
    private let test = TestDefaults()

    private func model(_ server: String? = nil, authenticate: @escaping SignInModel.Authenticate = { _, _ in throw URLError(.unknown) }) -> SignInModel {
        SignInModel(server: server, defaults: test.defaults, authenticate: authenticate)
    }

    private func connected(_ h: Harness) async -> SignInModel {
        let model = model(h.fake.base.absoluteString)
        await model.connect(using: h.session)
        return model
    }

    private func isSignedOut(_ session: AppSession) -> Bool { if case .signedOut = session.phase { true } else { false } }

    @Test func aGoodPasswordSignsIn() async throws {
        let h = Harness()
        defer { h.cleanup() }
        let model = await connected(h)
        #expect(model.info?.url == h.fake.base && model.hasPrimaryMethod && model.error == nil)
        model.username = "  admin "
        model.password = "secret"
        #expect(await model.signInWithPassword(using: h.session))
        #expect(!isSignedOut(h.session) && model.error == nil && !model.isWorking)
        let login = h.fake.state.withLock { $0.requests.first { $0.url?.path == "/api/auth/token" }?.httpBody }
        #expect(String(decoding: login ?? Data(), as: UTF8.self).hasPrefix("username=admin&"))
    }

    @Test func aWrongPasswordShowsAnErrorAndStaysSignedOut() async {
        let h = Harness()
        defer { h.cleanup() }
        let model = await connected(h)
        model.username = "admin"
        model.password = "wrong"
        #expect(await model.signInWithPassword(using: h.session) == false)
        #expect(model.error == MealieError.invalidCredentials.localizedDescription)
        #expect(isSignedOut(h.session) && !model.isWorking && h.credentials.load() == nil)
    }

    @Test func anUnreachableServerShowsAnErrorAndNoMethods() async {
        let h = Harness()
        defer { h.cleanup() }
        let model = model("http://nowhere-\(UUID().uuidString.lowercased()).test")
        await model.connect(using: h.session)
        #expect(model.error != nil && model.info == nil && !model.hasPrimaryMethod && !model.isWorking)
        #expect(test.defaults.string(forKey: SignInModel.lastServerKey) == nil)
    }

    @Test func aServerThatIsNotMealieShowsAnErrorAndNoMethods() async {
        let h = Harness()
        defer { h.cleanup() }
        MockURLProtocol.register(host: h.fake.host) { _ in .json(["hello": "world"]) }
        let model = await connected(h)
        #expect(model.error == MealieError.notMealie.localizedDescription)
        #expect(model.info == nil && !model.hasPrimaryMethod && !model.isWorking)
    }

    @Test func nothingHappensWithoutAServerAddress() async {
        let h = Harness()
        defer { h.cleanup() }
        let model = model("   ")
        await model.connect(using: h.session)
        #expect(model.error == nil && model.info == nil && h.fake.state.withLock { $0.requests.isEmpty })
    }

    @Test func theServerAddressIsRememberedForNextTime() async {
        let h = Harness()
        defer { h.cleanup() }
        #expect(model().server == "")
        _ = await connected(h)
        #expect(model().server == h.fake.base.absoluteString)
        #expect(model("other.test").server == "other.test")
    }

    @Test func aPastedAPITokenIsTrimmed() async {
        let h = Harness()
        defer { h.cleanup() }
        let model = await connected(h)
        model.token = "  my-token\n"
        #expect(await model.signInWithToken(using: h.session))
        #expect(h.credentials.load()?.token == "my-token")
    }

    @Test func customHeadersAreTrimmedAndBlankOnesDropped() async {
        let h = Harness()
        defer { h.cleanup() }
        let model = model(h.fake.base.absoluteString)
        model.headers = [HeaderRow(name: " X-Proxy ", value: " p "), HeaderRow(name: "  ", value: "lost"), HeaderRow()]
        #expect(model.httpHeaders == [HTTPHeader(name: "X-Proxy", value: "p")])
        await model.connect(using: h.session)
        #expect(h.fake.state.withLock { $0.requests.last?.value(forHTTPHeaderField: "X-Proxy") } == "p")
    }

    @Test func signingInThroughTheWebPageClosesItAndSignsIn() async {
        let h = Harness()
        defer { h.cleanup() }
        let model = await connected(h)
        model.showWeb = true
        #expect(await model.signInWithWeb(token: "cookie-token", using: h.session))
        #expect(!model.showWeb && !isSignedOut(h.session))
    }

    /// A model connected to a server that offers system-browser sign-in.
    private func oidc(_ h: Harness, authenticate: @escaping SignInModel.Authenticate) async -> SignInModel {
        let fake = h.fake
        MockURLProtocol.register(host: fake.host) { request in
            switch request.url?.path {
            case "/api/app/about": .json(["production": true, "version": "v3", "enableOidc": true, "allowPasswordLogin": false] as [String: Any])
            case "/api/auth/oauth/native/config": .json(["authorization_endpoint": "https://idp.test/auth", "client_id": "mealie"])
            case "/api/auth/oauth/native/token": .json(["access_token": "oidc-session"])
            default: fake.handle(request)
            }
        }
        let model = model(fake.base.absoluteString, authenticate: authenticate)
        await model.connect(using: h.session)
        return model
    }

    private nonisolated static func callback(for url: URL, state: String? = nil) -> URL {
        let asked = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "state" }?.value ?? ""
        return URL(string: "\(OIDCAuthorizationRequest.redirectURI)?code=abc&state=\(state ?? asked)")!
    }

    @Test func systemBrowserSignInSucceeds() async {
        let h = Harness()
        defer { h.cleanup() }
        var scheme = ""
        let model = await oidc(h) { url, callbackScheme in
            scheme = callbackScheme
            return Self.callback(for: url)
        }
        #expect(model.info?.nativeOIDC != nil && model.hasPrimaryMethod)
        #expect(await model.signInWithOIDC(using: h.session))
        #expect(scheme == OIDCAuthorizationRequest.callbackScheme)
        #expect(!isSignedOut(h.session) && model.error == nil && !model.offerWebFallback && !model.isWorking)
    }

    @Test func cancellingTheSystemBrowserIsNotAnError() async {
        let h = Harness()
        defer { h.cleanup() }
        let model = await oidc(h) { _, _ in throw ASWebAuthenticationSessionError(.canceledLogin) }
        #expect(await model.signInWithOIDC(using: h.session) == false)
        #expect(model.error == nil && !model.offerWebFallback && !model.isWorking && isSignedOut(h.session))
    }

    @Test func aFailedSystemBrowserOffersTheWebPage() async {
        let h = Harness()
        defer { h.cleanup() }
        let model = await oidc(h) { _, _ in throw ASWebAuthenticationSessionError(.presentationContextInvalid) }
        #expect(await model.signInWithOIDC(using: h.session) == false)
        #expect(model.error != nil && model.offerWebFallback && !model.isWorking && isSignedOut(h.session))
    }

    @Test func anAnswerToAnotherRequestIsRefusedAndOffersTheWebPage() async {
        let h = Harness()
        defer { h.cleanup() }
        let model = await oidc(h) { url, _ in Self.callback(for: url, state: "someone-elses") }
        #expect(await model.signInWithOIDC(using: h.session) == false)
        #expect(model.error != nil && model.offerWebFallback && !model.isWorking && isSignedOut(h.session))
    }

    @Test func changingServerClearsTheSecrets() async {
        let h = Harness()
        defer { h.cleanup() }
        let model = await oidc(h) { _, _ in throw URLError(.badServerResponse) }
        _ = await model.signInWithOIDC(using: h.session)
        model.password = "secret"
        model.token = "token"
        model.changeServer()
        #expect(model.info == nil && model.error == nil && !model.offerWebFallback)
        #expect(model.password == "" && model.token == "" && !model.server.isEmpty)
    }
}
