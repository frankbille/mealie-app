#if DEBUG
import MealieKit
import SwiftUI

/// `-recipe <slug>` opens a recipe directly, `-cook <page>` then opens the preparation view at that page
/// (0 = gather, n = step n), `-timers` seeds sample timers, `-noPermission` skips the notification prompt, `-scroll ingredients|steps`.
struct RecipeDebugLaunch {
    var slug: String
    var cookPage: Int?
    var seedTimers: Bool

    static let current: RecipeDebugLaunch? = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-recipe"), args.indices.contains(i + 1) else { return nil }
        let page = args.firstIndex(of: "-cook").flatMap { args.indices.contains($0 + 1) ? Int(args[$0 + 1]) : nil }
        return RecipeDebugLaunch(slug: args[i + 1], cookPage: page, seedTimers: args.contains("-timers"))
    }()
}

struct DebugRecipeRoot: View {
    let debug: RecipeDebugLaunch
    @Environment(RecipeStore.self) private var store
    @Environment(CookingCoordinator.self) private var coordinator
    @Environment(TimerCenter.self) private var timers

    var body: some View {
        let recipe = store.recipes.first { $0.slug == debug.slug }
        NavigationStack { if let recipe { RecipeDetailView(recipeID: recipe.id) } }
            .task {
                guard let recipe else { return }
                if debug.seedTimers {
                    timers.start(recipeID: recipe.id, recipeName: recipe.name, stepIndex: 1, label: "20 min", seconds: 1200)
                    timers.start(recipeID: recipe.id, recipeName: recipe.name, stepIndex: 1, label: "3 min", seconds: 180)
                }
                if ProcessInfo.processInfo.arguments.contains("-ring") {
                    timers.start(recipeID: recipe.id, recipeName: recipe.name, stepIndex: 2, label: "2 s", seconds: 2)
                }
                if let page = debug.cookPage { coordinator.cook(recipe.id, fresh: true, page: page) }
            }
    }
}
#endif
