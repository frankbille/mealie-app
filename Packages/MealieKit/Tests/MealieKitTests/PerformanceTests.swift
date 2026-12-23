import Foundation
import Testing
@testable import MealieKit

@Suite(.serialized) struct PerformanceTests {
    private static let words = ["chicken", "curry", "æble", "kage", "rødgrød", "pasta", "tomato", "løg", "brød", "suppe", "salad", "linser", "kartofler", "ovn", "grill"]

    @Test func coldLoadAndSearchWith2000Recipes() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "mealie-perf-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        var db: AppDatabase? = try AppDatabase.open(directory: dir)
        let words = Self.words
        let tag = #"{"id":"\#(UUID().uuidString)","name":"quick","slug":"quick"}"#
        let dtos: [RecipeSummaryDTO] = try (0..<2000).map { i in
            let name = "\(words[i % words.count]) \(words[(i / 7) % words.count]) \(i)"
            let json = #"{"id":"\#(UUID().uuidString)","name":"\#(name)","slug":"r-\#(i)","description":"\#(String(repeating: "A tasty dinner for the whole family. ", count: 8))","image":"v\#(i % 5)","totalTime":"1 hour 15 minutes","recipeServings":4,"rating":4,"recipeCategory":[\#(tag)],"tags":[\#(tag),\#(tag)],"tools":[],"dateAdded":"2026-01-01","updatedAt":"2026-01-02T10:00:00.123456+00:00"}"#
            return try JSONDecoder().decode(RecipeSummaryDTO.self, from: Data(json.utf8))
        }
        let clock = ContinuousClock()
        let insert = try clock.measure { try db?.upsertSummaries(dtos) }
        let details = dtos.map { dto in
            (RecipeDetail(id: dto.id, slug: dto.slug, name: dto.name, summary: dto.description,
                          ingredients: (0..<12).map { .init(quantity: 1, food: .init(name: words[($0 + dto.name.count) % words.count]), display: "1 \(words[$0 % words.count])") },
                          steps: (0..<8).map { .init(text: "Stir the \(words[$0 % words.count]) for 10 minutes and serve.") }), Date?.none)
        }
        let save = try clock.measure { try db?.saveDetails(details) }
        db?.close(); db = nil

        var library = AppDatabase.Library()
        let cold = try clock.measure {
            let reopened = try AppDatabase.open(directory: dir)
            library = try reopened.loadLibrary()
            reopened.close()
        }
        #expect(library.recipes.count == 2000)
        let reopened = try AppDatabase.open(directory: dir)
        let load = try clock.measure { library = try reopened.loadLibrary() }
        var hits = 0
        let search = await clock.measure { hits = await reopened.search("chick").count }
        var multi = 0
        let multiTime = await clock.measure { multi = await reopened.search("rødgr kage 1").count }
        var detailRead: RecipeDetail?
        let detailTime = clock.measure { detailRead = reopened.detail(for: dtos[1000].id) }
        reopened.close()
        func ms(_ d: Duration) -> String { String(format: "%.1f ms", Double(d.components.attoseconds) / 1e15 + Double(d.components.seconds) * 1000) }
        print("PERF 2000 recipes: insert summaries \(ms(insert)), save details \(ms(save)), open+migrate+load cold \(ms(cold)), loadLibrary warm \(ms(load)), search 'chick' (\(hits) hits) \(ms(search)), 3-term search (\(multi) hits) \(ms(multiTime)), detail read \(ms(detailTime))")
        #expect(detailRead?.ingredients.count == 12)
        #expect(hits > 0 && multi >= 0)
        #expect(load < .milliseconds(250))
        #expect(search < .milliseconds(250))
    }
}
