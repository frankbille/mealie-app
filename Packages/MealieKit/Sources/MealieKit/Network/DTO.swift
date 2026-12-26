import Foundation

/// Server payloads, decoded leniently: only identity fields are required, everything else may be missing or null.
struct PageDTO<T: Decodable>: Decodable {
    var items: [T]
    /// Elements the server sent, including any we could not decode.
    var rawCount = 0
    var total: Int?
    var totalPages: Int?
    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        if let array: [Lossy<T>] = c.get("items") { items = array.compactMap(\.value); rawCount = array.count } else { throw MealieError.badResponse }
        total = c.int("total")
        totalPages = c.int("total_pages", "totalPages")
    }
}

struct OrganizerDTO: Decodable {
    var id: UUID, name: String, slug: String
    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        guard let id = c.uuid("id") else { throw MealieError.badResponse }
        let name = c.string("name") ?? ""
        self.id = id; self.name = name; slug = c.string("slug") ?? name.lowercased()
    }
}

struct RecipeSummaryDTO: Decodable {
    var id: UUID, slug: String, name: String
    var description: String
    var image: String?
    var servings: Double?, yieldQuantity: Double?, yieldText: String?
    var totalTime: String?, prepTime: String?, cookTime: String?
    var totalSeconds: Int?, prepSeconds: Int?, cookSeconds: Int?
    var rating: Double?
    var categories: [OrganizerDTO], tags: [OrganizerDTO], tools: [OrganizerDTO]
    var dateAdded: Date?, createdAt: Date?, updatedAt: Date?, lastMade: Date?

    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        guard let id = c.uuid("id") else { throw MealieError.badResponse }
        self.id = id
        name = c.string("name") ?? ""
        slug = c.string("slug").nonEmpty ?? id.uuidString.lowercased()
        description = c.string("description") ?? ""
        image = c.string("image").nonEmpty
        servings = c.double("recipeServings", "recipe_servings")
        yieldQuantity = c.double("recipeYieldQuantity", "recipe_yield_quantity")
        yieldText = c.string("recipeYield", "recipe_yield")
        totalTime = c.string("totalTime", "total_time"); prepTime = c.string("prepTime", "prep_time")
        cookTime = c.string("performTime", "perform_time", "cookTime")
        totalSeconds = c.int("totalTimeSeconds", "total_time_seconds"); prepSeconds = c.int("prepTimeSeconds", "prep_time_seconds")
        cookSeconds = c.int("performTimeSeconds", "perform_time_seconds")
        rating = c.double("rating")
        categories = c.list("recipeCategory", "recipe_category"); tags = c.list("tags"); tools = c.list("tools")
        dateAdded = c.date("dateAdded", "date_added")
        createdAt = c.date("createdAt", "created_at")
        updatedAt = c.date("updatedAt", "updated_at", "dateUpdated", "date_updated")
        lastMade = c.date("lastMade", "last_made")
    }
}

struct IngredientDTO: Decodable {
    struct Unit: Decodable {
        var name: String, pluralName: String?, abbreviation: String?, pluralAbbreviation: String?, useAbbreviation: Bool, fraction: Bool
        init(from decoder: Decoder) throws {
            let c = try decoder.fields()
            name = c.string("name") ?? ""; pluralName = c.string("pluralName", "plural_name")
            abbreviation = c.string("abbreviation"); pluralAbbreviation = c.string("pluralAbbreviation", "plural_abbreviation")
            useAbbreviation = c.bool("useAbbreviation", "use_abbreviation") ?? false; fraction = c.bool("fraction") ?? true
        }
    }
    struct Food: Decodable {
        var name: String, pluralName: String?
        init(from decoder: Decoder) throws {
            let c = try decoder.fields()
            name = c.string("name") ?? ""; pluralName = c.string("pluralName", "plural_name")
        }
    }
    var quantity: Double?, unit: Unit?, food: Food?, note: String, display: String, title: String?
    var referenceID: UUID?, referencedRecipeName: String?
    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        quantity = c.double("quantity"); unit = c.get("unit"); food = c.get("food")
        note = c.string("note") ?? ""; display = c.string("display") ?? ""; title = c.string("title")
        referenceID = c.uuid("referenceId", "reference_id")
        referencedRecipeName = (c.get("referencedRecipe", "referenced_recipe") as RecipeNameDTO?)?.name
    }
    struct RecipeNameDTO: Decodable {
        var name: String?
        init(from decoder: Decoder) throws { name = try decoder.fields().string("name") }
    }
}

