import MealieKit
import SwiftUI

private let pageWidth: CGFloat = 820

struct StepPage: View {
    let session: CookingSession
    let index: Int
    let fontSize: CGFloat
    /// Passed explicitly: page-style TabView hosts pages outside the normal environment chain.
    let timers: TimerCenter
    /// Optional for the same reason: the step's text must show even without it.
    @Environment(RecipeStore.self) private var store: RecipeStore?

    var body: some View {
        let step = session.detail.steps[index]
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if let heading = step.heading?.trimmingCharacters(in: .whitespacesAndNewlines), !heading.isEmpty {
                    Text(heading).font(.system(size: fontSize * 0.8, weight: .semibold, design: .serif)).foregroundStyle(Theme.accent)
                }
                if MarkdownBlocks.parse(step.text).isEmpty {
                    Text("This step has no text.").foregroundStyle(.secondary).font(.system(size: fontSize))
                } else {
                    MarkdownView(text: step.text, font: .system(size: fontSize), spacing: fontSize * 0.5)
                        .lineSpacing(fontSize * 0.2)
                        .recipeImages(store, recipeID: session.detail.id, maxHeight: 340)
                }
                timerButtons
                stepIngredients
            }
            .frame(maxWidth: pageWidth, alignment: .leading)
            .padding(.horizontal, 24).padding(.vertical, 20)
            .frame(maxWidth: .infinity)
        }
        .accessibilityLabel("Step \(index + 1)")
    }

    private var timerButtons: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(session.stepTimers[index], id: \.seconds) { step in
                if let timer = timers.running(recipe: session.detail.id, step: index, seconds: step.seconds) {
                    RunningTimerRow(timer: timer, timers: timers)
                } else {
                    Button {
                        timers.start(recipeID: session.detail.id, recipeName: session.detail.name, stepIndex: index,
                                     name: step.name, seconds: step.seconds)
                    } label: {
                        Label("Start \(DurationText.short(step.seconds)) timer", systemImage: "timer")
                            .font(.title3.weight(.semibold)).frame(minHeight: 56).padding(.horizontal, 8)
                    }
                    .buttonStyle(.glass).buttonBorderShape(.capsule).tint(Theme.accent)
                }
            }
        }
    }

    @ViewBuilder private var stepIngredients: some View {
        let items = session.ingredients(forStep: index)
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("For this step").font(.subheadline.weight(.semibold)).textCase(.uppercase).foregroundStyle(.secondary)
                    .padding(.bottom, 4).accessibilityAddTraits(.isHeader)
                ForEach(items) { ingredient in
                    CheckableIngredientRow(ingredient: ingredient, scale: session.scale, isChecked: session.isChecked(ingredient.id), minHeight: 52) {
                        session.toggle(ingredient.id)
                    }
                    .font(.system(size: max(20, fontSize * 0.72)))
                }
            }
            .padding(20).frame(maxWidth: .infinity, alignment: .leading)
            .background(.fill.tertiary, in: .rect(cornerRadius: Theme.cardRadius))
        }
    }
}

struct GatherPage: View {
    let session: CookingSession
    let fontSize: CGFloat

    var body: some View {
        let sections = IngredientSection.group(session.detail.ingredients)
        let ready = session.detail.ingredients.filter { session.isChecked($0.id) }.count
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Gather your ingredients").font(.system(size: fontSize * 1.1, weight: .bold, design: .serif))
                Text(subtitle(ready: ready)).font(.title3).foregroundStyle(.secondary).padding(.bottom, 8)
                ForEach(sections) { section in
                    if let title = section.title { Text(title).font(.title3.weight(.semibold)).padding(.top, 12) }
                    ForEach(section.ingredients) { ingredient in
                        CheckableIngredientRow(ingredient: ingredient, scale: session.scale, isChecked: session.isChecked(ingredient.id), minHeight: 52) {
                            session.toggle(ingredient.id)
                        }
                        .font(.system(size: max(20, fontSize * 0.62)))
                        Divider()
                    }
                }
            }
            .frame(maxWidth: pageWidth, alignment: .leading)
            .padding(.horizontal, 24).padding(.vertical, 20)
            .frame(maxWidth: .infinity)
        }
    }

    private func subtitle(ready: Int) -> String {
        var parts: [String] = []
        if let servings = session.detail.servings, servings > 0 {
            let count = (servings * session.scale).formatted(.number.precision(.fractionLength(0...1)))
            parts.append(count == "1" ? String(localized: "For 1 serving") : String(localized: "For \(count) servings"))
        }
        parts.append(String(localized: "\(ready) of \(session.detail.ingredients.count) ready"))
        return parts.joined(separator: " · ")
    }
}

struct DonePage: View {
    let session: CookingSession
    /// Passed explicitly, like `StepPage.timers`.
    let store: RecipeStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var height
    @State private var appeared = false

    var body: some View {
        // Centered while it fits, scrolling when it doesn't (landscape, large text).
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: height == .compact ? 16 : 32) {
                    VStack(spacing: height == .compact ? 8 : 18) {
                        Image(systemName: "checkmark.seal.fill").font(.system(size: height == .compact ? 48 : 96))
                            .foregroundStyle(Theme.accent).symbolEffect(.bounce, value: reduceMotion ? false : appeared)
                            .accessibilityHidden(true)
                        Text("Enjoy your meal!").font(.system(.largeTitle, design: .serif, weight: .bold))
                            .accessibilityAddTraits(.isHeader)
                        Text(session.detail.name).font(.title3).foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.center)
                    MadeFeedback(store: store, recipeID: session.detail.id)
                }
                .frame(maxWidth: 520)
                .padding(.horizontal, 24).padding(.vertical, height == .compact ? 8 : 20)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .onAppear { appeared = true }
    }
}

/// The complete ingredient list: a sheet on iPhone, a permanent side panel on wide iPad.
struct CookingIngredientsPanel: View {
    let session: CookingSession
    let highlight: Set<UUID>
    var onClose: (() -> Void)?

    var body: some View {
        let sections = IngredientSection.group(session.detail.ingredients)
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Ingredients").font(Theme.headingFont)
                    Spacer()
                    if let onClose { Button("Done", action: onClose).buttonStyle(.glassProminent).tint(Theme.accent) }
                }
                .padding(.bottom, 8)
                ForEach(sections) { section in
                    if let title = section.title { Text(title).font(.headline).padding(.top, 10) }
                    ForEach(section.ingredients) { ingredient in
                        CheckableIngredientRow(ingredient: ingredient, scale: session.scale, isChecked: session.isChecked(ingredient.id)) {
                            session.toggle(ingredient.id)
                        }
                        .padding(.horizontal, 8)
                        .background(highlight.contains(ingredient.id) ? Theme.accent.opacity(0.15) : .clear, in: .rect(cornerRadius: 10))
                    }
                }
            }
            .padding(20)
        }
        .background(.background.secondary)
    }
}
