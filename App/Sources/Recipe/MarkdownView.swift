import MealieKit
import SwiftUI

/// Renders step and note text. `size` is the body point size (already scaled for Dynamic Type by the caller).
struct MarkdownView: View {
    let text: String
    var font: Font = .body
    var spacing: CGFloat = 10

    var body: some View {
        let blocks = MarkdownCache.blocks(for: text)
        VStack(alignment: .leading, spacing: spacing) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .paragraph(let s): Text(MarkdownCache.inline(s))
                case .heading(let s): Text(MarkdownCache.inline(s)).fontWeight(.semibold).padding(.top, 4)
                case .bullet(let s): marker("•", s)
                case .numbered(let n, let s): marker("\(n).", s)
                case .image(let source, let alt): StepImageView(source: source, alt: alt)
                case .quote(let s):
                    Text(MarkdownCache.inline(s)).italic().foregroundStyle(.secondary)
                        .padding(.leading, 12).overlay(alignment: .leading) { Capsule().fill(.tertiary).frame(width: 3) }
                }
            }
        }
        .font(font)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tint(Theme.accent)
    }

    private func marker(_ mark: String, _ s: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(mark).foregroundStyle(Theme.accent).fontWeight(.semibold)
            Text(MarkdownCache.inline(s))
        }
    }
}

@MainActor
enum MarkdownCache {
    private static var blockCache: [String: [MarkdownBlock]] = [:]
    private static var inlineCache: [String: AttributedString] = [:]

    static func blocks(for text: String) -> [MarkdownBlock] {
        if let hit = blockCache[text] { return hit }
        if blockCache.count > 400 { blockCache.removeAll() }
        let parsed = MarkdownBlocks.parse(text)
        blockCache[text] = parsed
        return parsed
    }

    static func inline(_ s: String) -> AttributedString {
        if let hit = inlineCache[s] { return hit }
        if inlineCache.count > 800 { inlineCache.removeAll() }
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let parsed = (try? AttributedString(markdown: s, options: options)) ?? AttributedString(s)
        inlineCache[s] = parsed
        return parsed
    }
}
