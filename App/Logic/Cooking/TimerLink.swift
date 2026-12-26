import Foundation

// Compiled into the app and into the widget extension, like TimerShared.swift.

nonisolated enum TimerLink {
    static func url(_ id: UUID) -> URL? { URL(string: "dk.frankbille.mealie://timer/\(id.uuidString)") }

    /// nil for anything else in the app's URL scheme, such as the single sign-on callback.
    static func timerID(in url: URL) -> UUID? {
        url.host() == "timer" ? UUID(uuidString: url.lastPathComponent) : nil
    }
}
