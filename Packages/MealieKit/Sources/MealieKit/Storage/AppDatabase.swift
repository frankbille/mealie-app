import Foundation
import GRDB

/// Everything in one SQLite file (WAL). Methods are synchronous; call them off the main actor unless noted.
final class AppDatabase: Sendable {
    struct Library: Equatable, Sendable {
        var recipes: [RecipeSummary] = []
        var categories: [Organizer] = [], tags: [Organizer] = [], tools: [Organizer] = []
        var cookbooks: [Cookbook] = []
    }
    struct DetailJob: Sendable { var id: UUID, slug: String, stamp: Date? }

    let pool: DatabasePool
    let directory: URL

    /// Opens (creating if needed) the database; a corrupt file is deleted and recreated, the next sync refills it.
    static func open(directory: URL) throws -> AppDatabase {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appending(path: "library.sqlite")
        do { return try AppDatabase(file: file, directory: directory) } catch {
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: file.path + suffix) }
            return try AppDatabase(file: file, directory: directory)
        }
    }

    private init(file: URL, directory: URL) throws {
        var configuration = Configuration()
        configuration.prepareDatabase { db in try db.execute(sql: "PRAGMA synchronous = NORMAL") }
        pool = try DatabasePool(path: file.path, configuration: configuration)
        self.directory = directory
        try Self.migrator.migrate(pool)
        // Touch the main tables so a damaged file fails here (and is recreated) rather than mid-sync.
        // A full integrity_check would cost tens of milliseconds at every launch.
        try pool.read { db in _ = try Int.fetchOne(db, sql: "SELECT (SELECT count(*) FROM recipe) + (SELECT count(*) FROM organizer)") }
    }

    private static var migrator: DatabaseMigrator {
        var m = DatabaseMigrator()
        m.registerMigration("v1") { db in
            try db.execute(sql: """
            CREATE TABLE recipe (
                rid INTEGER PRIMARY KEY AUTOINCREMENT, id BLOB NOT NULL UNIQUE, slug TEXT NOT NULL, name TEXT NOT NULL,
                summary TEXT NOT NULL, imageVersion TEXT, totalText TEXT, totalSeconds INTEGER, servings REAL,
                rating REAL, userRating REAL, categoryIDs TEXT NOT NULL, tagIDs TEXT NOT NULL, toolIDs TEXT NOT NULL,
                dateAdded REAL, updatedAt REAL, lastMade REAL, isFavorite INTEGER NOT NULL DEFAULT 0);
            CREATE TABLE recipeDetail (rid INTEGER PRIMARY KEY REFERENCES recipe(rid) ON DELETE CASCADE, stamp REAL, json BLOB NOT NULL);
            CREATE TABLE organizer (id BLOB PRIMARY KEY, kind TEXT NOT NULL, name TEXT NOT NULL, slug TEXT NOT NULL);
            CREATE TABLE cookbook (id BLOB PRIMARY KEY, name TEXT NOT NULL, slug TEXT NOT NULL, summary TEXT NOT NULL, position INTEGER NOT NULL);
            CREATE TABLE cookbookRecipe (cookbookID BLOB NOT NULL, recipeID BLOB NOT NULL, ord INTEGER NOT NULL, PRIMARY KEY (cookbookID, recipeID));
            CREATE TABLE outbox (recipeID BLOB PRIMARY KEY, favorite INTEGER NOT NULL);
            CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
            CREATE VIRTUAL TABLE recipeSearch USING fts5(name, taxonomy, ingredients, body,
                tokenize = 'unicode61 remove_diacritics 2', prefix = '1 2 3');
            """)
        }
        // Details stored before the yield and ingredient mapping fixes keep their old text until the server changes the
        // recipe. A cleared stamp makes the next sync fetch them again; they stay readable meanwhile.
        m.registerMigration("v2-refetch-details") { db in try db.execute(sql: "UPDATE recipeDetail SET stamp = NULL") }
        m.registerMigration("v3-made") { db in
            try db.execute(sql: """
            CREATE TABLE made (
                id BLOB PRIMARY KEY, recipeID BLOB NOT NULL, madeAt REAL NOT NULL, subject TEXT NOT NULL, note TEXT NOT NULL DEFAULT '',
                attempted INTEGER NOT NULL DEFAULT 0, eventID BLOB, sentNote TEXT, lastMadeSent INTEGER NOT NULL DEFAULT 0,
                previousLastMade REAL, deleted INTEGER NOT NULL DEFAULT 0);
            CREATE TABLE ratingOutbox (recipeID BLOB PRIMARY KEY, rating REAL NOT NULL);
            """)
        }
        return m
    }

    // MARK: Reading

    /// Fast path used at launch; must stay cheap for thousands of recipes.
    func loadLibrary() throws -> Library {
        try pool.read { db in
            var library = Library()
            let pending = try Pending(db)
            let cursor = try Row.fetchCursor(db, sql: """
                SELECT id, slug, name, summary, imageVersion, totalText, totalSeconds, servings, rating,
                       categoryIDs, tagIDs, toolIDs, dateAdded, updatedAt, lastMade, isFavorite, userRating FROM recipe ORDER BY rid
                """)
            library.recipes.reserveCapacity(2048)
            while let row = try cursor.next() {
                guard let id = UUID.fromDatabaseValue(row[0]) else { continue }
                let seconds: Int? = row[6]
                let totalText: String? = row[5]
                let average: Double? = row[8]
                var recipe = RecipeSummary(
                    id: id, slug: row[1], name: row[2], summary: row[3], imageVersion: row[4],
                    totalTime: totalText.map { RecipeDuration(text: $0, seconds: seconds) }, servings: row[7], userRating: row[16],
                    categoryIDs: Self.uuids(row[9]), tagIDs: Self.uuids(row[10]), toolIDs: Self.uuids(row[11]),
                    dateAdded: Self.date(row[12]), updatedAt: Self.date(row[13]), lastMade: Self.date(row[14]), isFavorite: row[15])
                pending.apply(to: &recipe, average: average)
                library.recipes.append(recipe)
            }
            for row in try Row.fetchAll(db, sql: "SELECT id, kind, name, slug FROM organizer ORDER BY name COLLATE NOCASE") {
                guard let id = UUID.fromDatabaseValue(row[0]) else { continue }
                let o = Organizer(id: id, name: row[2], slug: row[3])
                switch row[1] as String { case "category": library.categories.append(o); case "tag": library.tags.append(o); default: library.tools.append(o) }
            }
            var members: [UUID: [UUID]] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT cookbookID, recipeID FROM cookbookRecipe ORDER BY ord") {
                if let c = UUID.fromDatabaseValue(row[0]), let r = UUID.fromDatabaseValue(row[1]) { members[c, default: []].append(r) }
            }
            for row in try Row.fetchAll(db, sql: "SELECT id, name, slug, summary FROM cookbook ORDER BY position, name") {
                guard let id = UUID.fromDatabaseValue(row[0]) else { continue }
                library.cookbooks.append(Cookbook(id: id, name: row[1], slug: row[2], summary: row[3], recipeIDs: members[id] ?? []))
            }
            return library
        }
    }

    func detail(for id: UUID) -> RecipeDetail? {
        let data = try? pool.read { db in
            try Data.fetchOne(db, sql: "SELECT json FROM recipeDetail d JOIN recipe r ON r.rid = d.rid WHERE r.id = ?", arguments: [id])
        }
        return data.flatMap { try? JSONDecoder().decode(RecipeDetail.self, from: $0) }
    }

    /// Addresses of the pictures in the stored recipes' steps and notes, for the recipes that have any.
    func stepImageSources() -> [UUID: [String]] {
        let rows = try? pool.read { db in
            try Row.fetchAll(db, sql: """
                SELECT r.id, d.json FROM recipeDetail d JOIN recipe r ON r.rid = d.rid
                WHERE CAST(d.json AS TEXT) LIKE '%<img%' OR CAST(d.json AS TEXT) LIKE '%![%'
                """).compactMap { row in UUID.fromDatabaseValue(row[0]).map { ($0, row[1] as Data) } }
        }
        var result: [UUID: [String]] = [:]
        for (id, data) in rows ?? [] {
            guard let detail = try? JSONDecoder().decode(RecipeDetail.self, from: data) else { continue }
            if !detail.imageSources.isEmpty { result[id] = detail.imageSources }
        }
        return result
    }

    /// Recipes whose detail is missing or older than the listing says.
    func pendingDetails() throws -> [DetailJob] {
        try pool.read { db in
            try Row.fetchAll(db, sql: """
                SELECT r.id, r.slug, r.updatedAt FROM recipe r LEFT JOIN recipeDetail d ON d.rid = r.rid
                WHERE d.rid IS NULL OR d.stamp IS NOT r.updatedAt ORDER BY r.dateAdded DESC
                """).compactMap { row in UUID.fromDatabaseValue(row[0]).map { DetailJob(id: $0, slug: row[1], stamp: Self.date(row[2])) } }
        }
    }

    func localIDs() throws -> Set<UUID> {
        try pool.read { db in Set(try Row.fetchAll(db, sql: "SELECT id FROM recipe").compactMap { UUID.fromDatabaseValue($0[0]) }) }
    }

    func slug(for id: UUID) -> String? { try? pool.read { try String.fetchOne($0, sql: "SELECT slug FROM recipe WHERE id = ?", arguments: [id]) } }

    func updatedAt(for id: UUID) -> Date? {
        Self.date(try? pool.read { try Double.fetchOne($0, sql: "SELECT updatedAt FROM recipe WHERE id = ?", arguments: [id]) })
    }

    func meta(_ key: String) -> String? { try? pool.read { try String.fetchOne($0, sql: "SELECT value FROM meta WHERE key = ?", arguments: [key]) } }
    func setMeta(_ key: String, _ value: String) throws {
        try pool.write { try $0.execute(sql: "INSERT OR REPLACE INTO meta(key, value) VALUES (?, ?)", arguments: [key, value]) }
    }

    // MARK: Writing

    /// Upserts a full listing in one transaction. New or changed recipes get their search row refreshed.
    func upsertSummaries(_ dtos: [RecipeSummaryDTO]) throws {
        try pool.write { db in
            var existing: [UUID: (rid: Int64, updated: Double?, name: String)] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT id, rid, updatedAt, name FROM recipe") {
                if let id = UUID.fromDatabaseValue(row[0]) { existing[id] = (row[1], row[2], row[3]) }
            }
            let upsert = try db.cachedStatement(sql: """
                INSERT INTO recipe(id, slug, name, summary, imageVersion, totalText, totalSeconds, servings, rating, categoryIDs, tagIDs, toolIDs, dateAdded, updatedAt, lastMade)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET slug = excluded.slug, name = excluded.name, summary = excluded.summary,
                  imageVersion = excluded.imageVersion, totalText = excluded.totalText, totalSeconds = excluded.totalSeconds,
                  servings = excluded.servings, rating = excluded.rating, categoryIDs = excluded.categoryIDs, tagIDs = excluded.tagIDs,
                  toolIDs = excluded.toolIDs, dateAdded = excluded.dateAdded, updatedAt = excluded.updatedAt,
                  lastMade = COALESCE(excluded.lastMade, recipe.lastMade)
                """)
            for dto in dtos {
                let s = RecipeMapper.summary(dto)
                try upsert.execute(arguments: [s.id, s.slug, s.name, s.summary, s.imageVersion, s.totalTime?.text, s.totalTime?.seconds,
                                               s.servings, s.rating, Self.join(s.categoryIDs), Self.join(s.tagIDs), Self.join(s.toolIDs),
                                               s.dateAdded?.timeIntervalSince1970, s.updatedAt?.timeIntervalSince1970, s.lastMade?.timeIntervalSince1970])
                let old = existing[dto.id]
                let updated = s.updatedAt?.timeIntervalSince1970
                guard old == nil || old?.updated != updated || old?.name != s.name else { continue }
                let rid = old?.rid ?? db.lastInsertedRowID
                let taxonomy = (dto.categories + dto.tags + dto.tools).map(\.name).joined(separator: " ")
                try db.execute(sql: "INSERT OR REPLACE INTO recipeSearch(rowid, name, taxonomy, ingredients, body) VALUES (?, ?, ?, '', ?)",
                               arguments: [rid, s.name, taxonomy, s.summary])
                for (organizers, kind) in [(dto.categories, "category"), (dto.tags, "tag"), (dto.tools, "tool")] {
                    for o in organizers {
                        try db.execute(sql: "INSERT OR IGNORE INTO organizer(id, kind, name, slug) VALUES (?, ?, ?, ?)", arguments: [o.id, kind, o.name, o.slug])
                    }
                }
            }
        }
    }

    func delete(ids: [UUID]) throws {
        try pool.write { db in
            for id in ids {
                try db.execute(sql: "DELETE FROM recipeSearch WHERE rowid IN (SELECT rid FROM recipe WHERE id = ?)", arguments: [id])
                try db.execute(sql: "DELETE FROM recipe WHERE id = ?", arguments: [id])
            }
        }
    }

    func replaceOrganizers(categories: [Organizer], tags: [Organizer], tools: [Organizer]) throws {
        try pool.write { db in
            try db.execute(sql: "DELETE FROM organizer")
            for (list, kind) in [(categories, "category"), (tags, "tag"), (tools, "tool")] {
                for o in list { try db.execute(sql: "INSERT OR REPLACE INTO organizer(id, kind, name, slug) VALUES (?, ?, ?, ?)", arguments: [o.id, kind, o.name, o.slug]) }
            }
        }
    }

    func replaceCookbooks(_ cookbooks: [Cookbook]) throws {
        try pool.write { db in
            try db.execute(sql: "DELETE FROM cookbook; DELETE FROM cookbookRecipe")
            for (index, c) in cookbooks.enumerated() {
                try db.execute(sql: "INSERT OR REPLACE INTO cookbook(id, name, slug, summary, position) VALUES (?, ?, ?, ?, ?)", arguments: [c.id, c.name, c.slug, c.summary, index])
                for (ord, r) in c.recipeIDs.enumerated() {
                    try db.execute(sql: "INSERT OR IGNORE INTO cookbookRecipe(cookbookID, recipeID, ord) VALUES (?, ?, ?)", arguments: [c.id, r, ord])
                }
            }
        }
    }

    /// Server truth for favorites and the user's ratings, except where a local change is still queued.
    func applyFavorites(_ favorites: Set<UUID>, ratings: [UUID: Double]) throws {
        try pool.write { db in
            let queued = Set(try Row.fetchAll(db, sql: "SELECT recipeID FROM outbox").compactMap { UUID.fromDatabaseValue($0[0]) })
            for row in try Row.fetchAll(db, sql: "SELECT id, isFavorite, userRating FROM recipe") {
                guard let id = UUID.fromDatabaseValue(row[0]) else { continue }
                let fav = favorites.contains(id), isFav: Bool = row[1], rating: Double? = row[2]
                if fav != isFav, !queued.contains(id) { try db.execute(sql: "UPDATE recipe SET isFavorite = ? WHERE id = ?", arguments: [fav, id]) }
                if rating != ratings[id] { try db.execute(sql: "UPDATE recipe SET userRating = ? WHERE id = ?", arguments: [ratings[id], id]) }
            }
        }
    }

    func saveDetails(_ items: [(detail: RecipeDetail, stamp: Date?)]) throws {
        try pool.write { db in
            for (detail, stamp) in items {
                guard let rid = try Int64.fetchOne(db, sql: "SELECT rid FROM recipe WHERE id = ?", arguments: [detail.id]),
                      let json = try? JSONEncoder().encode(detail) else { continue }
                try db.execute(sql: "INSERT OR REPLACE INTO recipeDetail(rid, stamp, json) VALUES (?, ?, ?)", arguments: [rid, stamp?.timeIntervalSince1970, json])
                let text = RecipeMapper.searchText(detail)
                try db.execute(sql: "INSERT OR REPLACE INTO recipeSearch(rowid, name, taxonomy, ingredients, body) VALUES (?, ?, ?, ?, ?)",
                               arguments: [rid, detail.name, text.taxonomy, text.ingredients, text.body])
            }
        }
    }

    // MARK: Outbox

    func queueFavorite(_ id: UUID, _ value: Bool) throws {
        try pool.write { db in
            try db.execute(sql: "UPDATE recipe SET isFavorite = ? WHERE id = ?", arguments: [value, id])
            try db.execute(sql: "INSERT OR REPLACE INTO outbox(recipeID, favorite) VALUES (?, ?)", arguments: [id, value])
        }
    }

    func outbox() throws -> [(id: UUID, favorite: Bool)] {
        try pool.read { db in
            try Row.fetchAll(db, sql: "SELECT recipeID, favorite FROM outbox").compactMap { row in UUID.fromDatabaseValue(row[0]).map { ($0, row[1]) } }
        }
    }

    /// Removes the entry only if it still holds the value that was sent (the user may have toggled again meanwhile).
    func clearOutbox(_ id: UUID, sent: Bool) throws {
        try pool.write { try $0.execute(sql: "DELETE FROM outbox WHERE recipeID = ? AND favorite = ?", arguments: [id, sent]) }
    }

    // MARK: Helpers

    static func join(_ ids: [UUID]) -> String { ids.map { $0.uuidString }.joined(separator: ",") }
    static func uuids(_ text: String) -> [UUID] { text.isEmpty ? [] : text.split(separator: ",").compactMap { UUID(uuidString: String($0)) } }
    static func date(_ value: Double?) -> Date? { value.map { Date(timeIntervalSince1970: $0) } }

    func close() { try? pool.close() }
}

