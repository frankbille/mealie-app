import MealieKit
import SwiftUI

struct RecipeStepsView: View {
    let model: RecipeModel
    @Environment(TimerCenter.self) private var timers
    @Environment(RecipeStore.self) private var store

    var body: some View {
        let steps = model.detail?.steps ?? []
        VStack(alignment: .leading, spacing: 18) {
            Text("Steps").font(Theme.headingFont).accessibilityAddTraits(.isHeader)
            if steps.isEmpty {
                Text("This recipe has no steps yet.").foregroundStyle(.secondary)
            }
            ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                VStack(alignment: .leading, spacing: 10) {
                    if let section = step.sectionTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !section.isEmpty {
                        Text(section).font(.title3.weight(.semibold)).padding(.top, index == 0 ? 0 : 8)
                            .accessibilityAddTraits(.isHeader)
                    }
                    HStack(alignment: .top, spacing: 14) {
                        Text(verbatim: "\(index + 1)").font(.subheadline.weight(.bold)).foregroundStyle(.white).monospacedDigit()
                            .frame(width: 30, height: 30).background(Theme.accent, in: .circle).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 10) {
                            if let heading = step.heading?.trimmingCharacters(in: .whitespacesAndNewlines), !heading.isEmpty {
                                Text(heading).font(.headline)
                            }
                            MarkdownView(text: step.text, font: .body)
                            timerChips(index: index)
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Step \(index + 1)")
                }
            }
        }
        .recipeImages(store, recipeID: model.detail?.id ?? UUID())
    }

    @ViewBuilder private func timerChips(index: Int) -> some View {
        let matches = index < model.stepTimers.count ? model.stepTimers[index] : []
        if !matches.isEmpty, let detail = model.detail {
            FlowLayout(spacing: 8) {
                ForEach(matches, id: \.seconds) { match in
                    Button {
                        timers.start(recipeID: detail.id, recipeName: detail.name, stepIndex: index,
                                     label: DurationText.short(match.seconds), seconds: match.seconds)
                    } label: {
                        Label(DurationText.short(match.seconds), systemImage: "timer").frame(minHeight: 32)
                    }
                    .buttonStyle(.bordered).buttonBorderShape(.capsule).tint(Theme.accent)
                    .accessibilityLabel("Start \(DurationText.short(match.seconds)) timer")
                }
            }
        }
    }
}

struct RecipeNotesView: View {
    let detail: RecipeDetail
    @Environment(RecipeStore.self) private var store

    var body: some View {
        let notes = detail.notes.filter { !MarkdownBlocks.parse($0.text).isEmpty }
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Notes").font(Theme.headingFont).accessibilityAddTraits(.isHeader)
                ForEach(Array(notes.enumerated()), id: \.offset) { _, note in
                    VStack(alignment: .leading, spacing: 6) {
                        if !note.title.trimmingCharacters(in: .whitespaces).isEmpty { Text(note.title).font(.headline) }
                        MarkdownView(text: note.text)
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.accent.opacity(0.1), in: .rect(cornerRadius: 16))
                }
            }
            .recipeImages(store, recipeID: detail.id)
        }
    }
}

struct RecipeNutritionView: View {
    let facts: [RecipeDetail.NutritionFact]

    var body: some View {
        if !facts.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Nutrition").font(.headline)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), alignment: .leading)], alignment: .leading, spacing: 10) {
                    ForEach(Array(facts.enumerated()), id: \.offset) { _, fact in
                        VStack(alignment: .leading, spacing: 0) {
                            Text(fact.value).font(.subheadline.weight(.semibold))
                            Text(fact.localizedLabel).font(.caption).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(.fill.tertiary, in: .rect(cornerRadius: 16))
        }
    }
}
