import Foundation
import Testing
@testable import MealieKit

private func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

@Suite struct DecodingTests {
    @Test func realListingPage() throws {
        let page = try JSONDecoder().decode(PageDTO<RecipeSummaryDTO>.self, from: try fixture("recipes-page"))
        #expect(page.items.count == 3)
        #expect(page.total != nil)
        let s = RecipeMapper.summary(page.items[0])
        #expect(!s.name.isEmpty)
        #expect(s.updatedAt != nil && s.dateAdded != nil)
    }

    @Test func realDetailMapsSectionsNutritionAndIngredients() throws {
        let dto = try JSONDecoder().decode(RecipeDetailDTO.self, from: try fixture("recipe-detail"))
        let d = RecipeMapper.detail(dto)
        #expect(!d.ingredients.isEmpty)
        #expect(d.ingredients.contains { $0.food != nil && $0.unit != nil && $0.quantity != nil })
        #expect(d.steps.contains { $0.sectionTitle != nil })
        #expect(d.ingredients.allSatisfy { ($0.quantity ?? 1) > 0 })
        #expect(d.nutrition.allSatisfy { !$0.value.isEmpty })
        #expect(d.totalTime?.seconds != nil || d.totalTime == nil)
    }

    @Test func danishDetail() throws {
        let d = RecipeMapper.detail(try JSONDecoder().decode(RecipeDetailDTO.self, from: try fixture("recipe-detail-danish")))
        #expect(d.name.contains("kyllingelår") || !d.name.isEmpty)
        #expect(!d.steps.isEmpty)
    }

    @Test func favoritesAndAbout() throws {
        let fav = try JSONDecoder().decode(FavoritesDTO.self, from: try fixture("favorites"))
        #expect(!fav.favorites.isEmpty)
        #expect(fav.ratings.values.allSatisfy { $0 > 0 })
        let legacy = try JSONDecoder().decode(FavoritesDTO.self, from: Data(#"{"favorites":[{"id":"6e622a0c-3835-463b-863b-a98164a92c95"}]}"#.utf8))
        #expect(legacy.favorites.count == 1)
    }

    @Test func lenientAboutAndPagination() throws {
        let snake = #"{"items":[{"id":"6e622a0c-3835-463b-863b-a98164a92c95","name":"A","slug":"a","recipe_category":[{"id":"6e622a0c-3835-463b-863b-a98164a92c96","name":"X"}],"date_updated":"2024-03-01 10:00:00"},{"nope":1},{"id":"bad"}],"total":3,"total_pages":1}"#
        let page = try JSONDecoder().decode(PageDTO<RecipeSummaryDTO>.self, from: Data(snake.utf8))
        #expect(page.items.count == 1 && page.rawCount == 3)
        #expect(page.items[0].categories.first?.slug == "x")
        #expect(page.items[0].updatedAt != nil)
        let camel = try JSONDecoder().decode(PageDTO<IDDTO>.self, from: Data(#"{"items":[],"totalPages":4,"total":9}"#.utf8))
        #expect(camel.totalPages == 4 && camel.total == 9)
    }

    @Test func malformedIngredientsAreSkippedNotFatal() throws {
        let json = #"{"id":"6e622a0c-3835-463b-863b-a98164a92c95","name":"A","recipeIngredient":[{"quantity":"1 1/2","display":"x","unit":"oops","food":{"name":null}},7,null,{"quantity":null,"note":"salt","title":"  "}],"recipeInstructions":["x",{"text":"Do","title":"Part","summary":"  "}],"nutrition":{"calories":"520","fatContent":"12 g","bogus":[1]},"settings":{"showNutrition":true}}"#
        let d = RecipeMapper.detail(try JSONDecoder().decode(RecipeDetailDTO.self, from: Data(json.utf8)))
        #expect(d.ingredients.count == 2)
        #expect(d.ingredients[0].quantity == 1.5)
        #expect(d.ingredients[1].sectionTitle == nil)
        #expect(d.steps.count == 1 && d.steps[0].sectionTitle == "Part" && d.steps[0].heading == nil)
        #expect(d.nutrition.map(\.value) == ["520 kcal", "12 g"])
    }

    @Test func nutritionHiddenWhenSettingOff() throws {
        let json = #"{"id":"6e622a0c-3835-463b-863b-a98164a92c95","name":"A","nutrition":{"calories":"5"},"settings":{"showNutrition":false}}"#
        #expect(RecipeMapper.detail(try JSONDecoder().decode(RecipeDetailDTO.self, from: Data(json.utf8))).nutrition.isEmpty)
    }

    @Test func referencedRecipeBecomesDisplayAndStepReferencesMap() throws {
        let ref = "6e622a0c-3835-463b-863b-a98164a92c99"
        let json = #"{"id":"6e622a0c-3835-463b-863b-a98164a92c95","name":"A","recipeIngredient":[{"display":"","referencedRecipe":{"name":"Pizza dough"},"referenceId":"\#(ref)"}],"recipeInstructions":[{"text":"t","ingredientReferences":[{"referenceId":"\#(ref)"}]}]}"#
        let d = RecipeMapper.detail(try JSONDecoder().decode(RecipeDetailDTO.self, from: Data(json.utf8)))
        #expect(d.ingredients[0].display == "Pizza dough")
        #expect(d.steps[0].ingredientIDs == [d.ingredients[0].id])
    }

    @Test(arguments: [
        ("2026-12-23T10:43:13.656048+00:00", 1_798_022_593.656), ("2026-12-23T10:43:13Z", 1_798_022_593), ("2026-12-23T10:43:13", 1_798_022_593),
        ("2026-12-23 10:43:13.5", 1_798_022_593.5), ("2026-12-23T12:43:13+02:00", 1_798_022_593), ("2026-12-23", 1_797_984_000),
    ])
    func dates(text: String, expected: Double) throws {
        let date = try #require(parseServerDate(text))
        #expect(abs(date.timeIntervalSince1970 - expected) < 0.01)
    }

    @Test func invalidDates() { #expect(parseServerDate("yesterday") == nil && parseServerDate("2026-13-01") == nil && parseServerDate("") == nil) }

    @Test(arguments: [
        ("1 hour 15 minutes", 4500), ("1 time 15 min", 4500), ("PT1H15M", 4500), ("45", 2700), ("P1DT2H", 93_600),
        ("30 sek", 30), ("2 timer", 7200), ("ca. 20 minutter", 1200),
    ])
    func durations(text: String, seconds: Int) { #expect(RecipeMapper.parseDuration(text) == seconds) }

    @Test func serverSecondsWin() {
        #expect(RecipeMapper.duration(text: "about an hour", seconds: 3000)?.seconds == 3000)
        #expect(RecipeMapper.duration(text: nil, seconds: nil) == nil)
        #expect(RecipeMapper.duration(text: "", seconds: 1800) == RecipeDuration(text: "", seconds: 1800))
        #expect(RecipeMapper.duration(text: "soon", seconds: nil)?.seconds == nil)
    }

    @Test func yieldText() {
        #expect(RecipeMapper.yieldText(quantity: 4, text: "4 servings") == "4 servings")
        #expect(RecipeMapper.yieldText(quantity: 2, text: "loaves") == "2 loaves")
        #expect(RecipeMapper.yieldText(quantity: 0, text: "") == nil)
        #expect(RecipeMapper.yieldText(quantity: 0, text: "1 brød") == "1 brød")
    }
}
