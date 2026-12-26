import Foundation
import MealieKit
import Observation

/// State of one cooking run. Pure model: no SwiftUI, persists itself after every change.
@MainActor @Observable
final class CookingSession {
    let detail: RecipeDetail
    let scale: Double
    /// 0 = gather ingredients, 1...stepCount = steps, stepCount + 1 = done.
    var page: Int { didSet { if page != oldValue { persist() } } }
    private(set) var checked: Set<UUID>

    @ObservationIgnored let stepIngredients: [[Int]]
    @ObservationIgnored let stepTimers: [[StepTimer]]
    @ObservationIgnored private let store: CookingProgressStore
    @ObservationIgnored private let savesOnBegin: Bool
    @ObservationIgnored private var isStopped = false
    @ObservationIgnored private var hasReachedDone = false

    var stepCount: Int { detail.steps.count }
    var donePage: Int { stepCount + 1 }
    var isDone: Bool { page == donePage }
    var stepIndex: Int? { (1...max(1, stepCount)).contains(page) && stepCount > 0 ? page - 1 : nil }

    /// - Parameters:
    ///   - fresh: ignore saved progress.
    ///   - startPage: overrides the saved page, e.g. when returning from a timer.
    init(detail: RecipeDetail, scale: Double, fresh: Bool, startPage: Int?, store: CookingProgressStore = .init()) {
        self.detail = detail
        self.store = store
        let saved = fresh ? nil : store.load(detail.id)
        self.scale = saved?.scale ?? scale
        self.checked = saved?.checked ?? []
        let firstPage = detail.ingredients.isEmpty ? 1 : 0
        let proposed = startPage ?? saved?.page ?? firstPage
        self.page = min(max(proposed, 0), detail.steps.count + 1)
        stepIngredients = StepIngredientMatcher.ingredientIndices(for: detail)
        stepTimers = StepTimer.all(in: detail)
        savesOnBegin = fresh || startPage != nil
    }

    /// The view is on screen. Not part of `init`: SwiftUI builds and discards sessions while re-rendering,
    /// which would bring back progress that was just stopped.
    func begin() { if savesOnBegin { persist() } }

    /// Nothing is saved from here on, not even a page change while the view is being dismissed.
    /// Clearing what is already saved is `TimerCenter.stopCooking`.
    func stop() { isStopped = true }

    func ingredients(forStep index: Int) -> [RecipeDetail.Ingredient] {
        stepIngredients[index].map { detail.ingredients[$0] }
    }

    func isChecked(_ id: UUID) -> Bool { checked.contains(id) }

    func toggle(_ id: UUID) {
        if !checked.insert(id).inserted { checked.remove(id) }
        persist()
    }

    func next() { if page < donePage { page += 1 } }
    func previous() { if page > 0 { page -= 1 } }

    func finish() { store.clear(detail.id) }

    /// True once per run, on the Done page: after an undo there, going back and forward must not register it again.
    func reachDone() -> Bool {
        guard isDone, !hasReachedDone else { return false }
        hasReachedDone = true
        return true
    }

    private func persist() {
        guard !isStopped else { return }
        guard !isDone else { store.clear(detail.id); return }
        store.save(CookingProgress(recipeID: detail.id, page: page, checked: checked, scale: scale, savedAt: .now))
    }
}
