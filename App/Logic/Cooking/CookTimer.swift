import Foundation

/// Date-based, so it keeps counting while the app is suspended or relaunched.
nonisolated struct CookTimer: Codable, Identifiable, Hashable, Sendable {
    /// Also the id of its system alarm.
    var id = UUID()
    var recipeID: UUID
    var recipeName: String
    /// Zero-based index into the recipe's steps.
    var stepIndex: Int
    /// What is being timed; nil when the recipe text doesn't tell.
    var name: String?
    /// The duration as text.
    var label: String
    var duration: TimeInterval
    var endDate: Date
    /// The system rings it (AlarmKit); otherwise a notification and the app's own sound do.
    var hasSystemAlarm: Bool?

    var title: String { name ?? String(localized: "Step \(stepIndex + 1)") }

    func remaining(at date: Date = .now) -> TimeInterval { max(0, endDate.timeIntervalSince(date)) }
}

nonisolated enum DurationText {
    /// "1:05:09" or "4:30"
    static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.up))
        let h = total / 3600, m = total % 3600 / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// "10 min", "1 h 30 min", spoken-friendly.
    static func short(_ seconds: Int) -> String {
        let h = seconds / 3600, m = seconds % 3600 / 60, s = seconds % 60
        var parts: [String] = []
        if h > 0 { parts.append(String(localized: "\(h) h", comment: "Hours, abbreviated")) }
        if m > 0 { parts.append(String(localized: "\(m) min", comment: "Minutes, abbreviated")) }
        if s > 0 && h == 0 { parts.append(String(localized: "\(s) s", comment: "Seconds, abbreviated")) }
        return parts.joined(separator: " ")
    }
}
