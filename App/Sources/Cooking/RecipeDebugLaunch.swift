#if DEBUG
import MealieKit
import SwiftUI

/// `-recipe <slug>` opens a recipe in the Recipes tab, `-cook <page>` then opens the preparation view at that page
/// (0 = gather, n = step n), `-timers` seeds sample timers, `-timer <seconds>` starts one short timer,
/// `-noPermission` skips the alarm and notification prompts, `-noAlarms` acts as if alarms were refused, `-scroll ingredients|steps`.
/// Works with a real signed-in session: the recipe is pushed onto the live library.
struct RecipeDebugLaunch {
    var slug: String
    var cookPage: Int?
    var seedTimers: Bool
    var shortTimer: Int?

    static let current: RecipeDebugLaunch? = {
        let args = ProcessInfo.processInfo.arguments
        func value(_ name: String) -> String? { args.firstIndex(of: name).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil } }
        guard let slug = value("-recipe") else { return nil }
        return RecipeDebugLaunch(slug: slug, cookPage: value("-cook").flatMap(Int.init), seedTimers: args.contains("-timers"),
                                 shortTimer: value("-timer").flatMap(Int.init))
    }()
}

private struct DebugLaunchActions: ViewModifier {
    @Binding var path: [UUID]
    @Environment(RecipeStore.self) private var store
    @Environment(CookingCoordinator.self) private var coordinator
    @Environment(TimerCenter.self) private var timers
    @State private var done = false

    func body(content: Content) -> some View {
        content.task(id: store.recipes.count) {
            guard !done, let debug = RecipeDebugLaunch.current, let recipe = store.recipes.first(where: { $0.slug == debug.slug }) else { return }
            done = true
            path = [recipe.id]
            Task { await startTimers(debug, recipe: recipe) }
            if let page = debug.cookPage { coordinator.cook(recipe.id, fresh: true, page: page) }
        }
    }

    private func startTimers(_ debug: RecipeDebugLaunch, recipe: RecipeSummary) async {
        let ring = ProcessInfo.processInfo.arguments.contains("-ring")
        guard debug.seedTimers || debug.shortTimer != nil || ring else { return }
        var detail = store.detail(for: recipe.id)
        if detail == nil { detail = try? await store.loadDetail(for: recipe.id) }
        guard let detail else { return }
        let stepTimers = StepTimer.all(in: detail)
        func start(step: Int, name: String?, seconds: Int) {
            timers.start(recipeID: recipe.id, recipeName: recipe.name, stepIndex: step, name: name, seconds: seconds)
        }
        func name(step: Int) -> String? { stepTimers.indices.contains(step) ? stepTimers[step].first?.name : nil }
        if debug.seedTimers {
            // The two longest the recipe mentions, so they are still running when looked at.
            let all = stepTimers.enumerated().flatMap { step, list in list.map { (step: step, timer: $0) } }
            for item in all.sorted(by: { $0.timer.seconds > $1.timer.seconds }).prefix(2) {
                start(step: item.step, name: item.timer.name, seconds: item.timer.seconds)
            }
        }
        if let seconds = debug.shortTimer { start(step: 1, name: name(step: 1), seconds: seconds) }
        if ring { start(step: 2, name: name(step: 2), seconds: 2) }
    }
}

extension View {
    func debugLaunchActions(path: Binding<[UUID]>) -> some View { modifier(DebugLaunchActions(path: path)) }
}
#else
import SwiftUI

extension View {
    func debugLaunchActions(path: Binding<[UUID]>) -> some View { self }
}
#endif
