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

/// The single hook into the app: owns timers, the cooking cover and the ringing banner.
/// The floating timer pill lives in the library (tab bar accessory) and on the recipe page.
private struct CookingHost: ViewModifier {
    @Environment(AppSession.self) private var session
    @Environment(\.scenePhase) private var scenePhase
    @State private var coordinator = CookingCoordinator()
    @State private var timers = TimerCenter()

    private var isSignedIn: Bool {
        if case .signedIn = session.phase { true } else { false }
    }

    func body(content: Content) -> some View {
        @Bindable var coordinator = coordinator
        content
            .environment(coordinator)
            .environment(timers)
            .overlay(alignment: .top) {
                if isSignedIn && !timers.ringing.isEmpty && coordinator.target == nil {
                    RingingBanner().environment(coordinator).environment(timers).padding(.horizontal).padding(.top, 4)
                }
            }
            .fullScreenCover(item: $coordinator.target) { target in
                if case .signedIn(let store) = session.phase {
                    CookingView(target: target).environment(store).environment(timers).environment(coordinator)
                }
            }
            .onChange(of: scenePhase) { if scenePhase == .active { timers.refresh() } }
            .onChange(of: isSignedIn, initial: true) {
                if !isSignedIn { coordinator.target = nil; timers.reset() }
            }
            .animation(.snappy, value: timers.ringing.isEmpty)
    }
}

extension View {
    func cookingHost() -> some View { modifier(CookingHost()) }
}
