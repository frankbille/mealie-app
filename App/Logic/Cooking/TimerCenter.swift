import Foundation
import Observation

/// Owns every running kitchen timer, app wide. State is persisted so timers survive relaunch.
///
/// A timer is announced by a system alarm (AlarmKit), or, where that isn't allowed, by a notification and the app's
/// own sound. Never both.
@MainActor @Observable
final class TimerCenter {
    private(set) var timers: [CookTimer] = []
    /// Finished and not yet dismissed.
    private(set) var ringing: Set<UUID> = []
    /// Already ringing when the app was opened.
    private var rangWhileAway: Set<UUID> = []
    private var notificationsDenied = false
    private var alarmsDenied = false
    /// Recipe pages currently showing their own pill; the tab bar accessory hides meanwhile.
    var pageHostsPill = 0

    /// Neither way of announcing a timer is allowed.
    var alertsUnavailable: Bool { notificationsDenied && alarmsDenied }

    /// Timers worth a pill, soonest first: a finished one is in the banner or in the system's alert.
    var pillTimers: [CookTimer] { sorted(timers.filter { !ringing.contains($0.id) }) }

    /// Finished timers the app has to announce itself. A system alarm that rings while the app is in front shows its own
    /// alert over it. One that was already ringing may not: unlocking from the alert leaves it ringing with nothing on
    /// screen, and iOS hides an app's own Live Activity while the app is in front.
    var bannerTimers: [CookTimer] {
        sorted(timers.filter { ringing.contains($0.id) && ($0.hasSystemAlarm != true || rangWhileAway.contains($0.id)) })
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let alerts: TimerAlerts
    @ObservationIgnored private var watcher: Task<Void, Never>?
    @ObservationIgnored private var observer: Task<Void, Never>?
    private static let key = "cooking.timers.v1"
    /// A timer that ended longer ago than this is stale on launch: nobody is waiting for it any more.
    static let staleAfter: TimeInterval = 15 * 60

    /// An older version could save a paused timer, without an end. That one is dropped and the others are kept.
    private struct Saved: Decodable {
        var timer: CookTimer?
        init(from decoder: Decoder) { timer = try? CookTimer(from: decoder) }
    }

    init(defaults: UserDefaults = .standard, alerts: TimerAlerts) {
        self.defaults = defaults
        self.alerts = alerts
        if let data = defaults.data(forKey: Self.key), let saved = try? JSONDecoder().decode([Saved].self, from: data) {
            timers = saved.compactMap(\.timer)
            dropStale()
        }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-resetCooking") { reset() }
        #endif
        refresh()
        rangWhileAway = ringing
        observer = Task { [weak self, changes = alerts.alarmChanges] in
            await self?.readAuthorization()
            await self?.matchAlarms()
            await self?.reconcile()
            for await _ in changes {
                guard let self else { return }
                await reconcile()
            }
        }
    }

    func timer(_ id: UUID) -> CookTimer? { timers.first { $0.id == id } }

    func timers(forRecipe id: UUID) -> [CookTimer] { sorted(timers.filter { $0.recipeID == id }) }

    func running(recipe: UUID, step: Int, seconds: Int) -> CookTimer? {
        timers.first { $0.recipeID == recipe && $0.stepIndex == step && Int($0.duration) == seconds }
    }

    func start(recipeID: UUID, recipeName: String, stepIndex: Int, name: String?, seconds: Int) {
        let timer = CookTimer(recipeID: recipeID, recipeName: recipeName, stepIndex: stepIndex, name: name,
                              label: DurationText.short(seconds), duration: TimeInterval(seconds),
                              endDate: .now.addingTimeInterval(TimeInterval(seconds)))
        timers.append(timer)
        changed()
        Task { await arrangeAlert(timer.id) }
    }

    /// Cancels a running timer or acknowledges a finished one.
    func dismiss(_ id: UUID) {
        timers.removeAll { $0.id == id }
        ringing.remove(id)
        silence([id])
        changed()
    }

    func dismissAllRinging() { ringing.forEach(dismiss) }

    /// "Stop Cooking": the recipe is no longer in progress. Its saved place, timers and alerts go; other recipes keep theirs.
    func stopCooking(recipeID: UUID) {
        CookingProgressStore(defaults: defaults).clear(recipeID)
        let ids = timers(forRecipe: recipeID).map(\.id)
        ids.forEach(dismiss)
        alerts.removeDeliveredNotifications(ids)
    }

    /// Sign-out: nothing of this account's cooking may linger.
    func reset() {
        silence(timers.map(\.id))
        timers = []
        ringing = []
        alerts.stopSound()
        watcher?.cancel()
        defaults.removeObject(forKey: Self.key)
        CookingProgressStore(defaults: defaults).clearAll()
        Task { await removeStrayAlarms() }
    }

    /// The app is in front again: permissions may have changed and alarms may have been stopped outside it.
    func becameActive() {
        Task {
            await reconcile() // first, or a timer stopped outside would ring here
            refresh()
            rangWhileAway = ringing
            await readAuthorization()
        }
    }

    // MARK: Private

    private func sorted(_ list: [CookTimer]) -> [CookTimer] { list.sorted { $0.endDate < $1.endDate } }

    /// Fires whatever has run out.
    private func refresh() {
        let now = Date.now
        var fired = false
        for timer in timers where timer.endDate <= now && !ringing.contains(timer.id) {
            ringing.insert(timer.id)
            // A timer that ran out long ago while the app was closed was already announced by its notification.
            if timer.hasSystemAlarm != true && now.timeIntervalSince(timer.endDate) < 20 { fired = true }
        }
        if bannerTimers.isEmpty { alerts.stopSound() } else if fired { alerts.startSound() }
        rearm()
    }

    private func silence(_ ids: [UUID]) {
        ids.forEach(alerts.removeAlarm)
        alerts.removePendingNotifications(ids)
    }

    private func dropStale() {
        let cutoff = Date.now.addingTimeInterval(-Self.staleAfter)
        let stale = timers.filter { $0.endDate < cutoff }
        guard !stale.isEmpty else { return }
        timers.removeAll { $0.endDate < cutoff }
        silence(stale.map(\.id))
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(timers) { defaults.set(data, forKey: Self.key) }
    }

    private func changed() {
        save()
        refresh()
    }

    /// Sleeps until the next timer is due, then fires it.
    private func rearm() {
        watcher?.cancel()
        let next = timers.map(\.endDate).filter { $0 > .now }.min()
        guard let next else { return }
        watcher = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0.05, next.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }

    // MARK: Alerts

    private var skipsPermissions: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-noPermission")
        #else
        false
        #endif
    }

