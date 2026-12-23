import Foundation
import Testing
@testable import MealieKit

@Suite struct DurationDisplayTests {
    private let english = Locale(identifier: "en_US"), danish = Locale(identifier: "da_DK")

    private func formatted(_ seconds: Int, _ locale: Locale) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated).locale(locale))
    }

    @Test(arguments: ["", "75", "PT1H15M", "1 hr, 15 min", "1 hour and 15 minutes", "1 time 15 minutter", " 1 hour 15 minutes "])
    func plainDurationsAreLocalized(text: String) {
        let duration = RecipeDuration(text: text, seconds: 4500)
        #expect(duration.displayText(locale: english) == formatted(4500, english))
        #expect(duration.displayText(locale: danish) == formatted(4500, danish))
    }

    @Test func localesDiffer() {
        let duration = RecipeDuration(text: "", seconds: 4500)
        #expect(duration.displayText(locale: english) == "1 hr, 15 min")
        #expect(duration.displayText(locale: danish) != duration.displayText(locale: english))
    }

    @Test(arguments: ["30-40 minutes", "30 – 40 min", "10 to 12 min", "10 til 12 min", "1 hour plus overnight", "ca. 20 minutter", "20 min + 1 hour rest"])
    func rangesAndFreeTextStayAsWritten(text: String) {
        #expect(RecipeDuration(text: text, seconds: 1800).displayText(locale: danish) == text)
    }

    @Test func withoutSecondsTheTextIsShown() {
        #expect(RecipeDuration(text: "soon").displayText(locale: danish) == "soon")
        #expect(RecipeDuration(text: "", seconds: 0).displayText(locale: danish) == "")
    }

    @Test func mapperStoresNoFormattedText() {
        #expect(RecipeMapper.duration(text: nil, seconds: 600) == RecipeDuration(text: "", seconds: 600))
        #expect(RecipeMapper.duration(text: " ", seconds: 0) == nil)
    }
}

@Suite struct StringCatalogTests {
    private struct Catalog: Decodable {
        struct Entry: Decodable {
            struct Localization: Decodable {
                struct Unit: Decodable { var state: String, value: String }
                var stringUnit: Unit
            }
            var localizations: [String: Localization]?
        }
        var sourceLanguage: String
        var strings: [String: Entry]
    }

    private func catalog() throws -> Catalog {
        let url = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../Sources/MealieKit/Resources/Localizable.xcstrings").standardized
        return try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url))
    }

    private func specifiers(_ text: String) -> [String] {
        text.matches(of: /%(?:\d+\$)?(?:lld|ld|d|@|lf|f)/).map { String($0.output) }.sorted()
    }

    @Test func everyKeyHasDanishWithTheSameSpecifiers() throws {
        let catalog = try catalog()
        #expect(catalog.sourceLanguage == "en" && !catalog.strings.isEmpty)
        for (key, entry) in catalog.strings {
            let unit = entry.localizations?["da"]?.stringUnit
            #expect(unit?.state == "translated" && unit?.value.isEmpty == false, "\(key)")
            #expect(specifiers(unit?.value ?? "") == specifiers(key), "\(key)")
        }
    }

    @Test func everyNutritionLabelIsInTheCatalog() throws {
        let keys = try catalog().strings.keys
        let facts = RecipeMapper.nutrition(Dictionary(uniqueKeysWithValues: [
            "calories", "fatContent", "saturatedFatContent", "unsaturatedFatContent", "transFatContent", "carbohydrateContent",
            "sugarContent", "fiberContent", "proteinContent", "cholesterolContent", "sodiumContent",
        ].map { ($0, "1") }))
        #expect(facts.count == 11)
        for fact in facts { #expect(keys.contains(fact.label), "\(fact.label)") }
        #expect(RecipeDetail.NutritionFact(label: "Unknown thing", value: "1").localizedLabel == "Unknown thing")
    }
}
