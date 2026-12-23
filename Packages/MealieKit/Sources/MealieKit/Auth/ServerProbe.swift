import Foundation

enum ServerProbe {
    /// Candidate base URLs for sloppy input, most likely first. Pasted page URLs are cut back to the deployment root.
    static func candidates(from input: String) -> [URL] {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        let hasScheme = text.lowercased().hasPrefix("http://") || text.lowercased().hasPrefix("https://")
        if !hasScheme { text = "//" + text.drop(while: { $0 == "/" }) }
        guard var components = URLComponents(string: text), let host = components.host?.lowercased(), !host.isEmpty else { return [] }
        components.query = nil; components.fragment = nil; components.user = nil; components.password = nil
        components.host = host
        // Keep a subpath deployment ("/mealie") but drop everything from the first app route on.
        let appRoutes: Set<String> = ["api", "g", "login", "admin", "docs", "recipe", "recipes", "r", "shopping-lists", "cookbooks", "household", "group", "user", "explore", "register"]
        var kept: [Substring] = []
        for part in components.path.split(separator: "/") {
            if appRoutes.contains(part.lowercased()) { break }
            kept.append(part)
        }
        components.path = kept.isEmpty ? "" : "/" + kept.joined(separator: "/")
        let schemes = hasScheme ? [components.scheme?.lowercased() ?? "https"] : (looksLocal(host: host, hasPort: components.port != nil) ? ["http", "https"] : ["https", "http"])
        return schemes.compactMap { scheme in
            var c = components
            c.scheme = scheme
            return c.url
        }
    }

    static func looksLocal(host: String, hasPort: Bool) -> Bool {
        if hasPort || host == "localhost" || !host.contains(".") || host.contains(":") { return true }
        if host.split(separator: ".").allSatisfy({ Int($0) != nil }) { return true }
        return [".local", ".lan", ".home", ".internal", ".localdomain", ".home.arpa"].contains { host.hasSuffix($0) }
    }

    private struct About: Decodable {
        var version: String, allowsPassword: Bool, oidcEnabled: Bool, oidcName: String?, reverseProxy: Bool
        init(from decoder: Decoder) throws {
            let c = try decoder.fields()
            guard let version = c.string("version") else { throw MealieError.notMealie }
            self.version = version
            // Every Mealie build reports these; this rejects arbitrary JSON from other apps.
            guard c.bool("production") != nil || c.bool("allowSignup", "allow_signup") != nil else { throw MealieError.notMealie }
            allowsPassword = c.bool("allowPasswordLogin", "allow_password_login") ?? true
            oidcEnabled = c.bool("enableOidc", "enable_oidc") ?? false
            oidcName = c.string("oidcProviderName", "oidc_provider_name")
            reverseProxy = c.bool("enableReverseProxyAuth", "enable_reverse_proxy_auth") ?? false
        }
    }

    static func probe(server: String, headers: [HTTPHeader], protocols: [AnyClass] = []) async throws -> ServerInfo {
        let urls = candidates(from: server)
        guard !urls.isEmpty else { throw MealieError.notMealie }
        var firstError: Error?
        for url in urls {
            do { return try await probe(base: url, headers: headers, protocols: protocols) } catch {
                if error is CancellationError { throw error }
                // A "not Mealie"/proxy answer is more useful than "can't connect" from the other scheme.
                if firstError == nil || (firstError as? MealieError)?.isConnectivity == true { firstError = error }
            }
        }
        throw firstError ?? MealieError.notMealie
    }

    private static func probe(base: URL, headers: [HTTPHeader], protocols: [AnyClass]) async throws -> ServerInfo {
        let client = APIClient(baseURL: base, headers: headers, timeout: 8, protocols: protocols)
        let (data, response) = try await client.send("/api/app/about", authenticated: false)
        let about: About
        do { about = try APIClient.decode(About.self, from: data) } catch MealieError.badResponse { throw MealieError.notMealie }
        // http -> https upgrades by the server itself are fine; anything else is not "this server".
        var root = base
        if let final = response.url, final.host() == base.host(), final.path.hasSuffix("/api/app/about") {
            root = URL(string: String(final.absoluteString.dropLast("/api/app/about".count))) ?? base
        }
        var info = ServerInfo(url: root, version: about.version, allowsPassword: about.allowsPassword,
                              oidcProviderName: about.oidcEnabled ? (about.oidcName ?? "OpenID") : nil, usesReverseProxyAuth: about.reverseProxy)
        if about.oidcEnabled {
            let probe = root == base ? client : APIClient(baseURL: root, headers: headers, timeout: 8, protocols: protocols)
            info.nativeOIDC = try? await nativeConfig(probe)
        }
        return info
    }

    private static func nativeConfig(_ client: APIClient) async throws -> NativeOIDCConfig? {
        struct Config: Decodable {
            var endpoint: URL, clientID: String, scope: String
            init(from decoder: Decoder) throws {
                let c = try decoder.fields()
                guard let e: String = c.string("authorization_endpoint", "authorizationEndpoint"), let url = URL(string: e),
                      let id = c.string("client_id", "clientId") else { throw MealieError.badResponse }
                endpoint = url; clientID = id; scope = c.string("scope") ?? "openid email profile groups"
            }
        }
        let config: Config = try await client.get("/api/auth/oauth/native/config")
        return NativeOIDCConfig(authorizationEndpoint: config.endpoint, clientID: config.clientID, scope: config.scope)
    }
}
