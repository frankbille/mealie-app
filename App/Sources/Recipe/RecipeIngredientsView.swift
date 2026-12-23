import MealieKit
import SwiftUI

struct ScaleControl: View {
    let model: RecipeModel

    var body: some View {
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 0) {
                Text(model.scaledServings != nil ? "Servings" : "Scale").font(.caption).foregroundStyle(.secondary)
                Text(valueText).font(.title3.weight(.semibold)).monospacedDigit().contentTransition(.numericText())
            }
            Spacer(minLength: 8)
            button("minus", "Fewer servings", enabled: model.canStepDown, action: model.stepDown)
            button("plus", "More servings", enabled: true, action: model.stepUp)
        }
        .padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 6)
        .background(.fill.tertiary, in: .capsule)
        .animation(.snappy, value: model.scale)
        .accessibilityElement(children: .contain)
    }

    private var valueText: String {
        if let servings = model.scaledServings { return servings.formatted(.number.precision(.fractionLength(0...1))) }
        return "×" + model.scale.formatted(.number.precision(.fractionLength(0...1)))
    }

    private func button(_ symbol: String, _ label: LocalizedStringKey, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.body.weight(.bold)).frame(width: 44, height: 44).contentShape(.circle)
        }
        .buttonStyle(.plain).foregroundStyle(enabled ? Theme.accent : Color.secondary.opacity(0.5)).disabled(!enabled)
        .accessibilityLabel(label)
    }
}

struct RecipeIngredientsView: View {
    let model: RecipeModel

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 12) {
            Text("Ingredients").font(Theme.headingFont).accessibilityAddTraits(.isHeader)
            ScaleControl(model: model)
            if model.sections.isEmpty {
                Text("No ingredients listed.").foregroundStyle(.secondary)
            }
            ForEach(model.sections) { section in
                VStack(alignment: .leading, spacing: 0) {
                    if let title = section.title {
                        Text(title).font(.headline).padding(.top, 10).padding(.bottom, 2).accessibilityAddTraits(.isHeader)
                    }
                    ForEach(section.ingredients) { ingredient in
                        CheckableIngredientRow(ingredient: ingredient, scale: model.scale, isChecked: model.checked.contains(ingredient.id)) {
                            if !model.checked.insert(ingredient.id).inserted { model.checked.remove(ingredient.id) }
                        }
                        Divider()
                    }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: model.checked)
    }
}
