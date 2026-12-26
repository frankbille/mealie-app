import Foundation

/// How a timer is announced. Everything `TimerCenter` needs from iOS is behind this, so that it can be tested on a Mac.
@MainActor
protocol TimerAlerts {
    // System alarms.
    /// Asks the first time.
    func authorizeAlarms() async -> Bool
    var alarmsDenied: Bool { get }
    /// nil when the system can't be asked, which must not be taken to mean that there are none.
    var alarmIDs: Set<UUID>? { get }
    /// Says only that something changed: read `alarmIDs` for what there is now.
    var alarmChanges: AsyncStream<Void> { get }
    func scheduleAlarm(_ timer: CookTimer) async throws
    /// Cancels a counting alarm or silences a ringing one.
    func removeAlarm(_ id: UUID)

    // Notifications, where alarms aren't allowed.
    func notificationsDenied(asking: Bool) async -> Bool
    func notify(_ timer: CookTimer)
    func removePendingNotifications(_ ids: [UUID])
    func removeDeliveredNotifications(_ ids: [UUID])

    // The app's own sound.
    func startSound()
    func stopSound()
}
