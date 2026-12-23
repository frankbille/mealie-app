import Foundation

public enum StepTimerParser {
    public struct Match: Hashable, Sendable {
        public var range: Range<String.Index>
        public var seconds: Int
        public var label: String
    }

    /// Durations mentioned in step text, English and Danish. "10-12 minutes" => lower bound (nothing burns), label shows the range.
    /// "1 hour and 15 minutes" is one match. "12 timer" is hours (Danish); "2 times" and "12 timers" are not durations.
    public static func timers(in text: String) -> [Match] {
        guard let term = termRegex else { return [] }
        let ns = text as NSString
        var terms: [(range: NSRange, seconds: Double, rank: Int)] = []
        for m in term.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            if m.range(at: 3).location != NSNotFound { // "en halv time", "half an hour"
                terms.append((m.range, 1800, 2)); continue
            }
            if m.range(at: 4).location != NSNotFound { // "halvanden time"
                terms.append((m.range, 5400, 2)); continue
            }
            guard m.range(at: 1).location != NSNotFound, let amount = number(from: ns.substring(with: m.range(at: 1))),
                  amount > 0 else { continue }
            let unit = ns.substring(with: m.range(at: 2)).lowercased()
            let (factor, rank) = unit.hasPrefix("h") || unit.hasPrefix("tim") ? (3600.0, 2) : (unit.hasPrefix("m") ? (60.0, 1) : (1.0, 0))
            terms.append((m.range, amount * factor, rank))
        }
        var merged: [(range: NSRange, seconds: Double, rank: Int)] = []
        for t in terms {
            if let last = merged.last, t.rank < last.rank,
               ns.substring(with: NSRange(location: last.range.upperBound, length: t.range.location - last.range.upperBound))
                   .range(of: #"^\s*(,|and|og|&)?\s*$"#, options: [.regularExpression, .caseInsensitive]) != nil {
                merged[merged.count - 1] = (NSUnionRange(last.range, t.range), last.seconds + t.seconds, t.rank)
            } else {
                merged.append(t)
            }
        }
        return merged.compactMap { m in
            guard let range = Range(m.range, in: text), m.seconds >= 1 else { return nil }
            return Match(range: range, seconds: Int(m.seconds.rounded()), label: String(text[range]))
        }
    }

    // Number: "1½", "1 1/2", "1/2", "½", "1,5". Lower bound of a range is group 1.
    private static let num = #"(?:\d+\s?[¼½¾⅓⅔⅛]|\d+\s+\d/\d|\d+/\d+|\d+(?:[.,]\d+)?|[¼½¾⅓⅔⅛])"#
    private static let unit = #"hours?|hrs?|h|timer|timen?|tim|minutes?|minutter|minut|mins?|seconds?|sekunder|sekund|secs?|sek"#
    private static let termRegex = try? NSRegularExpression(
        pattern: #"(?<![\p{L}\d/.,½¼¾⅓⅔⅛-])(?:("# + num + #")(?:\s?(?:-|–|—|to|til)\s?"# + num + #")?[ \x{00A0}]?(\#(unit))|((?:en\s+halv|half\s+an|a\s+half)\s+(?:time|hour))|(halvanden\s+time))(?![\p{L}\d])"#
            ,
        options: [.caseInsensitive])

    static func number(from text: String) -> Double? {
        let s = text.trimmingCharacters(in: .whitespaces)
        let vulgar: [Character: Double] = ["¼": 0.25, "½": 0.5, "¾": 0.75, "⅓": 1.0 / 3, "⅔": 2.0 / 3, "⅛": 0.125, "⅜": 0.375, "⅝": 0.625, "⅞": 0.875]
        if let last = s.last, let fraction = vulgar[last] {
            let head = s.dropLast().trimmingCharacters(in: .whitespaces)
            return head.isEmpty ? fraction : Double(head).map { $0 + fraction }
        }
        let parts = s.split(whereSeparator: { $0 == " " })
        func slash(_ p: Substring) -> Double? {
            let f = p.split(separator: "/")
            guard f.count == 2, let a = Double(f[0]), let b = Double(f[1]), b != 0 else { return nil }
            return a / b
        }
        if parts.count == 2, let whole = Double(parts[0]), let frac = slash(parts[1]) { return whole + frac }
        if parts.count == 1 {
            if s.contains("/") { return slash(parts[0]) }
            return Double(s.replacingOccurrences(of: ",", with: "."))
        }
        return nil
    }
}