    /// Alarm permissions can't be reset in a simulator; `-noAlarms` behaves as if they were refused.
    private var skipsAlarms: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-noAlarms")
        #else
        false
        #endif
    }

    private func arrangeAlert(_ id: UUID) async {
        guard !skipsPermissions else { return }
        if !skipsAlarms {
            let allowed = await alerts.authorizeAlarms()
            alarmsDenied = await alerts.alarmsDenied()
            // Cancelled, or over, while the permission prompt was up: there is nothing left to announce.
            guard let timer = timer(id), timer.remaining() >= 1 else { return }
            if allowed {
                do {
                    try await alerts.scheduleAlarm(timer)
                    // Only now: until it is registered, its absence says nothing.
                    guard let index = timers.firstIndex(where: { $0.id == id }) else { return alerts.removeAlarm(id) }
                    timers[index].hasSystemAlarm = true
                    changed()
                    return
                } catch {}
            }
        }
        await readAuthorization(requestingNotifications: true)
        if let timer = timer(id), timer.remaining() > 0 { alerts.notify(timer) }
    }

    private func readAuthorization(requestingNotifications request: Bool = false) async {
        guard !skipsPermissions else { return }
        let denied = await alerts.alarmsDenied()
        alarmsDenied = skipsAlarms || denied
        notificationsDenied = await alerts.notificationsDenied(asking: request)
    }

    /// A timer whose system alarm is gone was stopped or cancelled outside the app.
    private func reconcile() async {
        // Only those that had their alarm before asking: the answer may be older than one scheduled meanwhile.
        let expected = timers.filter { $0.hasSystemAlarm == true }.map(\.id)
        guard !expected.isEmpty, let ids = await alerts.alarmIDs() else { return }
        expected.filter { !ids.contains($0) }.forEach(dismiss)
    }

    /// At launch: the app may have been killed between scheduling an alarm and saving that. Alarms without a timer are
    /// cancelled, and a timer that turns out to have one is marked, also if it is only just being scheduled.
    private func matchAlarms() async {
        guard let ids = await removeStrayAlarms() else { return }
        for index in timers.indices where ids.contains(timers[index].id) { timers[index].hasSystemAlarm = true }
        changed()
    }

    /// Cancels alarms that no timer belongs to, and returns all there were.
    @discardableResult private func removeStrayAlarms() async -> Set<UUID>? {
        guard let ids = await alerts.alarmIDs() else { return nil }
        ids.subtracting(timers.map(\.id)).forEach(alerts.removeAlarm)
        return ids
    }
}
