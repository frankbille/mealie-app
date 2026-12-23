import MealieKit
import SwiftUI

struct RootView: View {
    @Environment(AppSession.self) private var session
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system

    var body: some View {
        Group {
            switch session.phase {
            case .signedOut: SignInView()
            case .signedIn(let store): LibraryView().environment(store)
            }
        }
        .tint(Theme.accent)
        .preferredColorScheme(appearance.colorScheme)
        .animation(.smooth, value: isSignedIn)
    }

    private var isSignedIn: Bool {
        if case .signedIn = session.phase { true } else { false }
    }
}
