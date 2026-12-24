import AlarmKit
import AppIntents
import Foundation

// Compiled into the app and into the widget extension that draws the countdown outside it.

/// What the Live Activity shows about a timer. The alarm's id is the timer's.
nonisolated struct TimerMetadata: AlarmMetadata {
    var title: String
    var recipeName: String
    var stepNumber: Int
    var duration: TimeInterval
}

nonisolated enum TimerLink {
    static func url(_ id: UUID) -> URL? { URL(string: "dk.frankbille.mealie://timer/\(id.uuidString)") }

    /// nil for anything else in the app's URL scheme, such as the single sign-on callback.
    static func timerID(in url: URL) -> UUID? {
        url.host() == "timer" ? UUID(uuidString: url.lastPathComponent) : nil
    }
}

/// The button on the Live Activity. Runs in the app, which notices that the alarm is gone and drops its timer.
struct CancelTimerIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Cancel timer"
    static let isDiscoverable = false

    @Parameter(title: "Timer") var alarmID: String

    init() {}
    init(alarmID: UUID) { self.alarmID = alarmID.uuidString }

    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: alarmID) { SystemAlarms.remove(id) }
        return .result()
    }
}

nonisolated extension SystemAlarms {
    /// Cancels a counting alarm or silences a ringing one.
    static func remove(_ id: UUID) {
        do { try AlarmManager.shared.cancel(id: id) } catch { try? AlarmManager.shared.stop(id: id) }
    }
}

/// Namespace for everything that talks to AlarmKit; the app adds the rest.
nonisolated enum SystemAlarms {}
