import AlarmKit
import SwiftUI

/// Thin wrapper over AlarmKit: alarms that show outside the app and ring through silent mode and Focus.
nonisolated extension SystemAlarms {
    /// Asks the first time.
    static func authorize() async -> Bool {
        var state = AlarmManager.shared.authorizationState
        if state == .notDetermined { state = (try? await AlarmManager.shared.requestAuthorization()) ?? .denied }
        return state == .authorized
    }

    static var isDenied: Bool { AlarmManager.shared.authorizationState == .denied }

    /// nil when the system can't be asked, which must not be taken to mean that there are none.
    static var ids: Set<UUID>? { (try? AlarmManager.shared.alarms).map { Set($0.map(\.id)) } }

    static var updates: some AsyncSequence<[Alarm], Never> { AlarmManager.shared.alarmUpdates }

    /// Counts down what is left of the timer. No pause and no extra buttons.
    static func schedule(_ timer: CookTimer) async throws {
        // Plain text from the recipe, not a key to translate.
        let presentation = AlarmPresentation(
            alert: .init(title: "Done: \(timer.title)"),
            countdown: .init(title: LocalizedStringResource(stringLiteral: timer.title)))
        let metadata = TimerMetadata(title: timer.title, recipeName: timer.recipeName, stepNumber: timer.stepIndex + 1,
                                     duration: timer.duration)
        // The accent colour's dark variant: system alarm surfaces are dark, and the extension has no asset catalog.
        let attributes = AlarmAttributes(presentation: presentation, metadata: metadata,
                                         tintColor: Color(red: 0.97, green: 0.56, blue: 0.26))
        _ = try await AlarmManager.shared.schedule(id: timer.id,
                                                   configuration: .timer(duration: timer.remaining(), attributes: attributes))
    }
}
