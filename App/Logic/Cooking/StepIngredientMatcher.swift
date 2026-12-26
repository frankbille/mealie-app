import Foundation
import MealieKit

/// Decides which ingredients belong to which step.
nonisolated enum StepIngredientMatcher {
    /// Indices into `detail.ingredients`, one array per step. Uses the recipe's own links; when the recipe has
    /// none at all, falls back to whole-word food-name matches in the step text.
    static func ingredientIndices(for detail: RecipeDetail) -> [[Int]] {
        let byID = Dictionary(detail.ingredients.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        let hasLinks = detail.steps.contains { step in step.ingredientIDs.contains { byID[$0] != nil } }
        if hasLinks {
            return detail.steps.map { step in step.ingredientIDs.compactMap { byID[$0] } }
        }
        let names = detail.ingredients.map(searchNames)
        return detail.steps.map { step in
            let text = MarkdownBlocks.plain(step.text).lowercased()
            return names.indices.filter { index in names[index].contains { containsWord($0, in: text) } }
        }
    }

    private static func searchNames(_ ingredient: RecipeDetail.Ingredient) -> [String] {
        guard let food = ingredient.food else { return [] }
        return [food.name, food.pluralName].compactMap { $0?.lowercased() }.filter { $0.count >= 3 }
    }

    private static func containsWord(_ word: String, in text: String) -> Bool {
        var start = text.startIndex
        while let range = text.range(of: word, range: start..<text.endIndex) {
            let before = range.lowerBound == text.startIndex || !text[text.index(before: range.lowerBound)].isLetter
            let after = range.upperBound == text.endIndex || !text[range.upperBound].isLetter
            if before && after { return true }
            start = range.upperBound
        }
        return false
    }
}
