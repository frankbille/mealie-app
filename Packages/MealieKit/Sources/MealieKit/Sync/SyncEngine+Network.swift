import Foundation

extension MealieError {
    /// Errors that mean "stop syncing" rather than "skip this item".
    var stopsSync: Bool {
        switch self { case .unauthorized, .blockedByProxy, .offline, .timedOut, .unreachable, .secureConnection: true; default: false }
    }
}

struct Listing<T: Sendable>: Sendable {
    var items: [T] = []
    var rawCount = 0
    var total: Int?
    /// Everything the server said it has was received.
    var isComplete: Bool { total.map { rawCount >= $0 } ?? true }
}

extension APIClient {
    /// Pages through a list endpoint. Accepts paginated objects (all versions since 1.0) and bare arrays (older organizers).
    func listAll<T: Decodable & Sendable>(_ path: String, query: [URLQueryItem] = [], perPage: Int = 200, as type: T.Type = T.self) async throws -> Listing<T> {
        var result = Listing<T>()
        var page = 1
        while page <= 1000 {
            try Task.checkCancellation()
            let data = try await send(path, query: query + [.init(name: "page", value: "\(page)"), .init(name: "perPage", value: "\(perPage)")]).data
            if let bare = try? JSONDecoder().decode([Lossy<T>].self, from: data) {
                result.items += bare.compactMap(\.value); result.rawCount += bare.count
                return result
            }
            let decoded = try Self.decode(PageDTO<T>.self, from: data)
            result.items += decoded.items; result.rawCount += decoded.rawCount
            result.total = decoded.total ?? result.total
            let lastPage = decoded.totalPages.map { page >= $0 } ?? (decoded.rawCount < perPage)
            if decoded.rawCount == 0 || lastPage { break }
            page += 1
        }
        return result
    }

    func listSummaries() async throws -> Listing<RecipeSummaryDTO> {
        try await listAll("/api/recipes", query: [.init(name: "orderBy", value: "created_at"), .init(name: "orderDirection", value: "asc")])
    }

    func recipeDetail(slug: String) async throws -> RecipeDetailDTO {
        try await get("/api/recipes/\(Self.segment(slug))")
    }

    func cookbooks() async throws -> [CookbookDTO] {
        do { return try await listAll("/api/households/cookbooks", perPage: 100).items } catch MealieError.notFound {
            return try await listAll("/api/groups/cookbooks", perPage: 100).items
        }
    }

    func organizers(_ kind: String) async throws -> [Organizer] {
        try await listAll("/api/organizers/\(kind)", perPage: 500, as: OrganizerDTO.self).items.map(RecipeMapper.organizer)
    }

    func favorites(userID: UUID) async throws -> FavoritesDTO {
        // Ratings lists rated recipes that are not favorites too; older servers only have favorites.
        do { return try await get("/api/users/self/ratings") } catch MealieError.notFound {}
        do { return try await get("/api/users/self/favorites") } catch MealieError.notFound {
            return try await get("/api/users/\(userID.uuidString.lowercased())/favorites")
        }
    }

    func setFavorite(userID: UUID, slug: String, to value: Bool) async throws {
        try await send("/api/users/\(userID.uuidString.lowercased())/favorites/\(Self.segment(slug))", method: value ? "POST" : "DELETE")
    }

    /// 0 removes the rating; null would mean "unchanged".
    func setRating(userID: UUID, slug: String, to rating: Double) async throws {
        try await sendJSON("/api/users/\(userID.uuidString.lowercased())/ratings/\(Self.segment(slug))", method: "POST", ["rating": rating])
    }

    // MARK: Made

    func householdRecipe(slug: String) async throws -> HouseholdRecipeDTO {
        try await get("/api/households/self/recipes/\(Self.segment(slug))")
    }

    func setLastMade(slug: String, to date: Date?) async throws {
        let value: Any = date.map { $0.ISO8601Format() } ?? NSNull()
        try await sendJSON("/api/recipes/\(Self.segment(slug))/last-made", method: "PATCH", ["timestamp": value])
    }

    /// This user's timeline entry for that moment, if there is one.
    func madeEvent(recipeID: UUID, madeAt: Date, userID: UUID) async throws -> TimelineEventDTO? {
        let filter = "recipeId=\"\(recipeID.uuidString.lowercased())\" AND timestamp=\"\(madeAt.ISO8601Format())\""
        let page: PageDTO<TimelineEventDTO> = try await get("/api/recipes/timeline/events",
            query: [.init(name: "perPage", value: "5"), .init(name: "queryFilter", value: filter)])
        return page.items.first { $0.userID == userID }
    }

    func createMadeEvent(recipeID: UUID, subject: String, message: String, madeAt: Date) async throws -> UUID {
        try await post("/api/recipes/timeline/events", json: [
            "recipeId": recipeID.uuidString.lowercased(), "subject": subject, "eventType": "comment",
            "eventMessage": message, "timestamp": madeAt.ISO8601Format(),
        ], as: IDDTO.self).id
    }

    func updateEvent(_ id: UUID, subject: String, message: String) async throws {
        try await sendJSON("/api/recipes/timeline/events/\(id.uuidString.lowercased())", method: "PUT", ["subject": subject, "eventMessage": message])
    }

    func deleteEvent(_ id: UUID) async throws {
        try await send("/api/recipes/timeline/events/\(id.uuidString.lowercased())", method: "DELETE")
    }

    private func sendJSON(_ path: String, method: String, _ json: [String: Any]) async throws {
        try await send(path, method: method, body: try JSONSerialization.data(withJSONObject: json), contentType: "application/json")
    }

    /// Exchanges the current session token for a fresh one (POST; servers before 1.0 used GET).
    func refreshToken() async throws -> String {
        struct Token: Decodable { var token: String; init(from d: Decoder) throws { guard let t = try d.fields().string("access_token") else { throw MealieError.badResponse }; token = t } }
        do { return try await post("/api/auth/refresh", json: [:], as: Token.self).token } catch MealieError.notFound {
            return try await get("/api/auth/refresh", as: Token.self).token
        } catch MealieError.server(405) {
            return try await get("/api/auth/refresh", as: Token.self).token
        }
    }
}
