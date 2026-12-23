import MealieKit
import SwiftUI

struct SearchView: View {
    /// Bumped by the app's Find shortcut; each change focuses the field.
    var focusRequest = 0

    @Environment(RecipeStore.self) private var store
    @State private var text = ""
    @State private var searchIDs: [UUID]?
    @State private var filter = RecipeFilter()
    @State private var results = RecipeResults()
    @State private var revision = 0
    @State private var showFilters = false
    @FocusState private var searchFocused: Bool
    @Namespace private var namespace

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var query: RecipeQuery { RecipeQuery(sort: searchIDs == nil ? .recentlyAdded : nil, filter: filter, searchIDs: searchIDs) }
    private var isBrowsing: Bool { trimmed.isEmpty && filter.isEmpty }

    var body: some View {
        content
            .navigationTitle("Search")
            .navigationDestination(for: UUID.self) { id in
                RecipeDetailView(recipeID: id).navigationTransition(.zoom(sourceID: id, in: namespace))
            }
            .searchable(text: $text, prompt: "Recipes, ingredients, tags")
            .searchFocused($searchFocused)
            .textInputAutocapitalization(.never)
            .toolbar { FilterToolbar(filter: $filter, showFilters: $showFilters, sort: nil) }
            .sheet(isPresented: $showFilters) { FilterSheet(filter: $filter, options: results.output ?? .init()) }
            .libraryChrome()
            .onChange(of: focusRequest) { searchFocused = true }
            .onChange(of: store.recipes) { revision &+= 1 }
            .task(id: text) { await runSearch() }
            .task(id: QueryTrigger(query: query, revision: revision)) { await results.update(query, store: store) }
    }

    @ViewBuilder private var content: some View {
        if let output = results.output, !isBrowsing {
            if output.recipes.isEmpty {
                if trimmed.isEmpty {
                    ContentUnavailableView("No Matching Recipes", systemImage: "line.3.horizontal.decrease",
                                           description: Text("Try removing a filter."))
                } else {
                    ContentUnavailableView.search(text: trimmed)
                }
            } else {
                ScrollView {
                    ResultsHeader(count: output.recipes.count, filter: $filter)
                    RecipeGrid(recipes: output.recipes, namespace: namespace)
                }
                .scrollDismissesKeyboard(.immediately)
            }
        } else {
            suggestions
        }
    }

    private var suggestions: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if store.recipes.isEmpty {
                    ContentUnavailableView("Nothing to Search Yet", systemImage: "magnifyingglass",
                                           description: Text("Recipes will appear here once they are synced."))
                }
                suggestionSection("Categories", results.output?.categories ?? [], \.categories)
                suggestionSection("Tags", results.output?.tags ?? [], \.tags)
                suggestionSection("Tools", results.output?.tools ?? [], \.tools)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .scrollDismissesKeyboard(.immediately)
    }

    @ViewBuilder
    private func suggestionSection(_ title: LocalizedStringKey, _ items: [FilterOption],
                                   _ keyPath: WritableKeyPath<RecipeFilter, Set<UUID>>) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(Theme.headingFont)
                FlowLayout(spacing: 8) {
                    ForEach(items) { item in
                        Button { filter[keyPath: keyPath].insert(item.id) } label: {
                            HStack(spacing: 6) { Text(item.name); Text(verbatim: "\(item.count)").foregroundStyle(.secondary) }
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .tint(Theme.accent)
                    }
                }
            }
        }
    }

    /// Light debounce; typing again cancels the stale search.
    private func runSearch() async {
        guard !trimmed.isEmpty else { searchIDs = nil; return }
        if searchIDs != nil { try? await Task.sleep(for: .milliseconds(80)) }
        guard !Task.isCancelled else { return }
        let ids = await store.search(trimmed)
        if !Task.isCancelled { searchIDs = ids }
    }
}
