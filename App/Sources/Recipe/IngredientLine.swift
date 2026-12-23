import MealieKit
import SwiftUI

/// "400 g rigatoni, thinly sliced" with the quantity set apart in the accent color.
struct IngredientText: View {
    let parts: IngredientFormatter.Parts

    var body: some View {
        let name = Text(parts.name)
        let note = parts.note.map { Text(verbatim: ", \($0)").foregroundStyle(.secondary) } ?? Text(verbatim: "")
        if let quantity = parts.quantity {
            Text("\(Text(quantity).fontWeight(.semibold).foregroundStyle(Theme.accent).monospacedDigit()) \(name)\(note)")
        } else {
            Text("\(name)\(note)")
        }
    }
}

/// Plain row for reading on the recipe page. Checking off belongs to the preparation view.
struct IngredientRow: View {
    let ingredient: RecipeDetail.Ingredient
    let scale: Double

    var body: some View {
        IngredientText(parts: IngredientFormatter.parts(for: ingredient, scale: scale))
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }
}

/// Tap-to-check row used in the preparation view: the gather page, the steps and the complete list.
struct CheckableIngredientRow: View {
    let ingredient: RecipeDetail.Ingredient
    let scale: Double
    let isChecked: Bool
    var minHeight: CGFloat = 44
    let toggle: () -> Void

    var body: some View {
        let parts = IngredientFormatter.parts(for: ingredient, scale: scale)
        Button(action: toggle) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isChecked ? Theme.accent : Color.secondary)
                    .imageScale(.large)
                IngredientText(parts: parts)
                    .strikethrough(isChecked).opacity(isChecked ? 0.45 : 1)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: minHeight)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isChecked ? .isSelected : [])
        .accessibilityHint(isChecked ? "Double tap to uncheck" : "Double tap to check off")
    }
}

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
