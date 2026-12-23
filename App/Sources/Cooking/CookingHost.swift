import MealieKit
import SwiftUI

struct CookingTarget: Identifiable, Hashable {
    let id = UUID()
    var recipeID: UUID
    var scale: Double = 1
    /// Ignore saved progress and begin at the ingredient checklist.
    var fresh = false
    var page: Int?
}

/// Presents the preparation view from anywhere in the app.
@MainActor @Observable
final class CookingCoordinator {
    var target: CookingTarget?
    func cook(_ recipeID: UUID, scale: Double = 1, fresh: Bool = false, page: Int? = nil) {
        target = CookingTarget(recipeID: recipeID, scale: scale, fresh: fresh, page: page)
    }
}

/// Screens with their own bottom bar should leave `FloatingTimerPill.clearance` free while timers exist.
/// The single hook into the app: owns timers, the cooking cover, the floating timer pill and the ringing banner.
private struct CookingHost: ViewModifier {
    @Environment(AppSession.self) private var session
    @Environment(\.scenePhase) private var scenePhase
    @State private var coordinator = CookingCoordinator()
    @State private var timers = TimerCenter()

    func body(content: Content) -> some View {
        @Bindable var coordinator = coordinator
        host(content)
            .environment(coordinator)
            .environment(timers)
            .overlay(alignment: .bottom) {
                if !timers.timers.isEmpty && coordinator.target == nil { FloatingTimerPill().environment(coordinator).environment(timers).padding(.bottom, 4) }
            }
            .overlay(alignment: .top) {
                if !timers.ringing.isEmpty && coordinator.target == nil { RingingBanner().environment(coordinator).environment(timers).padding(.horizontal).padding(.top, 4) }
            }
            .fullScreenCover(item: $coordinator.target) { target in
                if case .signedIn(let store) = session.phase {
                    CookingView(target: target).environment(store).environment(timers).environment(coordinator)
                }
            }
            .onChange(of: scenePhase) { if scenePhase == .active { timers.refresh() } }
            .animation(.snappy, value: timers.timers.isEmpty)
    }

    @ViewBuilder private func host(_ content: Content) -> some View {
        #if DEBUG
        if let debug = RecipeDebugLaunch.current, case .signedIn(let store) = session.phase {
            DebugRecipeRoot(debug: debug).environment(store)
        } else { content }
        #else
        content
        #endif
    }
}

extension View {
    func cookingHost() -> some View { modifier(CookingHost()) }
}
