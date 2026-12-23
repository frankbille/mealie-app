import MealieKit
import SwiftUI

enum LibraryTab: Hashable {
    case recipes, favorites, cookbooks, search
    case cookbook(UUID), category(UUID)

    static var initial: LibraryTab {
        switch DebugLaunch.screen {
        case "favorites": .favorites
        case "cookbooks": .cookbooks
        case "search": .search
        default: .recipes
        }
    }
}

struct LibraryView: View {
    @Environment(RecipeStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var selection = LibraryTab.initial
    @Environment(TimerCenter.self) private var timers
    @Environment(CookingCoordinator.self) private var coordinator
    @State private var searchFocusRequest = 0
    @State private var recipesPath: [UUID] = []

    /// A recipe page shows its own pill above "Start cooking", so the accessory would only double it.
    private var showsTimerAccessory: Bool {
        !timers.pillTimers.isEmpty && coordinator.target == nil && timers.pageHostsPill == 0
    }

    var body: some View {
        TabView(selection: $selection) {
            Tab("Recipes", systemImage: "book.pages", value: LibraryTab.recipes) {
                NavigationStack(path: $recipesPath) { RecipeCollectionView(scope: .all, title: String(localized: "Recipes"), isRoot: true) }
            }
            Tab("Favorites", systemImage: "heart", value: LibraryTab.favorites) {
                NavigationStack { RecipeCollectionView(scope: .favorites, title: String(localized: "Favorites"), isRoot: true) }
            }
            Tab("Cookbooks", systemImage: "books.vertical", value: LibraryTab.cookbooks) {
                NavigationStack { CookbooksView() }
            }
            // iPhone's tab bar would list these; they exist for the iPad sidebar only.
            TabSection("Cookbooks") {
                ForEach(sizeClass == .regular ? store.cookbooks : []) { cookbook in
                    Tab(cookbook.name, systemImage: "book.closed", value: LibraryTab.cookbook(cookbook.id)) {
                        NavigationStack { RecipeCollectionView(scope: .cookbook(cookbook.id), title: cookbook.name, isRoot: true) }
                    }
                    .defaultVisibility(.hidden, for: .tabBar)
                }
            }
            .defaultVisibility(.hidden, for: .tabBar)
            TabSection("Categories") {
                ForEach(sizeClass == .regular ? usedCategories : []) { category in
                    Tab(category.name, systemImage: "tag", value: LibraryTab.category(category.id)) {
                        NavigationStack { RecipeCollectionView(scope: .category(category.id), title: category.name, isRoot: true) }
                    }
                    .defaultVisibility(.hidden, for: .tabBar)
                }
            }
            .defaultVisibility(.hidden, for: .tabBar)
            Tab(value: LibraryTab.search, role: .search) {
                NavigationStack { SearchView(focusRequest: searchFocusRequest) }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tabViewBottomAccessory(isEnabled: showsTimerAccessory && sizeClass != .regular) { TimerAccessory(center: timers, coordinator: coordinator) }
        // On iPad the accessory is a wide, see-through bar over the photos; a compact pill reads better there.
        .overlay(alignment: .bottom) {
            if showsTimerAccessory && sizeClass == .regular { FloatingTimerPill().padding(.bottom, 8) }
        }
        .debugLaunchActions(path: $recipesPath)
        .tint(Theme.accent)
        .background { shortcuts }
        .task { await store.sync(force: DebugLaunch.forcesSync) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await store.sync() } }
        }
    }

    /// Only categories that have recipes; an empty one would be a dead end.
    private var usedCategories: [Organizer] {
        let used = Set(store.recipes.lazy.flatMap(\.categoryIDs))
        return store.categories.filter { used.contains($0.id) }.sorted { RecipeQuery.nameOrder($0.name, $1.name) }
    }

    private var shortcuts: some View {
        Group {
            Button("Find Recipes") { selection = .search; searchFocusRequest &+= 1 }.keyboardShortcut("f")
            Button("Refresh") { Task { await store.sync(force: true) } }.keyboardShortcut("r")
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }
}
