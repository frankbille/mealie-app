import MealieKit
import SwiftUI

@main
struct MealieApp: App {
    @State private var session = ProcessInfo.processInfo.arguments.contains("-preview") ? AppSession.preview() : .live()

    var body: some Scene {
        WindowGroup { RootView().cookingHost().environment(session) }
    }
}