// MARK: - Made and ratings

extension AppDatabase {
    /// One cooking waiting to be sent, or sent and still of interest. See `SyncEngine.send(made:)`.
    struct MadeRow: Sendable {
        var id: UUID, recipeID: UUID, madeAt: Date, subject: String, note: String
        var attempted: Bool, eventID: UUID?, sentNote: String?, lastMadeSent: Bool, previousLastMade: Date?, deleted: Bool

        init?(_ row: Row) {
            guard let id = UUID.fromDatabaseValue(row["id"]), let recipeID = UUID.fromDatabaseValue(row["recipeID"]) else { return nil }
            self.id = id; self.recipeID = recipeID
            madeAt = Date(timeIntervalSince1970: row["madeAt"]); subject = row["subject"]; note = row["note"]
            attempted = row["attempted"]; eventID = UUID.fromDatabaseValue(row["eventID"]); sentNote = row["sentNote"]
            lastMadeSent = row["lastMadeSent"]; previousLastMade = AppDatabase.date(row["previousLastMade"]); deleted = row["deleted"]
        }
    }

    /// What the server hasn't been told yet, laid over what it last said.
    private struct Pending {
        var ratings: [UUID: Double] = [:]
        var made: [UUID: Date] = [:]
        /// Undone cookings, newest first.
        var undone: [UUID: [(madeAt: Date, previous: Date?)]] = [:]

