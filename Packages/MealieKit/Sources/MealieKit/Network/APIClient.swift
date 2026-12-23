import Foundation
import os

/// Thin async wrapper over URLSession for one Mealie server. Credentials can be swapped without a new session.
final class APIClient: Sendable {
    struct Credentials: Sendable { var token: String?; var headers: [HTTPHeader] }

    let baseURL: URL
    private let credentials: OSAllocatedUnfairLock<Credentials>
    private let session: URLSession
    /// For addresses outside the server: no token, headers, cookies or stored credentials.
    private let anonymous: URLSession

    init(baseURL: URL, headers: [HTTPHeader] = [], token: String? = nil, timeout: TimeInterval = 10, protocols: [AnyClass] = []) {
        self.baseURL = baseURL
        let credentials = OSAllocatedUnfairLock(initialState: Credentials(token: token, headers: headers))
        self.credentials = credentials
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = 300
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpMaximumConnectionsPerHost = 8
        configuration.urlCache = nil
        if !protocols.isEmpty { configuration.protocolClasses = protocols }
        let plain = URLSessionConfiguration.ephemeral
        plain.timeoutIntervalForRequest = timeout
        plain.timeoutIntervalForResource = 60
        plain.httpCookieStorage = nil
        plain.httpShouldSetCookies = false
        plain.urlCredentialStorage = nil
        plain.urlCache = nil
        if !protocols.isEmpty { plain.protocolClasses = protocols }
        anonymous = URLSession(configuration: plain)
        session = URLSession(configuration: configuration, delegate: RedirectGuard { credentials.withLock { $0.headers.map(\.name) } }, delegateQueue: nil)
    }

    var token: String? { credentials.withLock(\.token) }
    var headers: [HTTPHeader] { credentials.withLock(\.headers) }
    func update(token: String?, headers: [HTTPHeader]? = nil) {
        credentials.withLock { $0.token = token; if let headers { $0.headers = headers } }
    }

    /// GET of a foreign address, without anything that identifies the user. The body is nil when larger than `limit`.
    func external(_ url: URL, limit: Int) async throws -> (data: Data?, status: Int) {
        let (file, response) = try await anonymous.download(from: url)
        defer { try? FileManager.default.removeItem(at: file) }
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return (size <= limit ? try Data(contentsOf: file) : nil, http.statusCode)
    }

    static func segment(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? value
    }

    func request(_ path: String, method: String = "GET", query: [URLQueryItem] = [], body: Data? = nil,
                 contentType: String? = nil, authenticated: Bool = true) -> URLRequest? {
        guard var components = URLComponents(string: baseURL.absoluteString + path) else { return nil }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        let current = credentials.withLock { $0 }
        for header in current.headers where !header.name.isEmpty { request.setValue(header.value, forHTTPHeaderField: header.name) }
        if authenticated, let token = current.token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let contentType { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        return request
    }

    /// Performs the request and maps transport and HTTP failures to `MealieError`.
    @discardableResult
    func send(_ path: String, method: String = "GET", query: [URLQueryItem] = [], body: Data? = nil,
              contentType: String? = nil, authenticated: Bool = true) async throws -> (data: Data, response: HTTPURLResponse) {
        guard let request = request(path, method: method, query: query, body: body, contentType: contentType, authenticated: authenticated)
        else { throw MealieError.badResponse }
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request) } catch { throw MealieError.from(error, host: baseURL.host() ?? "") }
        guard let http = response as? HTTPURLResponse else { throw MealieError.badResponse }
        switch http.statusCode {
        case 200..<300: return (data, http)
        case 401: throw Self.looksLikeJSON(data) ? MealieError.unauthorized : MealieError.blockedByProxy
        case 403: throw Self.looksLikeJSON(data) ? MealieError.forbidden : MealieError.blockedByProxy
        case 404: throw MealieError.notFound
        default: throw Self.looksLikeJSON(data) || data.isEmpty ? MealieError.server(http.statusCode) : MealieError.blockedByProxy
        }
    }

    func get<T: Decodable>(_ path: String, query: [URLQueryItem] = [], as type: T.Type = T.self) async throws -> T {
        try Self.decode(T.self, from: try await send(path, query: query).data)
    }

    func post<T: Decodable>(_ path: String, json: [String: Any], authenticated: Bool = true, as type: T.Type = T.self) async throws -> T {
        let body = try JSONSerialization.data(withJSONObject: json)
        return try Self.decode(T.self, from: try await send(path, method: "POST", body: body, contentType: "application/json", authenticated: authenticated).data)
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do { return try JSONDecoder().decode(T.self, from: data) } catch {
            throw looksLikeJSON(data) ? MealieError.badResponse : MealieError.blockedByProxy
        }
    }

    static func looksLikeJSON(_ data: Data) -> Bool {
        data.first(where: { $0 > 32 }).map { $0 == UInt8(ascii: "{") || $0 == UInt8(ascii: "[") } ?? false
    }
}

/// Never forwards the bearer token or user headers to another origin (scheme, host or port) on redirect.
private final class RedirectGuard: NSObject, URLSessionTaskDelegate, Sendable {
    private let protectedHeaders: @Sendable () -> [String]
    init(protectedHeaders: @escaping @Sendable () -> [String]) { self.protectedHeaders = protectedHeaders }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        var request = request
        if Self.origin(request.url) != Self.origin(task.originalRequest?.url) {
            for name in protectedHeaders() + ["Authorization"] { request.setValue(nil, forHTTPHeaderField: name) }
        }
        completionHandler(request)
    }

    static func origin(_ url: URL?) -> String {
        guard let url, let host = url.host()?.lowercased() else { return "" }
        let scheme = url.scheme?.lowercased() ?? ""
        return "\(scheme)://\(host):\(url.port ?? (scheme == "https" ? 443 : 80))"
    }
}
