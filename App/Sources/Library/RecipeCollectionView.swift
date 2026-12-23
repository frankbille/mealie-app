import MealieKit
import SwiftUI

/// A filterable, sortable photo grid of recipes: the whole library, favorites, a cookbook or a category.
struct RecipeCollectionView: View {
    let scope: LibraryScope
    let title: String
    var isRoot = false

    @Environment(RecipeStore.self) private var store
    @Environment(TimerCenter.self) private var timers
    @Environment(\.horizontalSizeClass) private var sizeClass
    @AppStorage(SortOption.storageKey) private var sort: SortOption = .recentlyAdded
    @State private var filter = RecipeFilter()
    @State private var results = RecipeResults()
    @State private var revision = 0
    @State private var showFilters = DebugLaunch.screen == "filters"
    @Namespace private var namespace

    private var query: RecipeQuery { RecipeQuery(scope: scope, sort: sort, filter: filter) }

    var body: some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(isRoot ? .large : .inline)
            .navigationDestination(for: UUID.self) { id in
                RecipeDetailView(recipeID: id).navigationTransition(.zoom(sourceID: id, in: namespace))
            }
            .toolbar { FilterToolbar(filter: $filter, showFilters: $showFilters, sort: $sort) }
            .sheet(isPresented: $showFilters) {
                FilterSheet(filter: $filter, options: results.output ?? .init())
            }
            .libraryChrome(showsSettings: isRoot)
            .onChange(of: store.recipes) { revision &+= 1 }
            .onChange(of: store.cookbooks) { revision &+= 1 }
            .task(id: QueryTrigger(query: query, revision: revision)) {
                await results.update(query, store: store)
            }
    }

    @ViewBuilder private var content: some View {
        if store.recipes.isEmpty {
            if store.lastSync == nil, store.syncState == .idle || isSyncing { FirstSyncView() } else { EmptyLibraryView() }
        } else if let output = results.output {
            if output.recipes.isEmpty {
                emptyResults
            } else {
                ScrollView {
                    ResultsHeader(count: output.recipes.count, filter: $filter)
                    RecipeGrid(recipes: output.recipes, namespace: namespace)
                }
                .refreshable { await store.sync(force: true) }
                // The iPad accessory floats over the content instead of above a bottom tab bar.
                .contentMargins(.bottom, sizeClass == .regular && !timers.pillTimers.isEmpty ? 64 : 0, for: .scrollContent)
            }
        } else {
            Color.clear
        }
    }

    private var isSyncing: Bool {
        if case .syncing = store.syncState { true } else { false }
    }

    @ViewBuilder private var emptyResults: some View {
        if !filter.isEmpty {
            ContentUnavailableView {
                Label("No Matching Recipes", systemImage: "line.3.horizontal.decrease")
            } description: {
                Text("Try removing a filter.")
            } actions: {
                Button("Clear Filters") { withAnimation { filter = RecipeFilter() } }
            }
        } else if scope == .favorites {
            ContentUnavailableView("No Favorites Yet", systemImage: "heart",
                                   description: Text("Touch and hold a recipe, then choose Add to Favorites."))
        } else {
            ContentUnavailableView("Nothing Here", systemImage: "book.closed",
                                   description: Text("There are no recipes in this list yet."))
        }
    }
}
