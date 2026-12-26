import AuthenticationServices
import MealieKit
import Observation
import SwiftUI

struct HeaderRow: Identifiable {
    let id = UUID()
    var name = ""
    var value = ""
}

@MainActor @Observable
final class SignInModel {
    static let lastServerKey = "lastServer"

    var server: String
    var headers: [HeaderRow] = []
    var info: ServerInfo?
    var username = ""
    var password = ""
    var token = ""
    var isWorking = false
    var error: String?
    /// Offered when the system-browser flow fails, since some providers reject the app's redirect.
    var offerWebFallback = false
    var showWeb = false

    /// Opens a page in the system browser and returns the address it ends on, which has the given scheme.
    typealias Authenticate = (_ url: URL, _ callbackScheme: String) async throws -> URL

    @ObservationIgnored private let authenticate: Authenticate
    @ObservationIgnored private let defaults: UserDefaults

    init(server: String? = nil, defaults: UserDefaults = .standard, authenticate: @escaping Authenticate) {
        self.defaults = defaults
        self.authenticate = authenticate
        self.server = server ?? defaults.string(forKey: Self.lastServerKey) ?? ""
    }

    var httpHeaders: [HTTPHeader] {
        headers.compactMap { row in
            let name = row.name.trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? nil : HTTPHeader(name: name, value: row.value.trimmingCharacters(in: .whitespaces))
        }
    }

    var hasPrimaryMethod: Bool {
        guard let info else { return false }
        return info.allowsPassword || info.oidcProviderName != nil || info.nativeOIDC != nil
    }

    func connect(using session: AppSession) async {
        guard !server.trimmingCharacters(in: .whitespaces).isEmpty, !isWorking else { return }
        isWorking = true; error = nil
        defer { isWorking = false }
        do {
            let info = try await session.probe(server: server, headers: httpHeaders)
            defaults.set(info.url.absoluteString, forKey: Self.lastServerKey)
            withAnimation(.smooth) { self.info = info }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func changeServer() {
        withAnimation(.smooth) { info = nil; error = nil; offerWebFallback = false; password = ""; token = "" }
    }

    func signInWithPassword(using session: AppSession) async -> Bool {
        await signIn(using: session, .password(username: username.trimmingCharacters(in: .whitespaces), password: password))
    }

    func signInWithToken(using session: AppSession) async -> Bool {
        await signIn(using: session, .apiToken(token.trimmingCharacters(in: .whitespacesAndNewlines)))
    }

    func signInWithWeb(token: String, using session: AppSession) async -> Bool {
        showWeb = false
        return await signIn(using: session, .webSession(token: token))
    }

    func signInWithOIDC(using session: AppSession) async -> Bool {
        guard let info, let config = info.nativeOIDC, !isWorking else { return false }
        isWorking = true; error = nil; offerWebFallback = false
        defer { isWorking = false }
        let request = OIDCAuthorizationRequest(config: config)
        do {
            let callback = try await authenticate(request.url, OIDCAuthorizationRequest.callbackScheme)
            guard let code = request.code(fromCallback: callback) else {
                error = String(localized: "The identity provider didn't return a valid answer.")
                offerWebFallback = true
                return false
            }
            try await session.signIn(to: info, headers: httpHeaders, method: .nativeOIDC(code: code, request: request))
            return true
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            return false
        } catch {
            self.error = error.localizedDescription
            offerWebFallback = true
            return false
        }
    }

    private func signIn(using session: AppSession, _ method: SignInMethod) async -> Bool {
        guard let info, !isWorking else { return false }
        isWorking = true; error = nil
        defer { isWorking = false }
        do {
            try await session.signIn(to: info, headers: httpHeaders, method: method)
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }
}
