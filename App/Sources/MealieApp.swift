import MealieKit
import SwiftUI

@main
struct MealieApp: App {
    @State private var session = ProcessInfo.processInfo.arguments.contains("-preview") ? AppSession.preview() : .live()

    init() { applySerifNavigationTitles() }

    var body: some Scene {
        WindowGroup { RootView().cookingHost().environment(session) }
    }
}
