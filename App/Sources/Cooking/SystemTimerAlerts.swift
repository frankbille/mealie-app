import Foundation
import UserNotifications

/// The real thing: AlarmKit, notifications and the app's own bell.
final class SystemTimerAlerts: TimerAlerts {
    private let sound = AlarmSound()
    private var center: UNUserNotificationCenter { .current() }

    func authorizeAlarms() async -> Bool { await SystemAlarms.authorize() }
    var alarmsDenied: Bool { SystemAlarms.isDenied }
    var alarmIDs: Set<UUID>? { SystemAlarms.ids }
    var alarmChanges: AsyncStream<Void> {
        AsyncStream { continuation in
            let task = Task {
                for await _ in SystemAlarms.updates { continuation.yield() }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
    func scheduleAlarm(_ timer: CookTimer) async throws { try await SystemAlarms.schedule(timer) }
    func removeAlarm(_ id: UUID) { SystemAlarms.remove(id) }

    func notificationsDenied(asking: Bool) async -> Bool {
        var settings = await center.notificationSettings()
        if asking, settings.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            settings = await center.notificationSettings()
        }
        return settings.authorizationStatus == .denied
    }

    /// Time-sensitive delivery needs an entitlement, so these are ordinary alerts.
    func notify(_ timer: CookTimer) {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Timer done")
        content.body = "\(timer.title) · \(timer.recipeName)"
        content.sound = .default
        let request = UNNotificationRequest(identifier: timer.id.uuidString, content: content,
                                            trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, timer.remaining()), repeats: false))
        center.add(request)
    }

    func removePendingNotifications(_ ids: [UUID]) { center.removePendingNotificationRequests(withIdentifiers: ids.map(\.uuidString)) }
    func removeDeliveredNotifications(_ ids: [UUID]) { center.removeDeliveredNotifications(withIdentifiers: ids.map(\.uuidString)) }

    func startSound() { sound.start() }
    func stopSound() { sound.stop() }
}
