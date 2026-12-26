import Foundation
import MealieKit

/// A duration in a step, with the name its timer gets. The recipe page and the preparation view both take them
/// from here, so a timer is called the same wherever it is started. Worked out once per recipe, not per render.
nonisolated struct StepTimer: Hashable, Sendable {
    var seconds: Int
    /// What is being timed, e.g. "Simmer red lentils"; nil when the text doesn't tell.
    var name: String?

    static func all(in detail: RecipeDetail) -> [[StepTimer]] {
        let linked = StepIngredientMatcher.ingredientIndices(for: detail)
        return zip(detail.steps, linked).map { step, indices in
            let text = MarkdownBlocks.clean(step.text)
            var seen = Set<Int>()
            let matches = StepTimerParser.timers(in: text).filter { seen.insert($0.seconds).inserted }
            guard !matches.isEmpty else { return [] }
            // The step's own foods first: they are the likeliest to be what is in the pot.
            let order = indices + detail.ingredients.indices.filter { !indices.contains($0) }
            let foods = order.flatMap { [detail.ingredients[$0].food?.name, detail.ingredients[$0].food?.pluralName].compactMap { $0 } }
            return matches.map {
                StepTimer(seconds: $0.seconds, name: TimerNamer.name(for: $0, in: text, heading: step.heading, foods: foods))
            }
        }
    }
}
