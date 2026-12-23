import MealieKit
import SwiftUI

// STUB: replaced by the recipe agent. Pushed onto a NavigationStack; expects RecipeStore in the environment.
struct RecipeDetailView: View {
    let recipeID: UUID
    @Environment(RecipeStore.self) private var store

    var body: some View { Text(store.detail(for: recipeID)?.name ?? "") }
}
