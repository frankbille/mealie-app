import MealieKit
import SwiftUI

struct RootView: View {
    @Environment(AppSession.self) private var session

    var body: some View {
        switch session.phase {
        case .signedOut: Text("Sign in")
        case .signedIn(let store): LibraryView().environment(store)
        }
    }
}
