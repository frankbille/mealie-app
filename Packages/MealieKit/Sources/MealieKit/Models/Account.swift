import Foundation

public struct Account: Hashable, Sendable, Codable {
    public var serverURL: URL
    public var userID: UUID
    public var username: String
    public var displayName: String
    /// Part of shared recipe addresses; nil for accounts stored before it was recorded.
    public var groupSlug: String?
    public init(serverURL: URL, userID: UUID, username: String, displayName: String, groupSlug: String? = nil) {
        self.groupSlug = groupSlug
        self.serverURL = serverURL; self.userID = userID; self.username = username; self.displayName = displayName
    }

    /// Ignores details that can change on the server, such as the display name.
    func isSameUser(as other: Account) -> Bool { serverURL == other.serverURL && userID == other.userID }

    /// The public page of a share token, readable without signing in.
    func sharedRecipeURL(token: UUID) -> URL {
        serverURL.appending(path: "g/\(groupSlug ?? "home")/shared/r/\(token.uuidString.lowercased())")
    }
}

/// Extra header sent with every request, e.g. Cloudflare Access or Authentik proxy tokens.
public struct HTTPHeader: Hashable, Sendable, Codable {
    public var name: String
    public var value: String
    public init(name: String, value: String) { self.name = name; self.value = value }
}

/// What the sign-in screen needs to know about a server.
public struct ServerInfo: Hashable, Sendable {
    public var url: URL
    public var version: String
    public var allowsPassword: Bool
    /// Display name of the identity provider when OIDC is enabled.
    public var oidcProviderName: String?
    /// Present on newer servers: enables sign-in through the system browser (passkeys work).
    public var nativeOIDC: NativeOIDCConfig?
    public var usesReverseProxyAuth: Bool
    public init(url: URL, version: String, allowsPassword: Bool, oidcProviderName: String? = nil,
                nativeOIDC: NativeOIDCConfig? = nil, usesReverseProxyAuth: Bool = false) {
        self.url = url; self.version = version; self.allowsPassword = allowsPassword
        self.oidcProviderName = oidcProviderName; self.nativeOIDC = nativeOIDC
        self.usesReverseProxyAuth = usesReverseProxyAuth
    }
}

public struct NativeOIDCConfig: Hashable, Sendable {
    public var authorizationEndpoint: URL
    public var clientID: String
    public var scope: String
    public init(authorizationEndpoint: URL, clientID: String, scope: String) {
        self.authorizationEndpoint = authorizationEndpoint; self.clientID = clientID; self.scope = scope
    }
}

/// Whatever the method, the result is exchanged for a long-lived API token so the user never signs in again.
public enum SignInMethod: Sendable {
    /// Local and LDAP accounts.
    case password(username: String, password: String)
    /// Token the user created in Mealie themselves.
    case apiToken(String)
    /// `mealie.access_token` cookie captured from the server's own web login (OIDC, reverse proxy, anything).
    case webSession(token: String)
    /// Authorization code from the system browser.
    case nativeOIDC(code: String, request: OIDCAuthorizationRequest)
}

public enum SyncState: Hashable, Sendable {
    case idle
    /// `progress` is 0...1, or nil while the amount of work is unknown.
    case syncing(progress: Double?)
    case offline
    case failed(message: String)
}
