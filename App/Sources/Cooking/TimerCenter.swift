import Foundation
import Observation
import UserNotifications

/// Owns every running kitchen timer, app wide. State is persisted so timers survive relaunch.
@MainActor @Observable
final class TimerCenter {
    private(set) var timers: [CookTimer] = []
    /// Finished and not yet dismissed.
    private(set) var ringing: Set<UUID> = []
    private(set) var notificationsDenied = false

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let alarm = AlarmSound()
    @ObservationIgnored private var watcher: Task<Void, Never>?
    private static let key = "cooking.timers.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key), let saved = try? JSONDecoder().decode([CookTimer].self, from: data) {
            timers = saved
        }
        refresh()
        Task { await updateAuthorization(request: false) }
    }

    func timers(forRecipe id: UUID) -> [CookTimer] { timers.filter { $0.recipeID == id } }

    func running(recipe: UUID, step: Int, seconds: Int) -> CookTimer? {
        timers.first { $0.recipeID == recipe && $0.stepIndex == step && Int($0.duration) == seconds }
    }

    func start(recipeID: UUID, recipeName: String, stepIndex: Int, label: String, seconds: Int) {
        let timer = CookTimer(recipeID: recipeID, recipeName: recipeName, stepIndex: stepIndex, label: label,
                              duration: TimeInterval(seconds), endDate: .now.addingTimeInterval(TimeInterval(seconds)))
        timers.append(timer)
        changed()
        Task { await updateAuthorization(request: true); schedule(timer) }
    }

    func togglePause(_ id: UUID) {
        mutate(id) { $0.isRunning ? $0.pause() : $0.resume() }
    }

    func addMinute(_ id: UUID) {
        ringing.remove(id)
        mutate(id) { $0.add(60) }
    }

    /// Cancels a running timer or acknowledges a finished one.
    func dismiss(_ id: UUID) {
        timers.removeAll { $0.id == id }
        ringing.remove(id)
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id.uuidString])
        changed()
    }

    func dismissAllRinging() { ringing.forEach(dismiss) }

    /// Call when the app becomes active and after any change; fires whatever has run out.
    func refresh() {
        let now = Date.now
        var fired = false
        for timer in timers where timer.endDate.map({ $0 <= now }) == true && !ringing.contains(timer.id) {
            ringing.insert(timer.id)
            // A timer that ran out long ago while the app was closed was already announced by its notification.
            if now.timeIntervalSince(timer.endDate ?? now) < 20 { fired = true }
        }
        if ringing.isEmpty { alarm.stop() } else if fired { alarm.start() }
        rearm()
    }

    // MARK: Private

    private func mutate(_ id: UUID, _ change: (inout CookTimer) -> Void) {
        guard let index = timers.firstIndex(where: { $0.id == id }) else { return }
        change(&timers[index])
        let timer = timers[index]
        changed()
        if timer.isRunning { schedule(timer) } else {
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id.uuidString])
        }
    }

    private func changed() {
        if let data = try? JSONEncoder().encode(timers) { defaults.set(data, forKey: Self.key) }
        refresh()
    }

    /// Sleeps until the next timer is due, then fires it.
    private func rearm() {
        watcher?.cancel()
        let next = timers.compactMap { $0.endDate }.filter { $0 > .now }.min()
        guard let next else { return }
        watcher = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0.05, next.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }

    private func updateAuthorization(request: Bool) async {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-noPermission") { return }
        #endif
        let center = UNUserNotificationCenter.current()
        var settings = await center.notificationSettings()
        if request, settings.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            settings = await center.notificationSettings()
        }
        notificationsDenied = settings.authorizationStatus == .denied
    }

    /// Time-sensitive delivery needs an entitlement, so these are ordinary alerts.
    private func schedule(_ timer: CookTimer) {
        guard let end = timer.endDate else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Timer done")
        content.body = "\(timer.recipeName) · \(timer.label)"
        content.sound = .default
        let interval = max(1, end.timeIntervalSinceNow)
        let request = UNNotificationRequest(identifier: timer.id.uuidString, content: content,
                                            trigger: UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false))
        UNUserNotificationCenter.current().add(request)
    }
}
