import Foundation

nonisolated enum MarkdownBlock: Hashable, Sendable {
    case paragraph(String)
    case heading(String)
    case bullet(String)
    case numbered(Int, String)
    case quote(String)
}

/// Mealie text is user-written markdown with the occasional HTML fragment. Block structure is parsed here,
/// inline styling (bold, links) is left to AttributedString.
nonisolated enum MarkdownBlocks {
    static func parse(_ raw: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }
        for line in clean(raw).components(separatedBy: .newlines) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { flush(); continue }
            if t.allSatisfy({ "-*_".contains($0) }) && t.count >= 3 { flush(); continue }
            if let rest = strip(t, #"^#{1,6}\s+"#) { flush(); blocks.append(.heading(rest)) }
            else if let rest = strip(t, #"^[-*+•]\s+"#) { flush(); blocks.append(.bullet(rest)) }
            else if let m = t.firstMatch(of: /^(\d{1,3})[.)]\s+(.*)$/) { flush(); blocks.append(.numbered(Int(m.1) ?? 1, String(m.2))) }
            else if let rest = strip(t, #"^>\s?"#) { flush(); blocks.append(.quote(rest)) }
            else { paragraph.append(t) }
        }
        flush()
        return blocks
    }

    /// Plain text with markdown and HTML removed; for search-like matching and accessibility fallbacks.
    static func plain(_ raw: String) -> String {
        parse(raw).map { block -> String in
            switch block {
            case .paragraph(let s), .heading(let s), .bullet(let s), .quote(let s), .numbered(_, let s): s
            }
        }.joined(separator: "\n")
    }

    static func clean(_ raw: String) -> String {
        var s = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let rules: [(String, String)] = [
            (#"(?i)<br\s*/?>"#, "\n"), (#"(?i)</(p|div|h[1-6]|ul|ol)>"#, "\n\n"), (#"(?i)<li[^>]*>"#, "\n- "),
            (#"!\[([^\]]*)\]\([^)]*\)"#, "$1"),
            (#"</?[a-zA-Z][a-zA-Z0-9]*(\s[^>]*)?/?>"#, ""),
        ]
        for (pattern, template) in rules {
            s = s.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        for (entity, char) in [("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'")] {
            s = s.replacingOccurrences(of: entity, with: char)
        }
        return s
    }

    private static func strip(_ s: String, _ pattern: String) -> String? {
        guard let r = s.range(of: pattern, options: .regularExpression) else { return nil }
        return String(s[r.upperBound...])
    }
}
