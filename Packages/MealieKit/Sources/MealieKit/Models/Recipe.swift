import Foundation

/// Everything a list, grid or filter needs. Held in memory for the whole library.
public struct RecipeSummary: Identifiable, Hashable, Sendable, Codable {
    public var id: UUID
    public var slug: String
    public var name: String
    public var summary: String
    /// Changes whenever the photo changes; nil when the recipe has no photo.
    public var imageVersion: String?
    public var totalTime: RecipeDuration?
    public var servings: Double?
    /// The user's own rating, else the average of everyone's.
    public var rating: Double?
    /// Whole stars, 1...5.
    public var userRating: Double?
    public var categoryIDs: [UUID]
    public var tagIDs: [UUID]
    public var toolIDs: [UUID]
    public var dateAdded: Date?
    public var updatedAt: Date?
    public var lastMade: Date?
    public var isFavorite: Bool

    public init(id: UUID, slug: String, name: String, summary: String = "", imageVersion: String? = nil,
                totalTime: RecipeDuration? = nil, servings: Double? = nil, rating: Double? = nil, userRating: Double? = nil,
                categoryIDs: [UUID] = [], tagIDs: [UUID] = [], toolIDs: [UUID] = [],
                dateAdded: Date? = nil, updatedAt: Date? = nil, lastMade: Date? = nil, isFavorite: Bool = false) {
        self.id = id; self.slug = slug; self.name = name; self.summary = summary
        self.imageVersion = imageVersion; self.totalTime = totalTime; self.servings = servings
        self.rating = rating; self.userRating = userRating; self.categoryIDs = categoryIDs; self.tagIDs = tagIDs; self.toolIDs = toolIDs
        self.dateAdded = dateAdded; self.updatedAt = updatedAt; self.lastMade = lastMade
        self.isFavorite = isFavorite
    }
}

/// Mealie stores durations as free text ("1 hour 15 minutes"); `seconds` is best effort.
public struct RecipeDuration: Hashable, Sendable, Codable {
    public var text: String
    public var seconds: Int?
    public init(text: String, seconds: Int? = nil) { self.text = text; self.seconds = seconds }

    /// Localized when `text` says no more than `seconds` does; otherwise `text` as written.
    public func displayText(locale: Locale = .current) -> String {
        guard let seconds, seconds > 0, isPlainDuration else { return text }
        return Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated).locale(locale))
    }

    private var isPlainDuration: Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty || Double(text.replacingOccurrences(of: ",", with: ".")) != nil || RecipeMapper.isoDuration(text) != nil { return true }
        let matches = StepTimerParser.timers(in: text)
        return matches.count == 1 && matches[0].range == text.startIndex..<text.endIndex
            && text.range(of: #"[\d¼½¾⅓⅔⅛]\s*(-|–|—|to|til)\s*[\d¼½¾⅓⅔⅛]"#, options: [.regularExpression, .caseInsensitive]) == nil
    }
}

public struct RecipeDetail: Identifiable, Hashable, Sendable, Codable {
    public var id: UUID
    public var slug: String
    public var name: String
    public var summary: String
    public var imageVersion: String?
    public var servings: Double?
    /// Free text such as "2 loaves".
    public var yieldText: String?
    public var prepTime: RecipeDuration?
    public var cookTime: RecipeDuration?
    public var totalTime: RecipeDuration?
    public var sourceURL: URL?
    public var categories: [Organizer]
    public var tags: [Organizer]
    public var tools: [Organizer]
    public var ingredients: [Ingredient]
    public var steps: [Step]
    public var notes: [Note]
    /// Ordered, only non-empty values. Empty if the recipe hides nutrition.
    public var nutrition: [NutritionFact]

