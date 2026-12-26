import Foundation

/// Where the cook left off. Expires, so tomorrow's dinner does not resume at step 4 of yesterday's.
nonisolated struct CookingProgress: Codable, Equatable, Sendable {
    var recipeID: UUID
    /// 0 = gather ingredients, 1...n = steps, n + 1 = done.
    var page: Int
    var checked: Set<UUID>
    var scale: Double
    var savedAt: Date

    static let lifetime: TimeInterval = 12 * 3600
}

struct CookingProgressStore {
    var defaults: UserDefaults = .standard

    private func key(_ id: UUID) -> String { "cooking.progress.\(id.uuidString)" }

    func load(_ id: UUID, now: Date = .now) -> CookingProgress? {
        guard let data = defaults.data(forKey: key(id)),
              let progress = try? JSONDecoder().decode(CookingProgress.self, from: data) else { return nil }
        guard now.timeIntervalSince(progress.savedAt) < CookingProgress.lifetime else { clear(id); return nil }
        return progress
    }

    func save(_ progress: CookingProgress) {
        if let data = try? JSONEncoder().encode(progress) { defaults.set(data, forKey: key(progress.recipeID)) }
    }

    func clear(_ id: UUID) { defaults.removeObject(forKey: key(id)) }

    func clearAll() {
        for name in defaults.dictionaryRepresentation().keys where name.hasPrefix("cooking.progress.") { defaults.removeObject(forKey: name) }
    }
}
