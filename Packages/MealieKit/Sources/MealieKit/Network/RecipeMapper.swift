import Foundation

/// Server DTOs to the app's models. Pure and total: bad values degrade to nil/empty, never throw.
enum RecipeMapper {
    static func organizer(_ dto: OrganizerDTO) -> Organizer { Organizer(id: dto.id, name: dto.name, slug: dto.slug) }

    static func duration(text: String?, seconds: Int?) -> RecipeDuration? {
        let text = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let parsed = (seconds ?? 0) > 0 ? seconds : parseDuration(text)
        // Seconds alone are formatted at display time, in the language then in use.
        if text.isEmpty, (parsed ?? 0) <= 0 { return nil }
        return RecipeDuration(text: text, seconds: parsed)
    }

    /// "1 hour 15 minutes", "1 time 15 min", "PT1H15M", "45" (minutes).
    static func parseDuration(_ text: String) -> Int? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return nil }
        if let minutes = Double(text.replacingOccurrences(of: ",", with: ".")), minutes > 0 { return Int(minutes * 60) }
        if let iso = isoDuration(text) { return iso }
        let total = StepTimerParser.timers(in: text).reduce(0) { $0 + $1.seconds }
        return total > 0 ? total : nil
    }

    private static let isoPattern = try? NSRegularExpression(pattern: #"^P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+(?:\.\d+)?)S)?)?$"#, options: .caseInsensitive)

    static func isoDuration(_ text: String) -> Int? {
        let ns = text as NSString
        guard let m = isoPattern?.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let factors = [86_400.0, 3600, 60, 1]
        var total = 0.0
        for (i, f) in factors.enumerated() where m.range(at: i + 1).location != NSNotFound {
            total += (Double(ns.substring(with: m.range(at: i + 1))) ?? 0) * f
        }
        return total > 0 ? Int(total) : nil
    }

    static func yieldText(quantity: Double?, text: String?) -> String? {
        let text = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // Imported recipes often carry the amount in both fields: 4 and "4 servings".
        if text.first?.isNumber == true { return text }
        let number = (quantity ?? 0) > 0 ? IngredientFormatter.format(quantity ?? 0, fraction: true, locale: .current) : nil
        let joined = [number, text.isEmpty ? nil : text].compactMap { $0 }.joined(separator: " ")
        return joined.isEmpty ? nil : joined
    }

    /// `dateAdded` has no time of day, so recipes added on one day would sort arbitrarily; use the creation time for those.
    private static func added(_ dto: RecipeSummaryDTO) -> Date? {
        guard let day = dto.dateAdded, let created = dto.createdAt else { return dto.dateAdded ?? dto.createdAt }
        return abs(created.timeIntervalSince(day)) < 36 * 3600 ? created : day
    }

    static func summary(_ dto: RecipeSummaryDTO, isFavorite: Bool = false) -> RecipeSummary {
        RecipeSummary(
            id: dto.id, slug: dto.slug, name: dto.name, summary: dto.description, imageVersion: dto.image,
            totalTime: duration(text: dto.totalTime, seconds: dto.totalSeconds),
            servings: (dto.servings ?? 0) > 0 ? dto.servings : nil, rating: (dto.rating ?? 0) > 0 ? dto.rating : nil,
            categoryIDs: dto.categories.map(\.id), tagIDs: dto.tags.map(\.id), toolIDs: dto.tools.map(\.id),
            dateAdded: added(dto), updatedAt: dto.updatedAt, lastMade: dto.lastMade, isFavorite: isFavorite)
    }

    static func detail(_ dto: RecipeDetailDTO) -> RecipeDetail {
        let s = dto.summary
        var ingredients: [RecipeDetail.Ingredient] = []
        for item in dto.ingredients {
            var display = item.display.trimmingCharacters(in: .whitespacesAndNewlines)
            if display.isEmpty { display = item.referencedRecipeName ?? item.note }
            let unit = item.unit.flatMap { $0.name.isEmpty && ($0.abbreviation ?? "").isEmpty ? nil : $0 }.map {
                RecipeDetail.Ingredient.Unit(name: $0.name, pluralName: $0.pluralName, abbreviation: $0.abbreviation,
                                             useAbbreviation: $0.useAbbreviation, fraction: $0.fraction)
            }
            let food = item.food.flatMap { $0.name.isEmpty ? nil : $0 }.map { RecipeDetail.Ingredient.Food(name: $0.name, pluralName: $0.pluralName) }
            let title = item.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            ingredients.append(.init(id: item.referenceID ?? UUID(), sectionTitle: title.nonEmpty,
                                     quantity: (item.quantity ?? 0) > 0 ? item.quantity : nil, unit: unit, food: food,
                                     note: item.note, display: display))
        }
        var section: String?
        let steps = dto.steps.map { step -> RecipeDetail.Step in
            // Some recipes repeat the section title on every step in it.
            let title = step.title?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
            let startsSection = title != nil && title != section
            section = title ?? section
            return .init(id: step.id ?? UUID(), sectionTitle: startsSection ? title : nil,
                  heading: step.summary?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty, text: step.text, ingredientIDs: step.references)
        }
        return RecipeDetail(
            id: s.id, slug: s.slug, name: s.name, summary: s.description, imageVersion: s.image,
            servings: (s.servings ?? 0) > 0 ? s.servings : nil, yieldText: yieldText(quantity: s.yieldQuantity, text: s.yieldText),
            prepTime: duration(text: s.prepTime, seconds: s.prepSeconds), cookTime: duration(text: s.cookTime, seconds: s.cookSeconds),
            totalTime: duration(text: s.totalTime, seconds: s.totalSeconds), sourceURL: dto.sourceURL.nonEmpty.flatMap { URL(string: $0.trimmingCharacters(in: .whitespaces)) },
            categories: s.categories.map(organizer), tags: s.tags.map(organizer), tools: s.tools.map(organizer),
            ingredients: ingredients, steps: steps, notes: dto.notes.filter { !$0.title.isEmpty || !$0.text.isEmpty }.map { .init(title: $0.title, text: $0.text) },
            nutrition: dto.showNutrition ? nutrition(dto.nutrition) : [])
    }

    private static let nutritionFields: [(key: String, label: String, unit: String)] = [
        ("calories", "Calories", "kcal"), ("fatContent", "Fat", "g"), ("saturatedFatContent", "Saturated fat", "g"),
        ("unsaturatedFatContent", "Unsaturated fat", "g"), ("transFatContent", "Trans fat", "g"),
        ("carbohydrateContent", "Carbohydrates", "g"), ("sugarContent", "Sugar", "g"), ("fiberContent", "Fiber", "g"),
        ("proteinContent", "Protein", "g"), ("cholesterolContent", "Cholesterol", "mg"), ("sodiumContent", "Sodium", "mg"),
    ]

    static func nutrition(_ values: [String: String]) -> [RecipeDetail.NutritionFact] {
        nutritionFields.compactMap { field in
            guard let value = values[field.key] else { return nil }
            let bare = Double(value.replacingOccurrences(of: ",", with: ".")) != nil
            return .init(label: field.label, value: bare ? "\(value) \(field.unit)" : value)
        }
    }

    /// Searchable text for the detail, split by FTS column weight.
    static func searchText(_ detail: RecipeDetail) -> (taxonomy: String, ingredients: String, body: String) {
        let taxonomy = (detail.categories + detail.tags + detail.tools).map(\.name).joined(separator: " ")
        let ingredients = detail.ingredients.map { [$0.food?.name, $0.note, $0.display].compactMap { $0 }.joined(separator: " ") }.joined(separator: " ")
        // Without picture addresses and HTML, which would otherwise be found by searching for "img" or "api".
        func words(_ text: String) -> String { text.contains("<") || text.contains("![") ? MarkdownBlocks.plain(text) : text }
        let body = ([detail.summary] + detail.steps.map { [$0.heading, words($0.text)].compactMap { $0 }.joined(separator: " ") }
                    + detail.notes.map { $0.title + " " + words($0.text) }).joined(separator: " ")
        return (taxonomy, ingredients, body)
    }
}
