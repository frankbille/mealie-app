import Foundation
import Testing
@testable import AppLogic
@testable import MealieKit

@MainActor struct RecipeModelTests {
    private let test = TestDefaults()
    private var progress: CookingProgressStore { CookingProgressStore(defaults: test.defaults) }

    /// A store with one recipe that never syncs: signing in would only add background work to every test here.
    @MainActor private struct Library {
        let fake = FakeMealie(recipes: FakeMealie.recipes(1))
        let directory = FileManager.default.temporaryDirectory.appending(path: "mealie-model-\(UUID().uuidString)")
        let store: RecipeStore
        let id: UUID

        /// - Parameter stored: whether the recipe's page is already downloaded, or only listed.
        init(servings: Double? = 4, stored: Bool = true) throws {
            let listed = fake.state.withLock { $0.recipes[0] }
            id = listed.id
            let database = try AppDatabase.open(directory: directory)
            let json = try JSONSerialization.data(withJSONObject: fake.summaryJSON(listed))
            try database.upsertSummaries([try JSONDecoder().decode(RecipeSummaryDTO.self, from: json)])
            if stored {
                let flour = RecipeDetail.Ingredient(quantity: 1, unit: .init(name: "cup", pluralName: "cups"), food: .init(name: "flour"), display: "1 cup flour")
                try database.saveDetails([(RecipeDetail(id: id, slug: listed.name, name: listed.name, servings: servings,
                                                        ingredients: [flour], steps: [.init(text: "Bake 20 minutes")]), nil)])
            }
            let client = APIClient(baseURL: fake.base, token: "token", protocols: [MockURLProtocol.self])
            let engine = SyncEngine(database: database, client: client, userID: fake.userID, refreshesToken: false, tokenRefreshed: nil)
            store = RecipeStore(backend: .init(database: database, engine: engine, client: client, displayName: "Test", needsReauthentication: {}),
                                images: RecipeImageStore())
        }

