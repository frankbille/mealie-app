import SwiftUI
import UIKit

private struct KeepsScreenAwake: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
            .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
            .onChange(of: scenePhase) { UIApplication.shared.isIdleTimerDisabled = scenePhase == .active }
    }
}

extension View {
    /// Disables auto-lock while visible; restored on disappear.
    func keepsScreenAwake() -> some View { modifier(KeepsScreenAwake()) }
}