        init(_ db: Database, only id: UUID? = nil) throws {
            let filter = id == nil ? "" : " AND recipeID = ?"
            let arguments: StatementArguments = id.map { [$0] } ?? []
            for row in try Row.fetchAll(db, sql: "SELECT recipeID, rating FROM ratingOutbox WHERE 1\(filter)", arguments: arguments) {
                if let recipe = UUID.fromDatabaseValue(row[0]) { ratings[recipe] = row[1] }
            }
            for row in try Row.fetchAll(db, sql: """
                SELECT recipeID, madeAt, deleted, lastMadeSent, previousLastMade FROM made
                WHERE (deleted = 1 OR lastMadeSent = 0)\(filter) ORDER BY madeAt DESC
                """, arguments: arguments) {
                guard let recipe = UUID.fromDatabaseValue(row[0]) else { continue }
                let madeAt = Date(timeIntervalSince1970: row[1])
                if row[2] { undone[recipe, default: []].append((madeAt, AppDatabase.date(row[4]))) }
                else if made[recipe] == nil { made[recipe] = madeAt }
            }
        }

        func apply(to recipe: inout RecipeSummary, average: Double?) {
            if let queued = ratings[recipe.id] { recipe.userRating = queued > 0 ? queued : nil }
            recipe.rating = recipe.userRating ?? average
            for entry in undone[recipe.id] ?? [] where recipe.lastMade == entry.madeAt { recipe.lastMade = entry.previous }
            if let date = made[recipe.id] { recipe.lastMade = max(date, recipe.lastMade ?? .distantPast) }
        }
    }

