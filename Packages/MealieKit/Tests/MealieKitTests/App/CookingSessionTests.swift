import Foundation
import Testing
@testable import AppLogic
@testable import MealieKit

@MainActor struct CookingSessionTests {
    private let test = TestDefaults()
    private let soup = recipe()
    private var store: CookingProgressStore { CookingProgressStore(defaults: test.defaults) }

    private func session(_ detail: RecipeDetail? = nil, scale: Double = 1, fresh: Bool = false, startPage: Int? = nil) -> CookingSession {
        CookingSession(detail: detail ?? soup, scale: scale, fresh: fresh, startPage: startPage, store: store)
    }

    private func saved(page: Int, scale: Double = 1, checked: Set<UUID> = [], at date: Date = .now) {
        store.save(CookingProgress(recipeID: soup.id, page: page, checked: checked, scale: scale, savedAt: date))
    }

    @Test func walksFromGatherThroughEveryStepToDoneAndStaysInsideTheEnds() {
        let s = session()
        #expect(s.page == 0 && s.stepIndex == nil && s.stepCount == 3)
        s.previous()
        #expect(s.page == 0)
        for index in 0..<3 {
            s.next()
            #expect(s.stepIndex == index && !s.isDone)
        }
        s.next()
        #expect(s.isDone && s.page == s.donePage && s.stepIndex == nil)
        s.next()
        #expect(s.page == 4)
        s.previous()
        #expect(s.stepIndex == 2)
    }

    @Test func reachingDoneClearsTheSavedPlace() {
        let s = session()
        s.next()
        #expect(store.load(soup.id)?.page == 1)
        while !s.isDone { s.next() }
        #expect(store.load(soup.id) == nil)
    }

    @Test func doneIsReachedOncePerRunSoAnUndoSticksWhenPaging() {
        let s = session()
        #expect(!s.reachDone())
        while !s.isDone { s.next() }
        #expect(s.reachDone())
        s.previous()
        #expect(!s.reachDone())
        s.next()
        #expect(s.isDone && !s.reachDone())
    }

    @Test func cookingAgainReachesDoneAgain() {
        for _ in 0..<2 { #expect(session(fresh: true, startPage: 99).reachDone()) }
    }

    @Test func finishingClearsTheSavedPlace() {
        let s = session()
        s.next()
        s.finish()
        #expect(store.load(soup.id) == nil)
    }

    @Test func comingBackRestoresPageTickedIngredientsAndScale() {
        let first = session(scale: 2)
        first.toggle(soup.ingredients[1].id)
        first.next()
        first.next()
        let back = session(scale: 1)
        #expect(back.page == 2 && back.scale == 2)
        #expect(back.isChecked(soup.ingredients[1].id) && !back.isChecked(soup.ingredients[0].id))
    }

    @Test func thePlaceExpiresAfterTwelveHours() {
        let start = Date.now
        saved(page: 2, at: start)
        #expect(store.load(soup.id, now: start + 12 * 3600 - 1)?.page == 2)
        #expect(store.load(soup.id, now: start + 12 * 3600 + 1) == nil)
        #expect(store.load(soup.id, now: start) == nil, "an expired place is removed, not just hidden")
    }

    @Test func aSessionStartsOverWhenThePlaceIsTooOld() {
        saved(page: 2, scale: 3, at: .now - 13 * 3600)
        let s = session()
        #expect(s.page == 0 && s.scale == 1)
    }

    @Test func freshIgnoresTheSavedPlace() {
        saved(page: 2, scale: 3, checked: [soup.ingredients[0].id])
        let s = session(scale: 2, fresh: true)
        #expect(s.page == 0 && s.scale == 2 && s.checked.isEmpty)
    }

    @Test func aStartPageOverridesTheSavedPageOnly() {
        saved(page: 1, scale: 3)
        let s = session(startPage: 3)
        #expect(s.page == 3 && s.scale == 3)
        s.begin()
        #expect(store.load(soup.id)?.page == 3)
    }

    @Test func aFreshSessionSavesNothingUntilItBegins() {
        saved(page: 2)
        let s = session(fresh: true)
        #expect(store.load(soup.id)?.page == 2)
        s.begin()
        #expect(store.load(soup.id)?.page == 0)
    }

    @Test func beginningAnOrdinarySessionSavesNothing() {
        session().begin()
        #expect(store.load(soup.id) == nil)
    }

    @Test func afterStopNothingIsSaved() {
        let s = session(fresh: true)
        s.next()
        s.stop()
        store.clear(soup.id)
        s.next()
        s.previous()
        s.toggle(soup.ingredients[0].id)
        s.begin()
        #expect(store.load(soup.id) == nil)
    }

    @Test func aRecipeWithoutIngredientsStartsAtTheFirstStep() {
        let s = session(recipe(ingredients: []))
        #expect(s.page == 1 && s.stepIndex == 0)
    }

    @Test(arguments: [(-3, 0), (99, 4)])
    func startPagesOutOfRangeAreClamped(asked: Int, shown: Int) {
        #expect(session(startPage: asked).page == shown)
    }

    @Test func tickingAnIngredientTwiceUnticksIt() {
        let s = session()
        let id = soup.ingredients[0].id
        s.toggle(id)
        #expect(s.isChecked(id) && store.load(soup.id)?.checked == [id])
        s.toggle(id)
        #expect(!s.isChecked(id) && store.load(soup.id)?.checked == [])
    }

    @Test func stepsKnowTheirIngredientsAndTimers() {
        let s = session()
        #expect(s.ingredients(forStep: 0).map(\.display) == ["onion"])
        #expect(s.stepTimers.map { $0.map(\.seconds) } == [[], [480], []])
    }
}
