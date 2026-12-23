import Foundation
import GRDB

extension AppDatabase {
    /// Every term becomes a quoted prefix match, so user input can never be parsed as FTS syntax.
    static func ftsQuery(_ text: String) -> String? {
        let terms = text.split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map { String($0) }
        guard !terms.isEmpty else { return nil }
        return terms.map { "\"\($0)\"*" }.joined(separator: " ")
    }

    /// Best match first. Name outweighs tags/categories, which outweigh ingredients, which outweigh the rest.
    func search(_ text: String) async -> [UUID] {
        guard let query = Self.ftsQuery(text) else { return [] }
        let ids = try? await pool.read { db in
            try Row.fetchAll(db, sql: """
                SELECT r.id FROM recipeSearch s JOIN recipe r ON r.rid = s.rowid
                WHERE recipeSearch MATCH ? ORDER BY bm25(recipeSearch, 12.0, 5.0, 3.0, 1.0) LIMIT 1000
                """, arguments: [query]).compactMap { UUID.fromDatabaseValue($0[0]) }
        }
        return ids ?? []
    }
}
