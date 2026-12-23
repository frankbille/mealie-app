import Foundation

/// Date-based, so it keeps counting while the app is suspended or relaunched.
nonisolated struct CookTimer: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var recipeID: UUID
    var recipeName: String
    /// Zero-based index into the recipe's steps.
    var stepIndex: Int
    var label: String
    var duration: TimeInterval
    /// Set while running.
    var endDate: Date?
    /// Set while paused.
    var pausedRemaining: TimeInterval?

    var isRunning: Bool { endDate != nil }

    func remaining(at date: Date = .now) -> TimeInterval {
        if let endDate { return max(0, endDate.timeIntervalSince(date)) }
        return pausedRemaining ?? duration
    }

    mutating func pause(at date: Date = .now) {
        guard isRunning else { return }
        pausedRemaining = remaining(at: date)
        endDate = nil
    }

    mutating func resume(at date: Date = .now) {
        guard !isRunning else { return }
        endDate = date.addingTimeInterval(pausedRemaining ?? duration)
        pausedRemaining = nil
    }

    mutating func add(_ seconds: TimeInterval, at date: Date = .now) {
        if let endDate { self.endDate = max(endDate, date).addingTimeInterval(seconds) }
        else { pausedRemaining = (pausedRemaining ?? duration) + seconds }
        duration += seconds
    }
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
