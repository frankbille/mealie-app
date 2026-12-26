import Foundation
import MealieKit

/// Ingredients grouped by their section titles.
struct IngredientSection: Identifiable {
    let id: UUID
    let title: String?
    let ingredients: [RecipeDetail.Ingredient]

    static func group(_ all: [RecipeDetail.Ingredient]) -> [IngredientSection] {
        var sections: [IngredientSection] = []
        for ingredient in all {
            let title = ingredient.sectionTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let title, !title.isEmpty || sections.isEmpty {
                sections.append(IngredientSection(id: ingredient.id, title: title.isEmpty ? nil : title, ingredients: [ingredient]))
            } else if sections.isEmpty {
                sections.append(IngredientSection(id: ingredient.id, title: nil, ingredients: [ingredient]))
            } else {
                let last = sections.removeLast()
                sections.append(IngredientSection(id: last.id, title: last.title, ingredients: last.ingredients + [ingredient]))
            }
        }
        return sections
    }
}
