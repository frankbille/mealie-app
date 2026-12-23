import MealieKit
import SwiftUI

struct RecipeStepsView: View {
    let model: RecipeModel
    @Environment(TimerCenter.self) private var timers
    @Environment(RecipeStore.self) private var store
    @Environment(CookingCoordinator.self) private var coordinator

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
        let stepTimers = index < model.stepTimers.count ? model.stepTimers[index] : []
        if !stepTimers.isEmpty, let detail = model.detail {
            FlowLayout(spacing: 8) {
                ForEach(stepTimers, id: \.seconds) { step in
                    let running = timers.running(recipe: detail.id, step: index, seconds: step.seconds)
                    let duration = DurationText.short(step.seconds)
                    Button {
                        // A second tap goes to the timer rather than starting its twin.
                        if running != nil { coordinator.cook(detail.id, scale: model.scale, page: index + 1) }
                        else {
                            timers.start(recipeID: detail.id, recipeName: detail.name, stepIndex: index,
                                         name: step.name, seconds: step.seconds)
                        }
                    } label: {
                        Label(duration, systemImage: running == nil ? "timer" : "timer.circle.fill").frame(minHeight: 32)
                    }
                    .buttonStyle(.bordered).buttonBorderShape(.capsule).tint(Theme.accent)
                    .accessibilityLabel(running == nil ? "Start \(duration) timer" : "\(duration) timer running")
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
