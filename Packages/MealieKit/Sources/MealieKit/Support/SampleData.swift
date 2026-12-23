import Foundation

enum SampleData {
    static let categories = ["Dinner", "Baking"].map { Organizer(id: UUID(), name: $0, slug: $0.lowercased()) }
    static let tags = ["Quick", "Vegetarian"].map { Organizer(id: UUID(), name: $0, slug: $0.lowercased()) }

    static let details: [RecipeDetail] = {
        typealias I = RecipeDetail.Ingredient
        let gram = I.Unit(name: "gram", pluralName: "grams", abbreviation: "g", useAbbreviation: true, fraction: false)
        let tbsp = I.Unit(name: "tablespoon", pluralName: "tablespoons")
        let pasta = I(sectionTitle: "Pasta", quantity: 400, unit: gram, food: .init(name: "rigatoni"), display: "400 g rigatoni")
        let oil = I(sectionTitle: "Sauce", quantity: 2, unit: tbsp, food: .init(name: "olive oil"), display: "2 tablespoons olive oil")
        let garlic = I(quantity: 3, food: .init(name: "garlic clove", pluralName: "garlic cloves"), note: "thinly sliced", display: "3 garlic cloves, thinly sliced")
        let tomato = I(quantity: 800, unit: gram, food: .init(name: "canned tomatoes"), display: "800 g canned tomatoes")
        let flour = I(quantity: 500, unit: gram, food: .init(name: "bread flour"), display: "500 g bread flour")
        let water = I(quantity: 375, unit: gram, food: .init(name: "water"), display: "375 g water")
        return [
            RecipeDetail(id: UUID(), slug: "rigatoni", name: "Rigatoni al Pomodoro",
                         summary: "A weeknight tomato pasta that tastes like it simmered all day.", servings: 4,
                         prepTime: .init(text: "10 minutes", seconds: 600), cookTime: .init(text: "25 minutes", seconds: 1500),
                         totalTime: .init(text: "35 minutes", seconds: 2100), sourceURL: URL(string: "https://example.com"),
                         categories: [categories[0]], tags: tags, ingredients: [pasta, oil, garlic, tomato],
                         steps: [
                            .init(sectionTitle: "Sauce", text: "Warm the **olive oil** and soften the garlic for 2 minutes.", ingredientIDs: [oil.id, garlic.id]),
                            .init(text: "Add the tomatoes and simmer for 20 minutes, stirring occasionally.", ingredientIDs: [tomato.id]),
                            .init(sectionTitle: "Pasta", text: "Boil the pasta for 10-12 minutes, then toss with the sauce.", ingredientIDs: [pasta.id]),
                         ],
                         notes: [.init(title: "Make ahead", text: "The sauce keeps for *5 days* in the fridge.")],
                         nutrition: [.init(label: "Calories", value: "520 kcal"), .init(label: "Protein", value: "16 g")]),
            RecipeDetail(id: UUID(), slug: "bread", name: "Hverdagsbrød", summary: "Koldhævet brød til hele ugen.",
                         yieldText: "1 brød", totalTime: .init(text: "1 time 15 minutter", seconds: 4500),
                         categories: [categories[1]], ingredients: [flour, water, I(display: "1 knivspids salt")],
                         steps: [.init(text: "Rør det hele sammen og lad hæve i 12 timer.", ingredientIDs: [flour.id, water.id]),
                                 .init(text: "Bag ved 230 °C i 45 min.")]),
        ]
    }()

    static let summaries = details.enumerated().map { index, d in
        RecipeSummary(id: d.id, slug: d.slug, name: d.name, summary: d.summary, totalTime: d.totalTime,
                      servings: d.servings, rating: 4, categoryIDs: d.categories.map(\.id), tagIDs: d.tags.map(\.id),
                      dateAdded: Date(timeIntervalSinceNow: Double(-index) * 86_400), isFavorite: index == 0)
    }

    static let cookbooks = [Cookbook(id: UUID(), name: "Weeknights", slug: "weeknights", recipeIDs: [details[0].id])]
}
