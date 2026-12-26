import Foundation
import Testing
@testable import AppLogic
@testable import MealieKit

@MainActor struct RecipeQueryTests {
    private static let soups = Organizer(id: UUID(), name: "Soup", slug: "soup")
    private static let dinner = Organizer(id: UUID(), name: "Dinner", slug: "dinner")
    private static let unused = Organizer(id: UUID(), name: "Unused", slug: "unused")
    private static let quick = Organizer(id: UUID(), name: "Quick", slug: "quick")
    private static let vegan = Organizer(id: UUID(), name: "Vegan", slug: "vegan")
    private static let pot = Organizer(id: UUID(), name: "Pot", slug: "pot")

    private static func summary(_ name: String, added: Double? = nil, updated: Double? = nil, rating: Double? = nil, minutes: Int? = nil,
                                time: String? = nil, categories: [Organizer] = [], tags: [Organizer] = [], tools: [Organizer] = [],
                                favorite: Bool = false) -> RecipeSummary {
        RecipeSummary(id: UUID(), slug: name, name: name,
                      totalTime: minutes.map { RecipeDuration(text: "\($0)", seconds: $0 * 60) } ?? time.map { RecipeDuration(text: $0) },
                      rating: rating, categoryIDs: categories.map(\.id), tagIDs: tags.map(\.id), toolIDs: tools.map(\.id),
                      dateAdded: added.map(Date.init(timeIntervalSince1970:)), updatedAt: updated.map(Date.init(timeIntervalSince1970:)),
                      isFavorite: favorite)
    }

    private let recipes = [
        summary("Apple soup", categories: [soups], tags: [quick], tools: [pot], favorite: true),
        summary("Bean soup", categories: [soups], tags: [vegan]),
        summary("Curry", categories: [dinner], tags: [quick, vegan], tools: [pot]),
        summary("Dumplings", categories: [dinner]),
    ]
    private var cookbook: Cookbook { Cookbook(id: UUID(), name: "Book", slug: "book", recipeIDs: [recipes[1].id, recipes[2].id]) }

    private func run(_ query: RecipeQuery, _ list: [RecipeSummary]? = nil, cookbooks: [Cookbook] = []) -> RecipeQuery.Output {
        query.run(recipes: list ?? recipes, cookbooks: cookbooks, categories: [Self.soups, Self.dinner, Self.unused],
                  tags: [Self.vegan, Self.quick], tools: [Self.pot])
    }

    private func names(_ query: RecipeQuery, _ list: [RecipeSummary]? = nil, cookbooks: [Cookbook] = []) -> [String] {
        run(query, list, cookbooks: cookbooks).recipes.map(\.name)
    }

    @Test func eachScopeShowsItsRecipes() {
        let book = cookbook
        #expect(names(RecipeQuery(sort: .name)) == ["Apple soup", "Bean soup", "Curry", "Dumplings"])
        #expect(names(RecipeQuery(scope: .favorites, sort: .name)) == ["Apple soup"])
        #expect(names(RecipeQuery(scope: .cookbook(book.id), sort: .name), cookbooks: [book]) == ["Bean soup", "Curry"])
        #expect(names(RecipeQuery(scope: .cookbook(UUID()), sort: .name), cookbooks: [book]) == [])
        #expect(names(RecipeQuery(scope: .category(Self.dinner.id), sort: .name)) == ["Curry", "Dumplings"])
    }

    @Test func aFilterIsAnyOfWithinAKindAndAllOfAcrossKinds() {
        var filter = RecipeFilter(tags: [Self.quick.id, Self.vegan.id])
        #expect(names(RecipeQuery(sort: .name, filter: filter)) == ["Apple soup", "Bean soup", "Curry"])
        filter.categories = [Self.soups.id]
        #expect(names(RecipeQuery(sort: .name, filter: filter)) == ["Apple soup", "Bean soup"])
        filter.tools = [Self.pot.id]
        #expect(names(RecipeQuery(sort: .name, filter: filter)) == ["Apple soup"])
    }

    @Test func removingAFilterTakesItOutOfWhicheverKindItIs() {
        var filter = RecipeFilter(categories: [Self.soups.id], tags: [Self.quick.id], tools: [Self.pot.id])
        #expect(filter.count == 3 && !filter.isEmpty)
        filter.remove(Self.quick.id)
        #expect(filter == RecipeFilter(categories: [Self.soups.id], tools: [Self.pot.id]))
        filter.remove(Self.soups.id)
        filter.remove(Self.pot.id)
        #expect(filter.isEmpty && filter.count == 0)
    }

