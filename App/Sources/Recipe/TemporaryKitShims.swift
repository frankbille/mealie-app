import Foundation
import MealieKit

// Temporary stand-ins for the MealieKit helpers; deleted on merge.
public enum IngredientFormatter {
    public struct Parts: Hashable, Sendable { public var quantity: String?; public var name: String; public var note: String? }

    public static func parts(for ingredient: RecipeDetail.Ingredient, scale: Double, locale: Locale = .current) -> Parts {
        let note = ingredient.note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let base = ingredient.quantity, base > 0 else {
            if let food = ingredient.food { return Parts(quantity: nil, name: food.name, note: note.isEmpty ? nil : note) }
            return Parts(quantity: nil, name: ingredient.display, note: nil)
        }
        let value = base * scale
        let unit = ingredient.unit
        var quantity = number(value, fraction: unit?.fraction ?? true)
        if let unit {
            let text = unit.useAbbreviation && !(unit.abbreviation ?? "").isEmpty ? unit.abbreviation!
                : (abs(value - 1) < 0.01 ? unit.name : unit.pluralName ?? unit.name)
            quantity += unit.useAbbreviation ? " \(text)" : " \(text)"
        }
        let plural = abs(value - 1) >= 0.01
        let name = ingredient.food.map { plural ? ($0.pluralName ?? $0.name) : $0.name } ?? ingredient.display
        return Parts(quantity: quantity, name: name, note: note.isEmpty ? nil : note)
    }

    private static func number(_ v: Double, fraction: Bool) -> String {
        if !fraction { return v >= 10 ? String(Int(v.rounded())) : String(format: "%g", (v * 10).rounded() / 10) }
        let glyphs: [(Double, String)] = [(0, ""), (0.125, "⅛"), (0.25, "¼"), (1.0 / 3, "⅓"), (0.375, "⅜"), (0.5, "½"),
                                          (0.625, "⅝"), (2.0 / 3, "⅔"), (0.75, "¾"), (0.875, "⅞"), (1, "")]
        let whole = v.rounded(.down), frac = v - whole
        let best = glyphs.min { abs($0.0 - frac) < abs($1.0 - frac) }!
        guard abs(best.0 - frac) < 0.04 else { return String(format: "%.1f", v) }
        let w = Int(whole) + (best.0 == 1 ? 1 : 0)
        return [w > 0 || best.1.isEmpty ? String(w) : nil, best.1.isEmpty ? nil : best.1].compactMap { $0 }.joined(separator: " ")
    }
}

public enum StepTimerParser {
    public struct Match: Hashable, Sendable { public var range: Range<String.Index>; public var seconds: Int; public var label: String }

    public static func timers(in text: String) -> [Match] {
        let pattern = #"(\d+(?:[.,]\d+)?)(?:\s*(?:-|–|to)\s*(\d+(?:[.,]\d+)?))?\s*(hours?|hrs?|minutes?|mins?|minutter|timer|time|seconds?|secs?|sekunder)\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            guard let range = Range(m.range, in: text) else { return nil }
            let numbers = [1, 2].compactMap { i -> Double? in
                m.range(at: i).location == NSNotFound ? nil : Double(ns.substring(with: m.range(at: i)).replacingOccurrences(of: ",", with: "."))
            }
            guard let value = numbers.last else { return nil }
            let unit = ns.substring(with: m.range(at: 3)).lowercased()
            let factor: Double = unit.hasPrefix("h") || unit.hasPrefix("tim") ? 3600 : unit.hasPrefix("s") ? 1 : 60
            let seconds = Int(value * factor)
            return seconds > 0 ? Match(range: range, seconds: seconds, label: String(text[range])) : nil
        }
    }
}
