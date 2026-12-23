import CryptoKit
import Foundation

/// PKCE authorization request for the system-browser OIDC flow.
public struct OIDCAuthorizationRequest: Sendable, Hashable {
    public static let callbackScheme = "dk.frankbille.mealie"
    public static let redirectURI = "dk.frankbille.mealie://oauth/callback"

    public let url: URL
    public let codeVerifier: String
    public let state: String
    public let nonce: String

    public init(config: NativeOIDCConfig) {
        codeVerifier = Self.randomToken()
        state = Self.randomToken()
        nonce = Self.randomToken()
        let challenge = Data(SHA256.hash(data: Data(codeVerifier.utf8))).base64URLEncoded
        url = config.authorizationEndpoint.appending(queryItems: [
            .init(name: "response_type", value: "code"),
            .init(name: "client_id", value: config.clientID),
            .init(name: "redirect_uri", value: Self.redirectURI),
            .init(name: "scope", value: config.scope),
            .init(name: "state", value: state),
            .init(name: "nonce", value: nonce),
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"),
        ])
    }

    /// Returns the authorization code, or nil if the callback is not a valid answer to this request.
    public func code(fromCallback callback: URL) -> String? {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard items.first(where: { $0.name == "state" })?.value == state else { return nil }
        return items.first(where: { $0.name == "code" })?.value
    }

    private static func randomToken() -> String {
        Data((0..<32).map { _ in UInt8.random(in: .min ... .max) }).base64URLEncoded
    }
}

extension Data {
    var base64URLEncoded: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
