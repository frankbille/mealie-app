#if DEBUG
import MealieKit
import SwiftUI

/// `-recipe <slug>` opens a recipe in the Recipes tab, `-cook <page>` then opens the preparation view at that page
/// (0 = gather, n = step n), `-timers` seeds sample timers, `-timer <seconds>` starts one short timer,
/// `-noPermission` skips the notification prompt, `-scroll ingredients|steps`.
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
            if debug.seedTimers {
                timers.start(recipeID: recipe.id, recipeName: recipe.name, stepIndex: 1, label: DurationText.short(1200), seconds: 1200)
                timers.start(recipeID: recipe.id, recipeName: recipe.name, stepIndex: 1, label: DurationText.short(180), seconds: 180)
            }
            if let seconds = debug.shortTimer {
                timers.start(recipeID: recipe.id, recipeName: recipe.name, stepIndex: 1, label: DurationText.short(seconds), seconds: seconds)
            }
            if ProcessInfo.processInfo.arguments.contains("-ring") {
                timers.start(recipeID: recipe.id, recipeName: recipe.name, stepIndex: 2, label: DurationText.short(2), seconds: 2)
            }
            if let page = debug.cookPage { coordinator.cook(recipe.id, fresh: true, page: page) }
        }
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
