import Foundation

public enum IngredientFormatter {
    /// Text for an ingredient at a scale. `quantity` ("1 ½ cups", "400 g") is nil when there is none; `name` is food + note or raw display text.
    public struct Parts: Hashable, Sendable {
        public var quantity: String?
        public var name: String
        public var note: String?
        public init(quantity: String? = nil, name: String, note: String? = nil) {
            self.quantity = quantity; self.name = name; self.note = note
        }
    }

    public static func parts(for ingredient: RecipeDetail.Ingredient, scale: Double, locale: Locale = .current) -> Parts {
        let scale = scale.isFinite && scale > 0 ? scale : 1
        let note = ingredient.note.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasQuantity = (ingredient.quantity ?? 0) > 0
        guard ingredient.food != nil || ingredient.unit != nil || hasQuantity else {
            return Parts(name: scaleLeadingNumber(in: stripHTML(ingredient.display), by: scale, locale: locale))
        }
        var quantityText: String?
        var plural = false
        if let quantity = ingredient.quantity, quantity > 0 {
            let scaled = quantity * scale
            plural = scaled > 1.0001
            quantityText = format(scaled, fraction: ingredient.unit?.fraction ?? true, locale: locale)
        }
        if let unit = ingredient.unit {
            var label = plural ? (unit.pluralName.nonEmpty ?? unit.name) : unit.name
            if unit.useAbbreviation, let abbreviation = unit.abbreviation.nonEmpty { label = abbreviation }
            if !label.isEmpty { quantityText = [quantityText, label].compactMap { $0 }.joined(separator: " ") }
        }
        // Mealie only pluralises the food when there is no unit ("3 garlic cloves", but "400 g rigatoni").
        let food = ingredient.food.map { plural && ingredient.unit == nil ? ($0.pluralName.nonEmpty ?? $0.name) : $0.name }
        if let food { return Parts(quantity: quantityText, name: food, note: note.isEmpty ? nil : note) }
        let name = note.isEmpty ? stripHTML(ingredient.display) : note
        return Parts(quantity: quantityText, name: name)
    }

    // MARK: Number formatting

    private static let fractions: [(Double, String)] = [
        (0.125, "⅛"), (0.25, "¼"), (1.0 / 3, "⅓"), (0.375, "⅜"), (0.5, "½"),
        (0.625, "⅝"), (2.0 / 3, "⅔"), (0.75, "¾"), (0.875, "⅞"),
    ]

    static func format(_ value: Double, fraction: Bool, locale: Locale) -> String {
        if fraction {
            let whole = value.rounded(.down)
            let rest = value - whole
            if rest < 0.02 { return wholeString(whole, locale) }
            if rest > 0.98 { return wholeString(whole + 1, locale) }
            if let match = fractions.min(by: { abs($0.0 - rest) < abs($1.0 - rest) }), abs(match.0 - rest) < 0.025 {
                return whole >= 1 ? "\(wholeString(whole, locale)) \(match.1)" : match.1
            }
        }
        let digits = value < 10 ? 2 : (value < 100 ? 1 : 0)
        return value.formatted(.number.locale(locale).precision(.fractionLength(0...digits)).grouping(.never))
    }

    private static func wholeString(_ value: Double, _ locale: Locale) -> String {
        value.formatted(.number.locale(locale).precision(.fractionLength(0)).grouping(.never))
    }

    // MARK: Free text

    static func stripHTML(_ text: String) -> String {
        guard text.contains("<") || text.contains("&") else { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        var result = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (entity, char) in [("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'")] {
            result = result.replacingOccurrences(of: entity, with: char)
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let leadingNumber = try? NSRegularExpression(
        pattern: #"^(\d+\s+\d/\d|\d+/\d+|\d+\s?[¼½¾⅓⅔⅛⅜⅝⅞]|[¼½¾⅓⅔⅛⅜⅝⅞]|\d+(?:[.,]\d+)?)(?![\d/.,]*\d)(?!\s?[-–/]\s?\d)(?!\s?(?:to|til)\s+\d)"#)

    /// "2 dl mælk" at 2x => "4 dl mælk". Leaves ranges and anything else ambiguous alone.
    static func scaleLeadingNumber(in text: String, by scale: Double, locale: Locale) -> String {
        guard scale != 1, let regex = leadingNumber else { return text }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              let value = StepTimerParser.number(from: ns.substring(with: match.range(at: 1))) else { return text }
        let rest = ns.substring(from: match.range.upperBound)
        let formatted = format(value * scale, fraction: true, locale: locale)
        return formatted + rest
    }
}

extension Optional where Wrapped == String {
    var nonEmpty: String? {
        guard let self, !self.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return self
    }
}

extension String {
    var nonEmpty: String? { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : self }
}
