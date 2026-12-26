import MealieKit
import SwiftUI

/// Pushed onto a NavigationStack; expects RecipeStore, CookingCoordinator and TimerCenter in the environment.
struct RecipeDetailView: View {
    let recipeID: UUID
    @Environment(RecipeStore.self) private var store
    @Environment(CookingCoordinator.self) private var coordinator
    @Environment(AppSession.self) private var session
    @Environment(TimerCenter.self) private var timers
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var model = RecipeModel()
    @State private var progress: CookingProgress?
    @State private var confirmStop = false
    @State private var shareTask: Task<Void, Never>?
    @State private var isSharing = false
    @State private var shareFrame = CGRect.zero

    var body: some View {
        let _ = model.bind(store: store, id: recipeID)
        let hasPhoto = model.hasPhoto
        ScrollViewReader { proxy in ScrollView {
            VStack(spacing: -28) {
                if hasPhoto {
                    RecipeHero(id: recipeID, version: model.imageVersion, height: sizeClass == .regular ? 480 : 420)
                }
                content
                    .padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 32)
                    .frame(maxWidth: .infinity)
                    .background(Color(.systemBackground), in: UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28))
                    .zIndex(1)
            }
            .frame(maxWidth: .infinity)
        }
        .task { await debugScroll(proxy) } }
        .tint(Theme.accent)
        .scrollEdgeEffectStyle(.soft, for: .bottom)
        .background(alignment: .top) { if !hasPhoto { warmWash } }
        .ignoresSafeArea(edges: hasPhoto ? .top : [])
        .scrollEdgeEffectStyle(.soft, for: .top)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .toolbarVisibility(sizeClass == .compact ? .hidden : .automatic, for: .tabBar)
        .hostsTimerPill()
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
        .task(id: store.summary(for: recipeID)?.updatedAt) { await model.refresh(store: store) }
        // What is stored is already on screen; this only asks whether the server has something newer.
        .task { await store.refreshRecipe(recipeID) }
        .onAppear { progress = CookingProgressStore().load(recipeID) }
        .onChange(of: coordinator.target == nil) { progress = CookingProgressStore().load(recipeID) }
        .onDisappear { shareTask?.cancel() }
    }

    private func debugScroll(_ proxy: ScrollViewProxy) async {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-scroll"), args.indices.contains(i + 1) else { return }
        try? await Task.sleep(for: .milliseconds(600))
        proxy.scrollTo(args[i + 1], anchor: .top)
        #endif
    }

    // MARK: Layout

    private var content: some View {
        VStack(alignment: .leading, spacing: 28) {
            RecipeHeader(model: model, recipeID: recipeID)
            if let detail = model.detail {
                if sizeClass == .regular {
                    HStack(alignment: .top, spacing: 40) {
                        RecipeIngredientsView(model: model).frame(width: 340).id("ingredients")
                        VStack(alignment: .leading, spacing: 28) { RecipeStepsView(model: model).id("steps"); extras(detail) }
                    }
                } else {
                    RecipeIngredientsView(model: model).id("ingredients")
                    RecipeStepsView(model: model).id("steps")
                    extras(detail)
                }
            } else {
                unavailable
            }
        }
        .frame(maxWidth: 1100, alignment: .leading)
    }

    @ViewBuilder private func extras(_ detail: RecipeDetail) -> some View {
        RecipeNotesView(detail: detail)
        RecipeNutritionView(facts: detail.nutrition)
    }

    private var warmWash: some View {
        LinearGradient(colors: [Theme.accent.opacity(0.16), .clear], startPoint: .top, endPoint: .bottom)
            .frame(height: 260).ignoresSafeArea(edges: .top)
    }

    /// Header is already visible; this explains why the body is missing.
    private var unavailable: some View {
        VStack(spacing: 12) {
            if model.loading == .loading {
                ProgressView()
                Text("Downloading recipe…").foregroundStyle(.secondary)
            } else {
                Image(systemName: "icloud.slash").font(.largeTitle).foregroundStyle(.secondary)
                Text("Not available offline yet").font(.headline)
                Text("This recipe hasn't been saved on this device. Connect to your server to download it.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary)
                Button("Try Again") { Task { await model.refresh(store: store) } }.buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 24)
    }

    // MARK: Toolbar and cooking button

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            FavoriteButton(recipeID: recipeID)
            if session.account != nil { shareButton }
        }
    }

    private var shareButton: some View {
        Button(action: share) {
            if isSharing { ProgressView() } else { Image(systemName: "square.and.arrow.up") }
        }
        .disabled(isSharing)
        .accessibilityLabel("Share")
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { shareFrame = $0 }
    }

    private func share() {
        isSharing = true
        shareTask = Task {
            await RecipeSharing.share(recipeID, name: model.title, imageVersion: model.imageVersion,
                                      session: session, store: store, anchor: shareFrame)
            isSharing = false
        }
    }

    private var canCook: Bool { model.detail.map { !$0.steps.isEmpty || !$0.ingredients.isEmpty } ?? false }

    private var bottomBar: some View {
        VStack(spacing: 8) {
            FloatingTimerPill(recipeID: recipeID)
            if canCook { startBar }
        }
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        // Large accessibility sizes would otherwise let this bar take half the screen.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .background(alignment: .bottom) {
            // Page text scrolls underneath; fade it out instead of letting it show between the pill and the button.
            LinearGradient(colors: [Color(.systemBackground).opacity(0), Color(.systemBackground).opacity(0.92)], startPoint: .top, endPoint: .center)
                .ignoresSafeArea(edges: .bottom).allowsHitTesting(false)
        }
    }

    private var startTitle: LocalizedStringKey {
        guard let progress else { return "Start cooking" }
        return progress.page >= 1 ? "Continue cooking – step \(progress.page)" : "Continue cooking"
    }

    private var startBar: some View {
        HStack(spacing: 12) {
            Button {
                coordinator.cook(recipeID, scale: model.scale, fresh: progress == nil)
            } label: {
                Label(startTitle, systemImage: "frying.pan.fill")
                    .font(.headline).lineLimit(1).minimumScaleFactor(0.75).frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.glassProminent).tint(Theme.accent)
            if progress != nil {
                Button { confirmStop = true } label: { Image(systemName: "stop.fill").frame(width: 36, height: 36) }
                    .buttonStyle(.glass)
                    .accessibilityLabel("Stop Cooking").accessibilityIdentifier("stop-cooking")
                    .alert("Stop cooking?", isPresented: $confirmStop) {
                        Button("Stop Cooking", role: .destructive) {
                            timers.stopCooking(recipeID: recipeID)
                            progress = nil
                        }
                        Button("Keep cooking", role: .cancel) {}
                    } message: { Text("Your place, checked ingredients and timers for this recipe will be cleared.") }
            }
        }
        .frame(maxWidth: 560)
        .padding(.horizontal, 20)
    }
}

private struct FavoriteButton: View {
    let recipeID: UUID
    @Environment(RecipeStore.self) private var store

    var body: some View {
        let isFavorite = store.summary(for: recipeID)?.isFavorite ?? false
        Button { store.toggleFavorite(recipeID) } label: {
            Image(systemName: isFavorite ? "heart.fill" : "heart").foregroundStyle(isFavorite ? Theme.accent : Color.primary)
        }
        .accessibilityLabel(isFavorite ? "Remove from favorites" : "Add to favorites")
        .sensoryFeedback(.impact, trigger: isFavorite)
    }
}
