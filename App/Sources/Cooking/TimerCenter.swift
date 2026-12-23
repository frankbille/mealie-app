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
    /// Recipe pages currently showing their own pill; the tab bar accessory hides meanwhile.
    var pageHostsPill = 0

    /// Timers worth a pill: a finished one is already in the ringing banner.
    var pillTimers: [CookTimer] { timers.filter { !ringing.contains($0.id) } }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let alarm = AlarmSound()
    @ObservationIgnored private var watcher: Task<Void, Never>?
    private static let key = "cooking.timers.v1"
    /// A timer that ended longer ago than this is stale on launch: nobody is waiting for it any more.
    static let staleAfter: TimeInterval = 15 * 60

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key), let saved = try? JSONDecoder().decode([CookTimer].self, from: data) {
            timers = saved
            dropStale()
        }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-resetCooking") { reset() }
        #endif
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
        let id = timer.id
        Task {
            await updateAuthorization(request: true)
            // Cancelled, paused or extended while the permission prompt was up: schedule what is true now.
            if let current = timers.first(where: { $0.id == id }), current.isRunning { schedule(current) }
        }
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

    /// "Stop Cooking": the recipe is no longer in progress. Its saved place, timers and alerts go; other recipes keep theirs.
    func stopCooking(recipeID: UUID) {
        CookingProgressStore(defaults: defaults).clear(recipeID)
        let ids = timers(forRecipe: recipeID).map(\.id)
        ids.forEach(dismiss)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids.map(\.uuidString))
    }

    /// Sign-out: nothing of this account's cooking may linger.
    func reset() {
        let ids = timers.map(\.id.uuidString)
        timers = []
        ringing = []
        alarm.stop()
        watcher?.cancel()
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
        defaults.removeObject(forKey: Self.key)
        CookingProgressStore(defaults: defaults).clearAll()
    }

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

    private func dropStale() {
        let cutoff = Date.now.addingTimeInterval(-Self.staleAfter)
        let stale = timers.filter { $0.endDate.map { $0 < cutoff } == true }
        guard !stale.isEmpty else { return }
        timers.removeAll { timer in stale.contains { $0.id == timer.id } }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: stale.map(\.id.uuidString))
        if let data = try? JSONEncoder().encode(timers) { defaults.set(data, forKey: Self.key) }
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