    public init(id: UUID, slug: String, name: String, summary: String = "", imageVersion: String? = nil,
                servings: Double? = nil, yieldText: String? = nil, prepTime: RecipeDuration? = nil,
                cookTime: RecipeDuration? = nil, totalTime: RecipeDuration? = nil, sourceURL: URL? = nil,
                categories: [Organizer] = [], tags: [Organizer] = [], tools: [Organizer] = [],
                ingredients: [Ingredient] = [], steps: [Step] = [], notes: [Note] = [],
                nutrition: [NutritionFact] = []) {
        self.id = id; self.slug = slug; self.name = name; self.summary = summary
        self.imageVersion = imageVersion; self.servings = servings; self.yieldText = yieldText
        self.prepTime = prepTime; self.cookTime = cookTime; self.totalTime = totalTime
        self.sourceURL = sourceURL; self.categories = categories; self.tags = tags; self.tools = tools
        self.ingredients = ingredients; self.steps = steps; self.notes = notes; self.nutrition = nutrition
    }

    public struct Ingredient: Identifiable, Hashable, Sendable, Codable {
        public var id: UUID
        /// Non-nil when this ingredient starts a new section.
        public var sectionTitle: String?
        public var quantity: Double?
        public var unit: Unit?
        public var food: Food?
        public var note: String
        /// Server-rendered text at 1x scale; the only content for unparsed ingredients.
        public var display: String

        public init(id: UUID = UUID(), sectionTitle: String? = nil, quantity: Double? = nil, unit: Unit? = nil,
                    food: Food? = nil, note: String = "", display: String) {
            self.id = id; self.sectionTitle = sectionTitle; self.quantity = quantity; self.unit = unit
            self.food = food; self.note = note; self.display = display
        }

        public struct Unit: Hashable, Sendable, Codable {
            public var name: String
            public var pluralName: String?
            public var abbreviation: String?
            public var useAbbreviation: Bool
            /// Whether quantities render as fractions (cups) rather than decimals (grams).
            public var fraction: Bool
            public init(name: String, pluralName: String? = nil, abbreviation: String? = nil,
                        useAbbreviation: Bool = false, fraction: Bool = true) {
                self.name = name; self.pluralName = pluralName; self.abbreviation = abbreviation
                self.useAbbreviation = useAbbreviation; self.fraction = fraction
            }
        }

        public struct Food: Hashable, Sendable, Codable {
            public var name: String
            public var pluralName: String?
            public init(name: String, pluralName: String? = nil) { self.name = name; self.pluralName = pluralName }
        }
    }

    public struct Step: Identifiable, Hashable, Sendable, Codable {
        public var id: UUID
        /// Non-nil when this step starts a new section.
        public var sectionTitle: String?
        /// Optional short heading for the step itself.
        public var heading: String?
        /// Markdown.
        public var text: String
        public var ingredientIDs: [UUID]
        public init(id: UUID = UUID(), sectionTitle: String? = nil, heading: String? = nil, text: String,
                    ingredientIDs: [UUID] = []) {
            self.id = id; self.sectionTitle = sectionTitle; self.heading = heading; self.text = text
            self.ingredientIDs = ingredientIDs
        }
    }

    public struct Note: Hashable, Sendable, Codable {
        public var title: String
        /// Markdown.
        public var text: String
        public init(title: String, text: String) { self.title = title; self.text = text }
    }

    public struct NutritionFact: Hashable, Sendable, Codable {
        /// English; stored as is and doubles as the localization key.
        public var label: String
        public var value: String
        public init(label: String, value: String) { self.label = label; self.value = value }
        public var localizedLabel: String { String(localized: String.LocalizationValue(label), bundle: .module) }
    }
}

extension RecipeDetail {
    /// Addresses of the pictures in the steps and notes.
    var imageSources: [String] { (steps.map(\.text) + notes.map(\.text)).flatMap(MarkdownBlocks.imageSources) }
}

/// A category, tag or tool.
public struct Organizer: Identifiable, Hashable, Sendable, Codable {
    public var id: UUID
    public var name: String
    public var slug: String
    public init(id: UUID, name: String, slug: String) { self.id = id; self.name = name; self.slug = slug }
}

public struct Cookbook: Identifiable, Hashable, Sendable, Codable {
    public var id: UUID
    public var name: String
    public var slug: String
    public var summary: String
    public var recipeIDs: [UUID]
    public init(id: UUID, name: String, slug: String, summary: String = "", recipeIDs: [UUID] = []) {
        self.id = id; self.name = name; self.slug = slug; self.summary = summary; self.recipeIDs = recipeIDs
    }
}