        func cleanup() {
            store.shutdown()
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private func page(_ library: Library) -> RecipeModel {
        let model = RecipeModel(progress: progress)
        model.bind(store: library.store, id: library.id)
        return model
    }

    @Test func goingFromFourToEightServingsDoublesTheScale() throws {
        let library = try Library(servings: 4)
        defer { library.cleanup() }
        let model = page(library)
        for expected in [5.0, 6, 7, 8] {
            model.stepUp()
            #expect(model.scaledServings == expected)
        }
        #expect(model.scale == 2)
    }

    @Test func servingsNeverGoBelowOne() throws {
        let library = try Library(servings: 4)
        defer { library.cleanup() }
        let model = page(library)
        for _ in 0..<3 {
            #expect(model.canStepDown)
            model.stepDown()
        }
        #expect(model.scaledServings == 1 && !model.canStepDown)
        model.stepDown()
        #expect(model.scaledServings == 1)
    }

    @Test func withoutServingsTheScaleWalksTheFixedSteps() throws {
        let library = try Library(servings: nil)
        defer { library.cleanup() }
        let model = page(library)
        #expect(model.baseServings == nil && model.scaledServings == nil && model.scale == 1)
        var up: [Double] = []
        for _ in 0..<5 { model.stepUp(); up.append(model.scale) }
        #expect(up == [2, 3, 4, 6, 7])
        var down: [Double] = []
        while model.canStepDown, down.count < 10 { model.stepDown(); down.append(model.scale) }
        #expect(down == [6, 4, 3, 2, 1, 0.5])
    }

    @Test func ingredientQuantitiesFollowTheScale() throws {
        let library = try Library(servings: 4)
        defer { library.cleanup() }
        let model = page(library)
        let flour = try #require(model.sections.first?.ingredients.first)
        let english = Locale(identifier: "en_US")
        #expect(IngredientFormatter.parts(for: flour, scale: model.scale, locale: english).quantity == "1 cup")
        for _ in 0..<4 { model.stepUp() }
        #expect(IngredientFormatter.parts(for: flour, scale: model.scale, locale: english).quantity == "2 cups")
    }

    @Test func aChangedScaleIsWrittenIntoTheCookingInProgress() throws {
        let library = try Library()
        defer { library.cleanup() }
        progress.save(CookingProgress(recipeID: library.id, page: 1, checked: [], scale: 1, savedAt: .now))
        page(library).scale = 2
        let saved = progress.load(library.id)
        #expect(saved?.scale == 2 && saved?.page == 1)
    }

    @Test func changingTheScaleDoesNotStartACookingSession() throws {
        let library = try Library()
        defer { library.cleanup() }
        page(library).stepUp()
        #expect(progress.load(library.id) == nil)
    }

    @Test func cookingInProgressDecidesTheScaleWhenThePageOpens() throws {
        let library = try Library()
        defer { library.cleanup() }
        progress.save(CookingProgress(recipeID: library.id, page: 1, checked: [], scale: 3, savedAt: .now))
        #expect(page(library).scale == 3)
    }

    @Test func aRecipeNotStoredYetIsLoadedAndAFailureSaysSo() async throws {
        let library = try Library(stored: false)
        defer { library.cleanup() }
        library.fake.state.withLock { $0.recipes[0].malformed = true }
        let model = page(library)
        #expect(model.detail == nil && model.title == "Recipe 0")
        await model.refresh(store: library.store)
        #expect(model.loading == .failed && model.detail == nil)
        library.fake.state.withLock { $0.recipes[0].malformed = false }
        await model.refresh(store: library.store)
        #expect(model.loading == .idle && model.detail?.id == library.id)
        #expect(model.sections.count == 1 && model.stepTimers.map { $0.map(\.seconds) } == [[1200]])
    }

    @Test func ingredientsAreGroupedByTheirSectionTitles() {
        let sections = IngredientSection.group([
            ingredient("salt"), ingredient("pepper", section: "   "),
            ingredient("cream", section: " Sauce "), ingredient("butter"), ingredient("stock", section: ""),
            ingredient("flour", section: "Dough"),
        ])
        #expect(sections.map(\.title) == [nil, "Sauce", "Dough"])
        #expect(sections.map { $0.ingredients.map(\.display) } == [["salt", "pepper"], ["cream", "butter", "stock"], ["flour"]])
    }

    @Test func aBlankFirstTitleGivesAnUntitledSection() {
        #expect(IngredientSection.group([ingredient("salt", section: " ")]).map(\.title) == [nil])
        #expect(IngredientSection.group([]).isEmpty)
    }

    @Test func theRecipesOwnLinksDecideWhichIngredientsAStepUses() {
        var detail = recipe(steps: ["Chop the onion.", "Simmer the onion."])
        detail.steps[0].ingredientIDs = [detail.ingredients[0].id, UUID()]
        #expect(StepIngredientMatcher.ingredientIndices(for: detail) == [[0], []])
    }

    @Test func withoutLinksOnlyWholeWordsMatch() {
        let detail = recipe(ingredients: [ingredient("pea"), ingredient("tomato", plural: "tomatoes")],
                            steps: ["Slice the peach.", "Add the Tomatoes, then the pea.", "Stir in [tomato](https://x.test/pea)."])
        #expect(StepIngredientMatcher.ingredientIndices(for: detail) == [[], [0, 1], [1]])
    }

    @Test func danishLettersArePartOfTheWord() {
        let detail = recipe(ingredients: [ingredient("løg"), ingredient("øl"), ingredient("rødløg")],
                            steps: ["Hak hvidløget og hvidløg.", "Svits løg.", "Skær rødløg i både."])
        #expect(StepIngredientMatcher.ingredientIndices(for: detail) == [[], [0], [2]])
    }

    @Test func hoursAndMinutesAreOneTimer() {
        let timers = StepTimer.all(in: recipe(steps: ["Steg i ovnen i 1 time og 15 minutter."]))
        #expect(timers.map { $0.map(\.seconds) } == [[4500]])
    }

    @Test func theSameDurationTwiceInAStepIsOneTimer() {
        let timers = StepTimer.all(in: recipe(steps: ["Fry for 5 minutes, turn and fry for 5 minutes. Rest 2 minutes.", "Serve."]))
        #expect(timers.map { $0.map(\.seconds) } == [[300, 120], []])
    }
}
