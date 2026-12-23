import Foundation
import Testing
@testable import MealieKit

@Suite struct SearchTests {
    private func database(_ recipes: [(name: String, tags: [String], ingredients: [String], body: String)]) throws -> (AppDatabase, [UUID]) {
        let dir = FileManager.default.temporaryDirectory.appending(path: "mealie-search-\(UUID().uuidString)")
        let db = try AppDatabase.open(directory: dir)
        var ids: [UUID] = []
        var dtos: [RecipeSummaryDTO] = []
        for r in recipes {
            let id = UUID(); ids.append(id)
            let tags = r.tags.map { #"{"id":"\#(UUID().uuidString)","name":"\#($0)","slug":"\#($0)"}"# }.joined(separator: ",")
            let json = #"{"id":"\#(id)","name":"\#(r.name)","slug":"\#(UUID().uuidString)","tags":[\#(tags)],"updatedAt":"2026-01-01T00:00:00Z"}"#
            dtos.append(try JSONDecoder().decode(RecipeSummaryDTO.self, from: Data(json.utf8)))
        }
        try db.upsertSummaries(dtos)
        let details = zip(ids, recipes).map { id, r in
            (RecipeDetail(id: id, slug: "s", name: r.name, summary: r.body, tags: r.tags.map { Organizer(id: UUID(), name: $0, slug: $0) },
                          ingredients: r.ingredients.map { .init(display: $0) }), Date?.none)
        }
        try db.saveDetails(details)
        return (db, ids)
    }

    @Test func queryEscaping() {
        #expect(AppDatabase.ftsQuery("") == nil)
        #expect(AppDatabase.ftsQuery("  ") == nil)
        #expect(AppDatabase.ftsQuery("pasta") == #""pasta"*"#)
        #expect(AppDatabase.ftsQuery(#"a "quote" AND OR NEAR( * ^"#) == #""a"* "quote"* "AND"* "OR"* "NEAR"*"#)
        #expect(AppDatabase.ftsQuery("æbler & bær") == #""æbler"* "bær"*"#)
    }

    @Test func hostileInputNeverThrowsOrMatchesEverything() async throws {
        let (db, _) = try database([("Pasta", [], ["noodles"], "")])
        for input in [#"""#, "*", "AND", "(", "NEAR(a b)", "a OR", "'; DROP TABLE recipe;--", "col:x", "-pasta", "+", "^"] {
            let result = await db.search(input)
            #expect(result.count <= 1)
        }
        #expect(await db.search("pasta").count == 1)
    }

    @Test func prefixAndMultiTermAnd() async throws {
        let (db, ids) = try database([("Chicken curry", [], [], ""), ("Chickpea salad", [], [], ""), ("Beef stew", [], [], "")])
        #expect(Set(await db.search("chic")) == [ids[0], ids[1]])
        #expect(await db.search("chic cur") == [ids[0]])
        #expect(await db.search("stew beef") == [ids[2]])
    }

    @Test func nameOutranksTagsOutranksIngredientsOutranksBody() async throws {
        let (db, ids) = try database([
            ("Dinner", [], [], "a lemon story"), ("Dessert", [], ["lemon zest"], ""), ("Cake", ["lemon"], [], ""), ("Lemon tart", [], [], ""),
        ])
        #expect(await db.search("lemon") == [ids[3], ids[2], ids[1], ids[0]])
    }

    @Test func danishLettersSearchableAsTyped() async throws {
        let (db, ids) = try database([("Rødgrød med fløde", [], [], ""), ("Æblekage", [], ["æbler"], ""), ("Grøn salat", [], [], "")])
        #expect(await db.search("rødgrød") == [ids[0]])
        #expect(await db.search("fløde") == [ids[0]])
        #expect(await db.search("æble").count == 1)
        #expect(await db.search("ÆBLER") == [ids[1]])
        #expect(await db.search("grøn") == [ids[2]])
    }

    @Test func diacriticsAreFolded() async throws {
        let (db, ids) = try database([("Crème brûlée", [], [], ""), ("Håndbrød", [], [], "")])
        #expect(await db.search("creme brulee") == [ids[0]])
        #expect(await db.search("handbrød") == [ids[1]])
    }
}
