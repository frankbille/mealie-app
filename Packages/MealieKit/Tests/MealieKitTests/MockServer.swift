import Foundation
import os
@testable import MealieKit

struct MockResponse: Sendable {
    var status = 200
    var headers: [String: String] = ["Content-Type": "application/json"]
    var body = Data()
    var error: URLError?
    /// Holds the answer back, to let something happen while a request is under way.
    var delay: TimeInterval = 0
    static func json(_ object: Any, status: Int = 200) -> MockResponse {
        MockResponse(status: status, body: (try? JSONSerialization.data(withJSONObject: object)) ?? Data())
    }
    static func html(status: Int = 200) -> MockResponse {
        MockResponse(status: status, headers: ["Content-Type": "text/html"], body: Data("<html>Login</html>".utf8))
    }
    static func redirect(to url: String) -> MockResponse { MockResponse(status: 302, headers: ["Location": url]) }
    static func fail(_ code: URLError.Code) -> MockResponse { MockResponse(error: URLError(code)) }
    static let notFound = MockResponse.json(["detail": "Not Found"], status: 404)
}

/// Routes requests by host to in-process handlers, so tests never touch the network.
final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) -> MockResponse
    private static let handlers = OSAllocatedUnfairLock(initialState: [String: Handler]())
    static func register(host: String, _ handler: @escaping Handler) { handlers.withLock { $0[host] = handler } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        var mutable = self.request
        if mutable.httpBody == nil, let stream = mutable.httpBodyStream {
            stream.open(); defer { stream.close() }
            var data = Data(); var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable { let n = stream.read(&buffer, maxLength: buffer.count); if n <= 0 { break }; data.append(buffer, count: n) }
            mutable.httpBody = data
        }
        let request = mutable
        let handler = Self.handlers.withLock { $0[request.url?.host() ?? ""] }
        let response = handler?(request) ?? .fail(.cannotFindHost)
        if response.delay > 0 {
            DispatchQueue.global().asyncAfter(deadline: .now() + response.delay) { self.deliver(response, to: request) }
        } else {
            deliver(response, to: request)
        }
    }

    private func deliver(_ response: MockResponse, to request: URLRequest) {
        if let error = response.error { client?.urlProtocol(self, didFailWithError: error); return }
        guard let url = request.url, let http = HTTPURLResponse(url: url, statusCode: response.status, httpVersion: "HTTP/1.1", headerFields: response.headers) else { return }
        if (300..<400).contains(response.status), let location = response.headers["Location"].flatMap({ URL(string: $0, relativeTo: url) }) {
            var next = URLRequest(url: location.absoluteURL)
            next.allHTTPHeaderFields = request.allHTTPHeaderFields
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: http)
            return
        }
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: response.body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// A tiny in-memory Mealie: enough endpoints for sign-in and sync.
final class FakeMealie: @unchecked Sendable {
    struct Recipe {
        var id = UUID()
        var name: String
        var updated: String
        var malformed = false
        var favorite = false
        var tags: [String] = []
        var steps: [String] = ["Bake 20 minutes"]
    }
    struct Event {
        var id = UUID()
        var recipeID: UUID
        var userID: UUID
        var subject: String
        var message: String
        var timestamp: String
        var json: [String: Any] {
            ["id": id.uuidString.lowercased(), "recipeId": recipeID.uuidString.lowercased(), "userId": userID.uuidString.lowercased(),
             "subject": subject, "eventType": "comment", "eventMessage": message, "timestamp": timestamp]
        }
    }
    struct State {
        var recipes: [Recipe] = []
        var cookbooks: [(id: UUID, slug: String, recipes: [UUID])] = []
        var requests: [URLRequest] = []
        var detailFetches: [String] = []
        var failListingPage: Int?
        var listingStatus: MockResponse?
        var allStatus: MockResponse?
        var mintFails = false
        var tokens: [Int: String] = [:]
        var favoriteCalls: [String] = []
        var favoritesOffline = false
        var ratings: [UUID: Double] = [:]
        var events: [Event] = []
        var lastMade: [UUID: String] = [:]
        /// Answers every timeline, household, last-made and rating request with this.
        var madeStatus: MockResponse?
        /// Requests that change something there, as "METHOD kind".
        var madeCalls: [String] = []
        /// The next event is stored but its answer never arrives.
        var losesEventResponse = false
        var eventDelay: TimeInterval = 0
        /// An older server without the household endpoint.
        var noHouseholdRecipes = false
        var shares: [(id: UUID, recipeID: UUID, expiresAt: Date)] = []
        var shareListingStatus: MockResponse?
        /// Served for every media file; nil means there are none.
        var media: Data?
        var mediaStatus: MockResponse?
    }
    let host: String
    let userID = UUID()
    let state = OSAllocatedUnfairLock(initialState: State())
    var base: URL { URL(string: "http://\(host)")! }

    init(host: String = "m\(UUID().uuidString.prefix(8).lowercased()).test", recipes: [Recipe] = []) {
        self.host = host
        state.withLock { $0.recipes = recipes }
        MockURLProtocol.register(host: host) { [self] in handle($0) }
    }

