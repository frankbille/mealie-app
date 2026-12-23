import MealieKit
import SwiftUI

struct CookbookRoute: Hashable { let id: UUID }

struct CookbooksView: View {
    @Environment(RecipeStore.self) private var store
    @State private var items: [Item] = []

    struct Item: Identifiable {
        let cookbook: Cookbook
        let photos: [RecipeSummary]
        let count: Int
        var id: UUID { cookbook.id }
    }

    var body: some View {
        Group {
            if store.cookbooks.isEmpty {
                if store.recipes.isEmpty { FirstSyncOrEmpty() } else {
                    ContentUnavailableView("No Cookbooks", systemImage: "books.vertical",
                                           description: Text("Create a cookbook in Mealie to group recipes by a filter."))
                }
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 300, maximum: 520), spacing: 16)], spacing: 16) {
                        ForEach(items) { item in
                            NavigationLink(value: CookbookRoute(id: item.id)) { CookbookCard(item: item) }
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 24)
                }
                .refreshable { await store.sync(force: true) }
            }
        }
        .navigationTitle("Cookbooks")
        .navigationDestination(for: CookbookRoute.self) { route in
            if let cookbook = store.cookbooks.first(where: { $0.id == route.id }) {
                RecipeCollectionView(scope: .cookbook(route.id), title: cookbook.name)
            }
        }
        .libraryChrome()
        .task(id: Signature(recipes: store.recipes.count, cookbooks: store.cookbooks)) { rebuild() }
    }

    private struct Signature: Hashable { var recipes: Int; var cookbooks: [Cookbook] }

    private func rebuild() {
        let byID = Dictionary(store.recipes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        items = store.cookbooks.map { cookbook in
            let members = cookbook.recipeIDs.compactMap { byID[$0] }
            return Item(cookbook: cookbook,
                        photos: Array(members.lazy.filter { $0.imageVersion != nil }.prefix(3)),
                        count: members.count)
        }
    }
}

private struct FirstSyncOrEmpty: View {
    @Environment(RecipeStore.self) private var store
    var body: some View {
        if store.lastSync == nil { FirstSyncView() } else { EmptyLibraryView() }
    }
}

private struct CookbookCard: View {
    let item: CookbooksView.Item

    var body: some View {
        Color.clear
            .aspectRatio(16 / 10, contentMode: .fit)
            .overlay { mosaic }
            .overlay {
                LinearGradient(stops: [.init(color: .clear, location: 0.45), .init(color: .black.opacity(0.55), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.cookbook.name)
                        .font(.system(.title3, design: .serif, weight: .bold))
                        .lineLimit(2)
                    Text(item.count == 1 ? "1 recipe" : "\(item.count) recipes")
                        .font(.subheadline)
                        .opacity(0.9)
                }
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.35), radius: 6, y: 1)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .clipShape(.rect(cornerRadius: Theme.cardRadius + 4, style: .continuous))
            .contentShape(.rect)
            .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var mosaic: some View {
        switch item.photos.count {
        case 0:
            LinearGradient(colors: [Theme.accent.opacity(0.55), Theme.accent.opacity(0.25)], startPoint: .topLeading, endPoint: .bottomTrailing)
                .overlay { Image(systemName: "books.vertical").font(.largeTitle).foregroundStyle(.white.opacity(0.5)) }
        case 1:
            photo(item.photos[0])
        case 2:
            HStack(spacing: 2) { photo(item.photos[0]); photo(item.photos[1]) }
        default:
            HStack(spacing: 2) {
                photo(item.photos[0])
                VStack(spacing: 2) { photo(item.photos[1]); photo(item.photos[2]) }
            }
        }
    }

    private func photo(_ recipe: RecipeSummary) -> some View {
        RecipeImage(id: recipe.id, version: recipe.imageVersion)
    }
}
