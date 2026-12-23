import Foundation

public enum MarkdownBlock: Hashable, Sendable {
    case paragraph(String)
    case heading(String)
    case bullet(String)
    case numbered(Int, String)
    case quote(String)
    /// `source` is the address exactly as written; `RecipeImageStore` decides where it is loaded from.
    case image(source: String, alt: String)
}

/// Mealie text is user-written markdown with the occasional HTML fragment. Block structure is parsed here,
/// inline styling (bold, links) is left to AttributedString.
public enum MarkdownBlocks {
    public static func parse(_ raw: String) -> [MarkdownBlock] {
        let (text, images) = extractImages(raw)
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }
        func add(_ t: String) {
            if t.isEmpty { flush(); return }
            if t.allSatisfy({ "-*_".contains($0) }) && t.count >= 3 { flush(); return }
            if let rest = strip(t, #"^#{1,6}\s+"#) { flush(); blocks.append(.heading(rest)) }
            else if let rest = strip(t, #"^[-*+•]\s+"#) { flush(); blocks.append(.bullet(rest)) }
            else if let m = t.firstMatch(of: /^(\d{1,3})[.)]\s+(.*)$/) { flush(); blocks.append(.numbered(Int(m.1) ?? 1, String(m.2))) }
            else if let rest = strip(t, #"^>\s?"#) { flush(); blocks.append(.quote(rest)) }
            else { paragraph.append(t) }
        }
        for line in clean(text, keepingMarkers: true).components(separatedBy: .newlines) {
            // Markers split a line into text, image number, text, image number, …
            let parts = line.components(separatedBy: marker)
            if parts.count == 1 { add(line.trimmingCharacters(in: .whitespaces)); continue }
            for (position, part) in parts.enumerated() {
                if position % 2 == 1 {
                    flush()
                    if let number = Int(part), images.indices.contains(number) { blocks.append(.image(source: images[number].source, alt: images[number].alt)) }
                } else {
                    // What is left of a list item or heading that only held the picture ("- ") is dropped.
                    let trimmed = part.trimmingCharacters(in: .whitespaces)
                    if !trimmed.isEmpty, trimmed.range(of: #"^([-*+•>]|#{1,6}|\d{1,3}[.)])$"#, options: .regularExpression) == nil { add(trimmed) }
                }
            }
        }
        flush()
        return blocks
    }

    /// Text without images, HTML or link addresses; for matching and accessibility fallbacks.
    public static func plain(_ raw: String) -> String {
        parse(raw).compactMap { block -> String? in
            switch block {
            case .paragraph(let s), .heading(let s), .bullet(let s), .quote(let s), .numbered(_, let s):
                s.replacingOccurrences(of: #"\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
            case .image: nil
            }
        }.joined(separator: "\n")
    }

    /// The addresses of all images in the text, in order.
    public static func imageSources(_ raw: String) -> [String] {
        guard mayContainImages(raw) else { return [] }
        return extractImages(raw).images.map(\.source)
    }

    /// Markdown with HTML and images removed.
    public static func clean(_ raw: String) -> String {
        clean(extractImages(raw).text, keepingMarkers: false)
    }

    // MARK: Images

    private static let marker = "\u{E000}"

    private static func mayContainImages(_ raw: String) -> Bool {
        raw.contains("![") || raw.range(of: "<img", options: .caseInsensitive) != nil
    }

    private static let htmlImage = #"(?i)<img\b(?:[^>"']|"[^"]*"|'[^']*')*>"#
    /// `![alt](url "title")`, optionally wrapped in a link.
    private static let markdownImage = #"\[?!\[([^\]]*)\]\(\s*<?((?:[^()\s>]|\([^()\s]*\))+)>?(?:\s+(?:"[^"]*"|'[^']*'))?\s*\)(?:\]\([^)]*\))?"#
    private static let imagePattern = try? NSRegularExpression(pattern: "\(htmlImage)|\(markdownImage)")
    private static let attributePattern = try? NSRegularExpression(
        pattern: #"(?i)(?<=\s)(src|alt)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))"#)

    /// Replaces every image with `marker number marker`.
    private static func extractImages(_ raw: String) -> (text: String, images: [(source: String, alt: String)]) {
        let raw = raw.replacingOccurrences(of: marker, with: "")
        guard mayContainImages(raw), let imagePattern else { return (raw, []) }
        let ns = raw as NSString
        var text = "", images: [(source: String, alt: String)] = [], end = 0
        for match in imagePattern.matches(in: raw, range: NSRange(location: 0, length: ns.length)) {
            text += ns.substring(with: NSRange(location: end, length: match.range.location - end))
            end = match.range.location + match.range.length
            func group(_ i: Int) -> String? { match.range(at: i).location == NSNotFound ? nil : ns.substring(with: match.range(at: i)) }
            var source = group(2) ?? "", alt = group(1) ?? ""
            if group(2) == nil {
                let tag = ns.substring(with: match.range) as NSString
                for attribute in attributePattern?.matches(in: tag as String, range: NSRange(location: 0, length: tag.length)) ?? [] {
                    let value = (2...4).map { attribute.range(at: $0) }.first { $0.location != NSNotFound }.map(tag.substring(with:)) ?? ""
                    if tag.substring(with: attribute.range(at: 1)).lowercased() == "src" { source = value } else { alt = value }
                }
            }
            source = decodeEntities(source).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !source.isEmpty else { continue }
            text += "\(marker)\(images.count)\(marker)"
            images.append((source, decodeEntities(alt).trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        text += ns.substring(from: end)
        return (text, images)
    }

    // MARK: Helpers

    private static func clean(_ text: String, keepingMarkers: Bool) -> String {
        var s = text.replacingOccurrences(of: "\r\n", with: "\n")
        if !keepingMarkers { s = s.replacingOccurrences(of: "\(marker)\\d+\(marker)", with: " ", options: .regularExpression) }
        let rules: [(String, String)] = [
            (#"(?i)<br\s*/?>"#, "\n"), (#"(?i)</(p|div|h[1-6]|ul|ol)>"#, "\n\n"), (#"(?i)<li[^>]*>"#, "\n- "),
            (#"</?[a-zA-Z][a-zA-Z0-9]*(\s[^>]*)?/?>"#, ""),
        ]
        for (pattern, template) in rules {
            s = s.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return decodeEntities(s)
    }

    private static func decodeEntities(_ text: String) -> String {
        var s = text
        for (entity, char) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")] {
            s = s.replacingOccurrences(of: entity, with: char)
        }
        return s
    }

    private static func strip(_ s: String, _ pattern: String) -> String? {
        guard let r = s.range(of: pattern, options: .regularExpression) else { return nil }
        return String(s[r.upperBound...])
    }
}
