import Foundation
import MealieKit
import SwiftUI

nonisolated enum SortOption: String, CaseIterable, Identifiable {
    case recentlyAdded, name, recentlyUpdated, rating, totalTime
    static let storageKey = "librarySort"

    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .recentlyAdded: "Recently Added"
        case .name: "Name"
        case .recentlyUpdated: "Recently Updated"
        case .rating: "Rating"
        case .totalTime: "Total Time"
        }
    }
    var systemImage: String {
        switch self {
        case .recentlyAdded: "plus.circle"
        case .name: "textformat"
        case .recentlyUpdated: "pencil.circle"
        case .rating: "star"
        case .totalTime: "clock"
        }
    }
}

nonisolated enum LibraryScope: Hashable {
    case all, favorites, cookbook(UUID), category(UUID)
}

nonisolated struct RecipeFilter: Hashable {
    var categories: Set<UUID> = []
    var tags: Set<UUID> = []
    var tools: Set<UUID> = []

    var isEmpty: Bool { categories.isEmpty && tags.isEmpty && tools.isEmpty }
    var count: Int { categories.count + tags.count + tools.count }

    mutating func remove(_ id: UUID) {
        categories.remove(id); tags.remove(id); tools.remove(id)
    }

    /// Any-of within a kind, all-of across kinds.
    func matches(_ recipe: RecipeSummary) -> Bool {
        (categories.isEmpty || recipe.categoryIDs.contains { categories.contains($0) })
            && (tags.isEmpty || recipe.tagIDs.contains { tags.contains($0) })
            && (tools.isEmpty || recipe.toolIDs.contains { tools.contains($0) })
    }
}

nonisolated struct FilterOption: Identifiable, Hashable, Sendable {
    var id: UUID
    var name: String
    var count: Int
}

/// Everything that decides which recipes are shown and in what order.
nonisolated struct RecipeQuery: Hashable, Sendable {
    var scope: LibraryScope = .all
    /// Nil keeps the order of `searchIDs` (best match first).
    var sort: SortOption? = .recentlyAdded
    var filter = RecipeFilter()
    var searchIDs: [UUID]?

    struct Output: Sendable {
        var recipes: [RecipeSummary] = []
        var categories: [FilterOption] = []
        var tags: [FilterOption] = []
        var tools: [FilterOption] = []
    }

    func run(recipes: [RecipeSummary], cookbooks: [Cookbook],
             categories: [Organizer], tags: [Organizer], tools: [Organizer]) -> Output {
        let base: [RecipeSummary]
        switch scope {
        case .all: base = recipes
        case .favorites: base = recipes.filter(\.isFavorite)
        case .cookbook(let id):
            let members = Set(cookbooks.first { $0.id == id }?.recipeIDs ?? [])
            base = recipes.filter { members.contains($0.id) }
        case .category(let id): base = recipes.filter { $0.categoryIDs.contains(id) }
        }

        var output = Output()
        output.categories = Self.options(categories, counts: Self.counts(base, \.categoryIDs))
        output.tags = Self.options(tags, counts: Self.counts(base, \.tagIDs))
        output.tools = Self.options(tools, counts: Self.counts(base, \.toolIDs))

        var result = filter.isEmpty ? base : base.filter(filter.matches)
        if let searchIDs {
            let byID = Dictionary(result.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var seen = Set<UUID>()
            result = searchIDs.compactMap { seen.insert($0).inserted ? byID[$0] : nil }
        } else {
            result = Self.sorted(result, by: sort ?? .recentlyAdded)
        }
        output.recipes = result
        return output
    }

    private static func counts(_ recipes: [RecipeSummary], _ ids: KeyPath<RecipeSummary, [UUID]>) -> [UUID: Int] {
        var counts: [UUID: Int] = [:]
        for recipe in recipes { for id in recipe[keyPath: ids] { counts[id, default: 0] += 1 } }
        return counts
    }

    private static func options(_ organizers: [Organizer], counts: [UUID: Int]) -> [FilterOption] {
        organizers
            .compactMap { o in counts[o.id].map { FilterOption(id: o.id, name: o.name, count: $0) } }
            .sorted { nameOrder($0.name, $1.name) }
    }

    /// Locale-aware, so Danish å/ø/æ sort after z and "Æble" is not filed under A.
    static func nameOrder(_ a: String, _ b: String) -> Bool {
        a.compare(b, options: [.caseInsensitive, .numeric], locale: .current) == .orderedAscending
    }

    private static func sorted(_ recipes: [RecipeSummary], by sort: SortOption) -> [RecipeSummary] {
        func newestFirst(_ a: Date?, _ b: Date?) -> Bool? {
            switch (a, b) {
            case let (a?, b?): a == b ? nil : a > b
            case (_?, nil): true
            case (nil, _?): false
            case (nil, nil): nil
            }
        }
        return recipes.sorted { a, b in
            switch sort {
            case .name: break
            case .recentlyAdded: if let r = newestFirst(a.dateAdded, b.dateAdded) { return r }
            case .recentlyUpdated: if let r = newestFirst(a.updatedAt, b.updatedAt) { return r }
            case .rating:
                let (x, y) = (a.rating ?? 0, b.rating ?? 0)
                if x != y { return x > y }
            case .totalTime:
                // Recipes without a time sink to the bottom.
                let (x, y) = (a.totalTime?.seconds ?? .max, b.totalTime?.seconds ?? .max)
                if x != y { return x < y }
            }
            return nameOrder(a.name, b.name)
        }
    }
}

/// Holds the latest query output; heavy sorting runs off the main thread after the first result.
@MainActor @Observable
final class RecipeResults {
    private(set) var output: RecipeQuery.Output?

    func update(_ query: RecipeQuery, store: RecipeStore) async {
        let recipes = store.recipes, cookbooks = store.cookbooks
        let categories = store.categories, tags = store.tags, tools = store.tools
        if output == nil {
            // First frame: stay synchronous so there is no empty flash.
            output = query.run(recipes: recipes, cookbooks: cookbooks, categories: categories, tags: tags, tools: tools)
            return
        }
        let result = await Task.detached(priority: .userInitiated) {
            query.run(recipes: recipes, cookbooks: cookbooks, categories: categories, tags: tags, tools: tools)
        }.value
        if !Task.isCancelled { output = result }
    }
}

/// Re-runs the query when either the inputs or the store's data change.
nonisolated struct QueryTrigger: Hashable, Sendable {
    var query: RecipeQuery
    var revision: Int
}
