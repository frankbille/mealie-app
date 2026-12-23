import MealieKit
import SwiftUI

// STUB: replaced by the library agent.
struct LibraryView: View {
    @Environment(RecipeStore.self) private var store

    var body: some View {
        NavigationStack {
            List(store.recipes) { recipe in NavigationLink(recipe.name, value: recipe.id) }
                .navigationDestination(for: UUID.self) { RecipeDetailView(recipeID: $0) }
        }
    }
}
