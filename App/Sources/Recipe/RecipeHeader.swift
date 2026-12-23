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

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(model.title.isEmpty ? " " : model.title)
                .font(Theme.titleFont).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let rating = model.summary?.rating, rating > 0 { Stars(rating: rating) }
            description
            facts
            tags
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
            ("Prep", clean(detail?.prepTime?.text)), ("Cook", clean(detail?.cookTime?.text)),
            ("Total", clean(detail?.totalTime?.text ?? model.summary?.totalTime?.text)),
            ("Makes", clean(detail?.yieldText) ?? model.baseServings.map { "\($0.formatted(.number.precision(.fractionLength(0...1)))) servings" }),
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

struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(width: bounds.width, subviews)
        for (subview, origin) in zip(subviews, result.origins) {
            subview.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }

    private func arrange(width: CGFloat, _ subviews: Subviews) -> (size: CGSize, origins: [CGPoint]) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.init(width: width, height: nil))
            if x > 0, x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing; rowHeight = max(rowHeight, size.height); maxX = max(maxX, x - spacing)
        }
        return (CGSize(width: maxX, height: y + rowHeight), origins)
    }
}
