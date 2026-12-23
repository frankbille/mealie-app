import MealieKit
import SwiftUI

struct RecipeCard: View {
    let recipe: RecipeSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            RecipeImage(id: recipe.id, version: recipe.imageVersion)
                .aspectRatio(4 / 3, contentMode: .fit)
                .clipShape(.rect(cornerRadius: Theme.cardRadius, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if recipe.isFavorite {
                        Image(systemName: "heart.fill")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(8)
                            .background(Theme.accent.gradient, in: .circle)
                            .padding(8)
                    }
                }
            VStack(alignment: .leading, spacing: 3) {
                Text(recipe.name)
                    .font(Theme.cardTitleFont)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                meta
            }
            .padding(.horizontal, 2)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    @ViewBuilder private var meta: some View {
        let time = timeText
        let rating = recipe.rating ?? 0
        if time != nil || rating > 0 {
            HStack(spacing: 10) {
                if let time { Label(time, systemImage: "clock") }
                if rating > 0 { Label(rating.formatted(.number.precision(.fractionLength(0...1))), systemImage: "star.fill") }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .labelStyle(CompactLabelStyle())
            .lineLimit(1)
        } else {
            // Keeps card heights equal across a row.
            Text(verbatim: " ").font(.caption)
        }
    }

    private var timeText: String? {
        recipe.totalTime.map { $0.displayText() }.flatMap { $0.isEmpty ? nil : $0 }
    }

    private var accessibilityText: String {
        var parts = [recipe.name]
        if let timeText { parts.append(timeText) }
        if let rating = recipe.rating, rating > 0 {
            parts.append(String(localized: "rated \(rating.formatted(.number.precision(.fractionLength(0...1)))) of 5"))
        }
        if recipe.isFavorite { parts.append(String(localized: "favorite")) }
        return parts.joined(separator: ", ")
    }
}

private struct CompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) { configuration.icon.imageScale(.small); configuration.title }
    }
}