    static func recipes(_ n: Int) -> [Recipe] { (0..<n).map { Recipe(name: "Recipe \($0)", updated: "2026-01-01T10:00:00.000000+00:00") } }

    func summaryJSON(_ r: Recipe) -> [String: Any] {
        ["id": r.id.uuidString.lowercased(), "slug": slug(r), "name": r.name, "image": "v1", "dateUpdated": r.updated, "updatedAt": r.updated,
         "createdAt": "2026-01-01T00:00:00Z", "recipeCategory": [], "tags": r.tags.map { ["id": UUID().uuidString, "name": $0, "slug": $0] }, "tools": []]
    }
    func slug(_ r: Recipe) -> String { r.name.lowercased().replacingOccurrences(of: " ", with: "-") }

    static func shareJSON(_ share: (id: UUID, recipeID: UUID, expiresAt: Date)) -> [String: Any] {
        ["id": share.id.uuidString.lowercased(), "recipeId": share.recipeID.uuidString.lowercased(), "groupId": UUID().uuidString.lowercased(),
         "expiresAt": share.expiresAt.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true).timeZone(separator: .omitted))]
    }

    func handle(_ request: URLRequest) -> MockResponse {
        let path = request.url?.path ?? ""
        let query = URLComponents(url: request.url ?? base, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let params = Dictionary(query.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        let q: @Sendable (String) -> String? = { params[$0] }
        return state.withLock { s in
            s.requests.append(request)
            if let all = s.allStatus { return all }
            if path.contains("/api/media/") {
                if let status = s.mediaStatus { return status }
                return s.media.map { MockResponse(headers: ["Content-Type": "image/webp"], body: $0) } ?? .notFound
            }
            if let made = handleMade(request, path: path, filter: q("queryFilter"), &s) { return made }
            switch (request.httpMethod ?? "GET", path) {
            case ("GET", "/api/app/about"):
                return .json(["production": true, "version": "v3.0.0", "allowPasswordLogin": true, "enableOidc": false, "allowSignup": false])
            case ("GET", "/api/shared/recipes"):
                if let status = s.shareListingStatus { return status }
                return .json(s.shares.filter { $0.recipeID.uuidString.lowercased() == q("recipe_id") }.map(Self.shareJSON))
            case ("POST", "/api/shared/recipes"):
                let body = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: String]
                guard let raw = body?["recipeId"], raw == raw.lowercased(), let recipeID = UUID(uuidString: raw) else { return .json(["detail": "bad"], status: 422) }
                let share = (id: UUID(), recipeID: recipeID, expiresAt: Date.now.addingTimeInterval(30 * 86_400))
                s.shares.append(share)
                return .json(Self.shareJSON(share), status: 201)
            case ("POST", "/api/auth/token"):
                let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
                return body.contains("password=secret") ? .json(["access_token": "session-token", "token_type": "bearer"]) : .json(["detail": "Unauthorized"], status: 401)
            case ("POST", "/api/auth/refresh"): return .json(["access_token": "refreshed-token"])
            case ("GET", "/api/users/self"):
                return request.value(forHTTPHeaderField: "Authorization") == nil ? .json(["detail": "Unauthorized"], status: 401)
                    : .json(["id": userID.uuidString.lowercased(), "username": "admin", "fullName": "Change Me"])
            case ("POST", "/api/users/api-tokens"):
                if s.mintFails { return .json(["detail": "no"], status: 500) }
                let id = s.tokens.count + 1
                s.tokens[id] = "api-token-\(id)"
                return .json(["name": "Mealie iOS app", "id": id, "token": "api-token-\(id)"])
            case ("DELETE", _) where path.hasPrefix("/api/users/api-tokens/"):
                s.tokens[Int(path.split(separator: "/").last ?? "") ?? 0] = nil
                return .json([:])
            case ("GET", "/api/recipes") where q("cookbook") != nil:
                let ids = s.cookbooks.first { $0.slug == q("cookbook") }?.recipes ?? []
                return .json(["page": 1, "per_page": 200, "total": ids.count, "total_pages": 1, "items": ids.map { ["id": $0.uuidString.lowercased()] }])
            case ("GET", "/api/recipes"):
                if let listing = s.listingStatus { return listing }
                let page = Int(q("page") ?? "1") ?? 1, per = Int(q("perPage") ?? "50") ?? 50
                if s.failListingPage == page { return .json(["detail": "boom"], status: 500) }
                let slice = Array(s.recipes.dropFirst((page - 1) * per).prefix(per))
                return .json(["page": page, "per_page": per, "total": s.recipes.count, "total_pages": max(1, (s.recipes.count + per - 1) / per), "items": slice.map(summaryJSON)])
            case ("GET", _) where path.hasPrefix("/api/recipes/"):
                let slug = String(path.dropFirst("/api/recipes/".count))
                guard let r = s.recipes.first(where: { self.slug($0) == slug }) else { return .notFound }
                s.detailFetches.append(slug)
                if r.malformed { return MockResponse(body: Data("[1,2".utf8)) }
                var json = summaryJSON(r)
                json["recipeIngredient"] = [["display": "1 cup flour", "quantity": 1, "unit": ["name": "cup"], "food": ["name": "flour"], "referenceId": UUID().uuidString], "garbage", ["quantity": "x"]]
                json["recipeInstructions"] = r.steps.map { ["text": $0, "title": "", "summary": "Bake"] }
                return .json(json)
            case ("GET", "/api/households/cookbooks"):
                return .json(["page": 1, "per_page": 50, "total": s.cookbooks.count, "total_pages": 1,
                              "items": s.cookbooks.map { ["id": $0.id.uuidString.lowercased(), "name": $0.slug, "slug": $0.slug, "description": "", "position": 1] }])
            case ("GET", _) where path.hasPrefix("/api/organizers/"):
                return .json(["page": 1, "per_page": 500, "total": 0, "total_pages": 1, "items": []])
            case ("GET", "/api/users/self/favorites"):
                return .json(["ratings": s.recipes.filter(\.favorite).map { ["recipeId": $0.id.uuidString.lowercased(), "rating": NSNull(), "isFavorite": true] }])
            case (let method, _) where path.contains("/favorites/"):
                if s.favoritesOffline { return .fail(.notConnectedToInternet) }
                let slug = String(path.split(separator: "/").last ?? "")
                s.favoriteCalls.append("\(method) \(slug)")
                if let i = s.recipes.firstIndex(where: { self.slug($0) == slug }) { s.recipes[i].favorite = method == "POST" }
                return .json([:])
            default: return .notFound
            }
        }
    }

    private func handleMade(_ request: URLRequest, path: String, filter: String?, _ s: inout State) -> MockResponse? {
        let timeline = "/api/recipes/timeline/events", household = "/api/households/self/recipes/"
        let isRating = path.hasPrefix("/api/users/") && path.contains("/ratings/")
        guard path.hasPrefix(timeline) || path.hasPrefix(household) || path.hasSuffix("/last-made") || path.hasSuffix("/ratings") || isRating
        else { return nil }
        if path == "/api/users/self/ratings" {
            let ids = Set(s.ratings.keys).union(s.recipes.filter(\.favorite).map(\.id))
            return .json(["ratings": ids.map { id -> [String: Any] in
                ["recipeId": id.uuidString.lowercased(), "rating": s.ratings[id].map { $0 as Any } ?? NSNull(),
                 "isFavorite": s.recipes.contains { $0.id == id && $0.favorite }]
            }])
        }
        if let status = s.madeStatus { return status }
        let method = request.httpMethod ?? "GET"
        let body = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any] ?? [:]
        let parts = path.split(separator: "/").map(String.init)
        if path.hasPrefix(household) {
            guard !s.noHouseholdRecipes, let r = s.recipes.first(where: { slug($0) == parts.last }) else { return .notFound }
            return .json(["recipeId": r.id.uuidString.lowercased(), "lastMade": s.lastMade[r.id].map { $0 as Any } ?? NSNull()])
        }
        if path.hasSuffix("/last-made") {
            guard let r = s.recipes.first(where: { slug($0) == parts[parts.count - 2] }) else { return .notFound }
            s.madeCalls.append("PATCH last-made")
            s.lastMade[r.id] = body["timestamp"] as? String
            return .json([:])
        }
        if isRating {
            guard let r = s.recipes.first(where: { slug($0) == parts.last }), let rating = body["rating"] as? Double else { return .notFound }
            s.madeCalls.append("POST rating \(Int(rating))")
            s.ratings[r.id] = rating > 0 ? rating : nil
            return .json([:])
        }
        if path == timeline, method == "GET" {
            let quoted = (filter ?? "").split(separator: "\"").map(String.init)
            let found = s.events.filter { quoted.count >= 4 && $0.recipeID.uuidString.lowercased() == quoted[1] && $0.timestamp == quoted[3] }
            return .json(["page": 1, "per_page": 5, "total": found.count, "items": found.map(\.json)])
        }
        if path == timeline {
            guard let recipe = (body["recipeId"] as? String).flatMap(UUID.init(uuidString:)), body["eventType"] as? String == "comment" else { return .notFound }
            let event = Event(recipeID: recipe, userID: userID, subject: body["subject"] as? String ?? "",
                              message: body["eventMessage"] as? String ?? "", timestamp: body["timestamp"] as? String ?? "")
            s.events.append(event)
            s.madeCalls.append("POST event")
            if s.losesEventResponse { s.losesEventResponse = false; return .fail(.networkConnectionLost) }
            var response = MockResponse.json(event.json, status: 201)
            response.delay = s.eventDelay
            return response
        }
        guard let i = s.events.firstIndex(where: { $0.id.uuidString.lowercased() == parts.last }) else { return .notFound }
        s.madeCalls.append("\(method) event")
        if method == "DELETE" { s.events.remove(at: i) } else {
            s.events[i].subject = body["subject"] as? String ?? ""
            s.events[i].message = body["eventMessage"] as? String ?? ""
        }
        return .json([:])
    }
}