struct StepDTO: Decodable {
    var id: UUID?, title: String?, summary: String?, text: String, references: [UUID]
    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        id = c.uuid("id"); title = c.string("title"); summary = c.string("summary"); text = c.string("text") ?? ""
        references = (c.list("ingredientReferences", "ingredient_references") as [ReferenceDTO]).compactMap(\.id)
    }
    struct ReferenceDTO: Decodable {
        var id: UUID?
        init(from decoder: Decoder) throws { id = try decoder.fields().uuid("referenceId", "reference_id") }
    }
}

struct NoteDTO: Decodable {
    var title: String, text: String
    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        title = c.string("title") ?? ""; text = c.string("text") ?? ""
    }
}

struct RecipeDetailDTO: Decodable {
    var summary: RecipeSummaryDTO
    var sourceURL: String?
    var ingredients: [IngredientDTO], steps: [StepDTO], notes: [NoteDTO]
    var nutrition: [String: String]
    var showNutrition: Bool

    init(from decoder: Decoder) throws {
        summary = try RecipeSummaryDTO(from: decoder)
        let c = try decoder.fields()
        sourceURL = c.string("orgURL", "org_url")
        ingredients = c.list("recipeIngredient", "recipe_ingredient")
        steps = c.list("recipeInstructions", "recipe_instructions")
        notes = c.list("notes")
        var facts: [String: String] = [:]
        if let n = try? c.nestedContainer(keyedBy: AnyKey.self, forKey: AnyKey("nutrition")) {
            for key in n.allKeys { if let s = n.string(key.stringValue)?.trimmingCharacters(in: .whitespaces), !s.isEmpty { facts[key.stringValue] = s } }
        }
        nutrition = facts
        let settings = try? c.nestedContainer(keyedBy: AnyKey.self, forKey: AnyKey("settings"))
        showNutrition = settings?.bool("showNutrition", "show_nutrition") ?? false
    }
}

struct CookbookDTO: Decodable {
    var id: UUID, name: String, slug: String, summary: String, position: Int
    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        guard let id = c.uuid("id") else { throw MealieError.badResponse }
        self.id = id; name = c.string("name") ?? ""; slug = c.string("slug") ?? ""
        summary = c.string("description") ?? ""; position = c.int("position") ?? 0
    }
}

struct UserDTO: Decodable {
    var id: UUID, username: String, fullName: String, groupSlug: String?
    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        guard let id = c.uuid("id") else { throw MealieError.badResponse }
        self.id = id
        username = c.string("username") ?? c.string("email") ?? ""
        fullName = c.string("fullName", "full_name") ?? ""
        groupSlug = c.string("groupSlug", "group_slug")
    }
}

/// v3 returns `ratings` (with `isFavorite`); older servers return `favorites` as recipes.
struct FavoritesDTO: Decodable {
    var favorites: Set<UUID> = []
    var ratings: [UUID: Double] = [:]
    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        struct Rating: Decodable {
            var recipeID: UUID?, rating: Double?, isFavorite: Bool
            init(from decoder: Decoder) throws {
                let c = try decoder.fields()
                recipeID = c.uuid("recipeId", "recipe_id"); rating = c.double("rating"); isFavorite = c.bool("isFavorite", "is_favorite") ?? false
            }
        }
        struct Recipe: Decodable {
            var id: UUID?
            init(from decoder: Decoder) throws { id = try decoder.fields().uuid("id") }
        }
        let ratings: [Rating] = c.list("ratings")
        let legacy: [Recipe] = c.list("favorites")
        for r in ratings {
            guard let id = r.recipeID else { continue }
            if r.isFavorite { favorites.insert(id) }
            if let value = r.rating, value > 0 { self.ratings[id] = value }
        }
        for r in legacy { if let id = r.id { favorites.insert(id) } }
    }
}

/// What the household knows about a recipe.
struct HouseholdRecipeDTO: Decodable {
    var lastMade: Date?
    init(from decoder: Decoder) throws { lastMade = try decoder.fields().date("lastMade", "last_made") }
}

struct TimelineEventDTO: Decodable {
    var id: UUID, userID: UUID?, message: String
    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        guard let id = c.uuid("id") else { throw MealieError.badResponse }
        self.id = id
        userID = c.uuid("userId", "user_id")
        message = c.string("eventMessage", "event_message") ?? ""
    }
}

struct IDDTO: Decodable {
    var id: UUID
    init(from decoder: Decoder) throws {
        guard let id = try decoder.fields().uuid("id") else { throw MealieError.badResponse }
        self.id = id
    }
}
