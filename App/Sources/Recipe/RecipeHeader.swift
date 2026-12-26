import MealieKit
import SwiftUI

struct RecipeHero: View {
    let id: UUID
    let version: String?
    let height: CGFloat

    var body: some View {
        RecipeImage(id: id, version: version, size: .full)
            .frame(height: height)
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [.clear, .black.opacity(0.25)], startPoint: .top, endPoint: .bottom).frame(height: 90)
            }
            .accessibilityHidden(true)
    }
}

struct RecipeHeader: View {
    let model: RecipeModel
    let recipeID: UUID
    @Environment(RecipeStore.self) private var store
    @State private var showFeedback = false

    var body: some View {
        // Live from the store: rating and "last made" change while the page is open.
        let summary = store.summary(for: recipeID)
        let entry = store.madeEntry(for: recipeID)
        VStack(alignment: .leading, spacing: 14) {
            Text(model.title.isEmpty ? " " : model.title)
                .font(Theme.titleFont).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let rating = summary?.rating, rating > 0 { Stars(rating: rating) }
            if let lastMade = summary?.lastMade { made(lastMade, canChange: entry != nil) }
            description
            facts
            tags
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.snappy, value: summary?.lastMade)
        .animation(.snappy, value: entry == nil)
        // Not on the button, which goes away when the sheet's "Undo" is used.
        .sheet(isPresented: $showFeedback) { MadeFeedbackSheet(store: store, recipeID: recipeID) }
    }

    /// While the cooking can still be changed, the way back to the feedback: people often eat first.
    private func made(_ date: Date, canChange: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                if Calendar.current.isDateInToday(date) { Text("Last made today") }
                else if Calendar.current.isDateInYesterday(date) { Text("Last made yesterday") }
                else { Text("Last made \(date.formatted(date: .abbreviated, time: .omitted))") }
            } icon: {
                Image(systemName: "frying.pan").foregroundStyle(Theme.accent)
            }
            .font(.subheadline).foregroundStyle(.secondary)
            if canChange {
                Button { showFeedback = true } label: {
                    Text("How did it turn out?").font(.subheadline.weight(.semibold)).frame(minHeight: 32)
                }
                .buttonStyle(.glass).buttonBorderShape(.capsule)
            }
        }
    }

    @ViewBuilder private var description: some View {
        let text = MarkdownBlocks.plain(model.detail?.summary ?? model.summary?.summary ?? "")
        if !text.isEmpty {
            @Bindable var model = model
            let long = text.count > 220
            VStack(alignment: .leading, spacing: 4) {
                Text(text).font(.body).foregroundStyle(.secondary)
                    .lineLimit(long && !model.descriptionExpanded ? 4 : nil)
                if long {
                    Button(model.descriptionExpanded ? "Less" : "More") {
                        withAnimation(.snappy) { model.descriptionExpanded.toggle() }
                    }
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44, alignment: .leading)
                }
            }
        }
    }

    @ViewBuilder private var facts: some View {
        let detail = model.detail
        let times: [(LocalizedStringKey, String?)] = [
            ("Prep", clean(detail?.prepTime?.displayText())), ("Cook", clean(detail?.cookTime?.displayText())),
            ("Total", clean((detail?.totalTime ?? model.summary?.totalTime)?.displayText())),
            ("Makes", clean(detail?.yieldText) ?? model.baseServings.map(servingsText)),
        ]
        let present = times.compactMap { label, value in value.map { (label, $0) } }
        if !present.isEmpty {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 12, alignment: .leading)], alignment: .leading, spacing: 12) {
                ForEach(Array(present.enumerated()), id: \.offset) { _, fact in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(fact.0).font(.caption.weight(.semibold)).textCase(.uppercase).foregroundStyle(.secondary)
                        Text(fact.1).font(.headline).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(16)
            .background(.fill.tertiary, in: .rect(cornerRadius: Theme.cardRadius))
        }
    }

    @ViewBuilder private var tags: some View {
        let organizers = ((model.detail?.categories ?? []) + (model.detail?.tags ?? []))
        if !organizers.isEmpty {
            FlowLayout(spacing: 8) {
                ForEach(organizers) { organizer in
                    Text(organizer.name).font(.subheadline)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Theme.accent.opacity(0.14), in: .capsule)
                }
            }
        }
    }

    private func servingsText(_ servings: Double) -> String {
        let count = servings.formatted(.number.precision(.fractionLength(0...1)))
        return count == "1" ? String(localized: "1 serving") : String(localized: "\(count) servings")
    }

    private func clean(_ s: String?) -> String? {
        guard let s = s?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        return s
    }
}

struct Stars: View {
    let rating: Double
    var body: some View {
        HStack(spacing: 2) {
            ForEach(1...5, id: \.self) { index in
                Image(systemName: rating >= Double(index) - 0.25 ? "star.fill" : rating >= Double(index) - 0.75 ? "star.leadinghalf.filled" : "star")
            }
        }
        .foregroundStyle(Theme.accent).font(.subheadline)
        .accessibilityElement().accessibilityLabel("Rated \(rating.formatted(.number.precision(.fractionLength(0...1)))) out of 5")
    }
}