    /// The overlaid values of one recipe, as `loadLibrary` would give them.
    func shownValues(of id: UUID) -> (lastMade: Date?, userRating: Double?, rating: Double?)? {
        try? pool.read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT lastMade, userRating, rating FROM recipe WHERE id = ?", arguments: [id]) else { return nil }
            var recipe = RecipeSummary(id: id, slug: "", name: "", userRating: row[1], lastMade: Self.date(row[0]))
            try Pending(db, only: id).apply(to: &recipe, average: row[2])
            return (recipe.lastMade, recipe.userRating, recipe.rating)
        }
    }

    /// The last made date as the server said it, without what is still waiting to be sent.
    func serverLastMade(of id: UUID) -> Date? {
        Self.date(try? pool.read { try Double.fetchOne($0, sql: "SELECT lastMade FROM recipe WHERE id = ?", arguments: [id]) })
    }

    /// Stores what the server says, unless the value changed while it was being asked. True when it did change something.
    func setServerLastMade(_ id: UUID, _ date: Date?, expecting old: Date?) -> Bool {
        (try? pool.write { db in
            try db.execute(sql: "UPDATE recipe SET lastMade = ?1 WHERE id = ?2 AND lastMade IS ?3 AND lastMade IS NOT ?1",
                           arguments: [date?.timeIntervalSince1970, id, old?.timeIntervalSince1970])
            return db.changesCount > 0
        }) ?? false
    }

    func insertMade(_ entry: MadeEntry, subject: String) throws {
        try pool.write {
            try $0.execute(sql: "INSERT INTO made(id, recipeID, madeAt, subject, note) VALUES (?, ?, ?, ?, ?)",
                           arguments: [entry.id, entry.recipeID, entry.madeAt.timeIntervalSince1970, subject, entry.note])
        }
    }

    /// The cookings that can still be changed, oldest first.
    func madeEntries(after date: Date) -> [MadeEntry] {
        let rows = try? pool.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM made WHERE deleted = 0 AND madeAt > ? ORDER BY madeAt",
                             arguments: [date.timeIntervalSince1970]).compactMap(MadeRow.init)
        }
        return (rows ?? []).map { MadeEntry(id: $0.id, recipeID: $0.recipeID, madeAt: $0.madeAt, note: $0.note) }
    }

    /// Never tried to send: nothing to take back. Otherwise the server has to be told.
    func undoMade(_ id: UUID) throws {
        try pool.write { db in
            try db.execute(sql: "DELETE FROM made WHERE id = ? AND attempted = 0", arguments: [id])
            try db.execute(sql: "UPDATE made SET deleted = 1 WHERE id = ?", arguments: [id])
        }
    }

    func setMadeNote(_ id: UUID, _ note: String) throws {
        try pool.write { try $0.execute(sql: "UPDATE made SET note = ? WHERE id = ?", arguments: [note, id]) }
    }

    func madeRows() throws -> [MadeRow] {
        try pool.read { try Row.fetchAll($0, sql: "SELECT * FROM made ORDER BY madeAt").compactMap(MadeRow.init) }
    }

    func madeRow(_ id: UUID) throws -> MadeRow? {
        try pool.read { try Row.fetchOne($0, sql: "SELECT * FROM made WHERE id = ?", arguments: [id]).flatMap(MadeRow.init) }
    }

    /// False when the entry is gone or undone, so it must not be posted.
    func markMadeAttempted(_ id: UUID) throws -> Bool {
        try pool.write { db in
            try db.execute(sql: "UPDATE made SET attempted = 1 WHERE id = ? AND deleted = 0", arguments: [id])
            return db.changesCount > 0
        }
    }

    func setMadeEvent(_ id: UUID, eventID: UUID, sentNote: String) throws {
        try pool.write { try $0.execute(sql: "UPDATE made SET eventID = ?, sentNote = ? WHERE id = ?", arguments: [eventID, sentNote, id]) }
    }

    func setPreviousLastMade(_ id: UUID, _ date: Date?) throws {
        try pool.write { try $0.execute(sql: "UPDATE made SET previousLastMade = ? WHERE id = ?", arguments: [date?.timeIntervalSince1970, id]) }
    }

    func markLastMadeSent(_ row: MadeRow, server: Date) throws {
        try pool.write { db in
            try db.execute(sql: "UPDATE recipe SET lastMade = ? WHERE id = ?", arguments: [server.timeIntervalSince1970, row.recipeID])
            try db.execute(sql: "UPDATE made SET lastMadeSent = 1 WHERE id = ?", arguments: [row.id])
        }
    }

    /// `server` is the server's last made date after the removal; `.none` leaves the stored one alone.
    func removeMade(_ row: MadeRow, server: Date?? = .none) throws {
        try pool.write { db in
            if case .some(let date) = server {
                try db.execute(sql: "UPDATE recipe SET lastMade = ? WHERE id = ?", arguments: [date?.timeIntervalSince1970, row.recipeID])
            }
            try db.execute(sql: "DELETE FROM made WHERE id = ?", arguments: [row.id])
        }
    }

    func pruneMade(before date: Date) throws {
        try pool.write {
            try $0.execute(sql: "DELETE FROM made WHERE deleted = 0 AND lastMadeSent = 1 AND eventID IS NOT NULL AND note = sentNote AND madeAt < ?",
                           arguments: [date.timeIntervalSince1970])
        }
    }

    /// 0 removes the rating.
    func queueRating(_ id: UUID, _ rating: Double) throws {
        try pool.write { try $0.execute(sql: "INSERT OR REPLACE INTO ratingOutbox(recipeID, rating) VALUES (?, ?)", arguments: [id, rating]) }
    }

    func ratingOutbox() throws -> [(id: UUID, rating: Double)] {
        try pool.read { db in
            try Row.fetchAll(db, sql: "SELECT recipeID, rating FROM ratingOutbox").compactMap { row in UUID.fromDatabaseValue(row[0]).map { ($0, row[1]) } }
        }
    }

    /// Like `clearOutbox`: a rating changed while this one was sent stays queued. `store` when the server took it.
    func clearRating(_ id: UUID, sent: Double, store: Bool) throws {
        try pool.write { db in
            try db.execute(sql: "DELETE FROM ratingOutbox WHERE recipeID = ? AND rating = ?", arguments: [id, sent])
            guard store, db.changesCount > 0 else { return }
            try db.execute(sql: "UPDATE recipe SET userRating = ? WHERE id = ?", arguments: [sent > 0 ? sent : nil, id])
        }
    }
}
