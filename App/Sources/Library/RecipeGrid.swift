import MealieKit
import SwiftUI

/// Adaptive photo grid. Identity is the recipe id, so reordering animates and scroll position survives sync.
struct RecipeGrid: View {
    let recipes: [RecipeSummary]
    let namespace: Namespace.ID
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        let minimum: CGFloat = sizeClass == .regular ? 200 : 150
        LazyVGrid(columns: [GridItem(.adaptive(minimum: minimum, maximum: 300), spacing: Theme.gridSpacing, alignment: .top)],
                  spacing: 22) {
            ForEach(recipes) { RecipeCardLink(recipe: $0, namespace: namespace) }
        }
        .padding(.horizontal)
        .padding(.bottom, 24)
    }
}

private struct RecipeCardLink: View {
    let recipe: RecipeSummary
    let namespace: Namespace.ID
    @Environment(RecipeStore.self) private var store
    @Environment(AppSession.self) private var session

    var body: some View {
        NavigationLink(value: recipe.id) { RecipeCard(recipe: recipe) }
            .buttonStyle(.plain)
            .matchedTransitionSource(id: recipe.id, in: namespace)
            .contextMenu {
                Button(recipe.isFavorite ? "Remove from Favorites" : "Add to Favorites",
                       systemImage: recipe.isFavorite ? "heart.slash" : "heart") {
                    store.toggleFavorite(recipe.id)
                }
                if let url = webURL {
                    Link(destination: url) { Label("Open in Browser", systemImage: "safari") }
                    ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
                }
            }
    }

    /// Mealie's web address for the recipe in the default household ("home").
    private var webURL: URL? {
        session.account?.serverURL.appending(path: "g/home/r/\(recipe.slug)")
    }
}