    @Test func optionCountsComeFromTheScopeAndNotFromTheFilter() {
        let filtered = run(RecipeQuery(filter: RecipeFilter(categories: [Self.soups.id])))
        #expect(filtered.categories.map(\.name) == ["Dinner", "Soup"])
        #expect(filtered.categories.map(\.count) == [2, 2])
        #expect(filtered.tags.map(\.name) == ["Quick", "Vegan"] && filtered.tags.map(\.count) == [2, 2])
        #expect(filtered.tools.map(\.count) == [2])
    }

    @Test func optionsWithoutRecipesInTheScopeAreLeftOut() {
        let output = run(RecipeQuery(scope: .favorites))
        #expect(output.categories.map(\.name) == ["Soup"])
        #expect(output.tags.map(\.name) == ["Quick"])
        #expect(output.categories.map(\.count) == [1])
    }

    @Test(arguments: [SortOption.recentlyAdded, .recentlyUpdated])
    func newestFirstWithUndatedLastAndTiesByName(sort: SortOption) {
        let added = sort == .recentlyAdded
        func dated(_ name: String, _ day: Double?) -> RecipeSummary {
            Self.summary(name, added: added ? day : nil, updated: added ? nil : day)
        }
        let list = [dated("Undated B", nil), dated("Old", 1), dated("New B", 3), dated("Undated A", nil), dated("New A", 3)]
        #expect(names(RecipeQuery(sort: sort), list) == ["New A", "New B", "Old", "Undated A", "Undated B"])
    }

    @Test func noChosenOrderMeansRecentlyAdded() {
        let list = [Self.summary("A", added: 1), Self.summary("B", added: 2)]
        #expect(names(RecipeQuery(sort: nil), list) == ["B", "A"])
    }

    @Test func byNameCountsNumbersAndIgnoresCase() {
        let list = ["cherry", "Dish 10", "Banana", "Dish 2"].map { Self.summary($0) }
        #expect(names(RecipeQuery(sort: .name), list) == ["Banana", "cherry", "Dish 2", "Dish 10"])
    }

    @Test func byRatingBestFirstWithUnratedLastAndTiesByName() {
        let list = [Self.summary("Unrated"), Self.summary("Fine B", rating: 3), Self.summary("Best", rating: 5), Self.summary("Fine A", rating: 3)]
        #expect(names(RecipeQuery(sort: .rating), list) == ["Best", "Fine A", "Fine B", "Unrated"])
    }

    @Test func byTotalTimeQuickestFirstWithUnknownLastAndTiesByName() {
        let list = [Self.summary("None"), Self.summary("Slow", minutes: 90), Self.summary("Quick B", minutes: 10),
                    Self.summary("Words", time: "a while"), Self.summary("Quick A", minutes: 10)]
        #expect(names(RecipeQuery(sort: .totalTime), list) == ["Quick A", "Quick B", "Slow", "None", "Words"])
    }

    @Test func searchResultsKeepTheSearchOrderWithoutDuplicates() {
        let found = [recipes[3].id, recipes[0].id, UUID(), recipes[3].id, recipes[1].id]
        #expect(names(RecipeQuery(sort: nil, searchIDs: found)) == ["Dumplings", "Apple soup", "Bean soup"])
        #expect(names(RecipeQuery(sort: nil, searchIDs: [])) == [])
    }

    @Test func searchResultsStillObeyScopeAndFilter() {
        let found = recipes.reversed().map(\.id)
        #expect(names(RecipeQuery(filter: RecipeFilter(categories: [Self.soups.id]), searchIDs: found)) == ["Bean soup", "Apple soup"])
        #expect(names(RecipeQuery(scope: .favorites, searchIDs: found)) == ["Apple soup"])
    }

    @Test func resultsAppearAtOnceAndFollowALaterChange() async throws {
        let store = RecipeStore.preview()
        let results = RecipeResults()
        #expect(results.output == nil)
        await results.update(RecipeQuery(sort: .name), store: store)
        #expect(results.output?.recipes.count == store.recipes.count && !store.recipes.isEmpty)
        let favorite = try #require(store.recipes.first { !$0.isFavorite }).id
        store.toggleFavorite(favorite)
        await results.update(RecipeQuery(scope: .favorites), store: store)
        let shown = try #require(results.output?.recipes)
        #expect(shown.contains { $0.id == favorite } && shown.allSatisfy(\.isFavorite))
    }
}
