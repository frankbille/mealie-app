import Foundation
import Testing
@testable import MealieKit

private let en = Locale(identifier: "en_US")
private let da = Locale(identifier: "da_DK")
private typealias I = RecipeDetail.Ingredient
private let cup = I.Unit(name: "cup", pluralName: "cups")
private let gram = I.Unit(name: "gram", pluralName: "grams", abbreviation: "g", useAbbreviation: true, fraction: false)

@Suite struct IngredientFormatterTests {
    @Test func fractionsAndPlurals() {
        let one = I(quantity: 1.5, unit: cup, food: .init(name: "flour"), display: "")
        #expect(IngredientFormatter.parts(for: one, scale: 1, locale: en) == .init(quantity: "1 ½ cups", name: "flour"))
        let half = I(quantity: 0.5, unit: cup, food: .init(name: "sugar"), display: "")
        #expect(IngredientFormatter.parts(for: half, scale: 1, locale: en).quantity == "½ cup")
        #expect(IngredientFormatter.parts(for: half, scale: 3, locale: en).quantity == "1 ½ cups")
    }
    @Test func abbreviationAndDecimals() {
        let g = I(quantity: 400, unit: gram, food: .init(name: "rigatoni"), note: "dry", display: "")
        #expect(IngredientFormatter.parts(for: g, scale: 1, locale: en) == .init(quantity: "400 g", name: "rigatoni", note: "dry"))
        let odd = I(quantity: 333.3333, unit: gram, food: .init(name: "x"), display: "")
        #expect(IngredientFormatter.parts(for: odd, scale: 1, locale: en).quantity == "333 g")
        let small = I(quantity: 2.5, unit: gram, food: .init(name: "x"), display: "")
        #expect(IngredientFormatter.parts(for: small, scale: 1, locale: da).quantity == "2,5 g")
    }
    @Test func foodPluralOnlyWithoutUnit() {
        let garlic = I(quantity: 3, food: .init(name: "garlic clove", pluralName: "garlic cloves"), display: "")
        #expect(IngredientFormatter.parts(for: garlic, scale: 1, locale: en) == .init(quantity: "3", name: "garlic cloves"))
    }
    @Test func rawDisplayStripsHTMLAndScalesLeadingNumber() {
        let raw = I(display: "<b>2 dl</b> mælk")
        #expect(IngredientFormatter.parts(for: raw, scale: 1, locale: en).name == "2 dl mælk")
        #expect(IngredientFormatter.parts(for: raw, scale: 2, locale: en).name == "4 dl mælk")
        #expect(IngredientFormatter.parts(for: I(display: "1/2 cup sugar"), scale: 2, locale: en).name == "1 cup sugar")
        #expect(IngredientFormatter.parts(for: I(display: "1 ½ tsk salt"), scale: 2, locale: en).name == "3 tsk salt")
        #expect(IngredientFormatter.parts(for: I(display: "2-3 tbsp oil"), scale: 2, locale: en).name == "2-3 tbsp oil")
        #expect(IngredientFormatter.parts(for: I(display: "Salt to taste"), scale: 2, locale: en).name == "Salt to taste")
        #expect(IngredientFormatter.parts(for: I(display: "1 knivspids salt"), scale: 1, locale: en).quantity == nil)
    }
}

@Suite struct StepTimerParserTests {
    private func secs(_ text: String) -> [Int] { StepTimerParser.timers(in: text).map(\.seconds) }

    @Test func basics() {
        #expect(secs("Simmer for 20 minutes.") == [1200])
        #expect(secs("Bag i 45 min.") == [2700])
        #expect(secs("Steg 30 sek") == [30])
        #expect(secs("Rest 1½ hours") == [5400])
        #expect(secs("en halv time") == [1800])
        #expect(secs("half an hour") == [1800])
    }
    @Test func compoundIsOneMatch() {
        #expect(secs("Bake 1 hour and 15 minutes") == [4500])
        #expect(secs("Hæv 1 time og 15 minutter") == [4500])
        #expect(secs("Cook 5 minutes, then 10 minutes") == [300, 600])
    }
    @Test func rangeUsesLowerBound() {
        let m = StepTimerParser.timers(in: "Boil 10-12 min, drain")
        #expect(m.map(\.seconds) == [600])
        #expect(m.first?.label == "10-12 min")
    }
    @Test func danishTimerIsHours() {
        #expect(secs("lad hæve i 12 timer") == [43200])
    }
    @Test func falsePositives() {
        #expect(secs("Bake at 230 °C").isEmpty)
        #expect(secs("Stir 2 times").isEmpty)
        #expect(secs("Set 12 timers").isEmpty)
        #expect(secs("Set a timer and wait").isEmpty)
        #expect(secs("Add 2 tbsp oil").isEmpty)
        #expect(secs("Use 1/2 cup").isEmpty)
    }
    @Test func rangesInText() {
        let text = "Bake 20 minutes."
        let m = StepTimerParser.timers(in: text)
        #expect(m.first.map { String(text[$0.range]) } == "20 minutes")
    }
}
