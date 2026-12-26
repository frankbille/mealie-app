import MealieKit
import SwiftUI

@main
struct MealieApp: App {
    @State private var session = ProcessInfo.processInfo.arguments.contains("-preview") ? AppSession.preview() : .live()
    /// Made here, once. Built with Xcode 26, `@State` in a view makes a new one on every re-render, and a discarded one
    /// still acts on the saved timers and system alarms.
    @State private var timers = TimerCenter(alerts: SystemTimerAlerts())

    init() { applySerifNavigationTitles() }

    var body: some Scene {
        WindowGroup { RootView().cookingHost(timers: timers).environment(session) }
    }
}
