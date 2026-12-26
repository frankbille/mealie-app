import Foundation
import Testing
@testable import AppLogic

@MainActor struct TimerCenterTests {
    private let test = TestDefaults()
    private let alerts = FakeTimerAlerts()
    private let soup = UUID(), bread = UUID()
    /// The key and format `TimerCenter` saves under.
    private let key = "cooking.timers.v1"

    /// A center that has finished what it does at launch.
    private func launch(_ alerts: FakeTimerAlerts? = nil) async throws -> TimerCenter {
        let alerts = alerts ?? self.alerts
        let before = alerts.authorizationReads
        let center = TimerCenter(defaults: test.defaults, alerts: alerts)
        try await eventually("launch is over") { alerts.authorizationReads > before }
        return center
    }

    private func start(_ center: TimerCenter, recipe: UUID? = nil, step: Int = 0, seconds: Int = 600) {
        center.start(recipeID: recipe ?? soup, recipeName: "Soup", stepIndex: step, name: nil, seconds: seconds)
    }

    private func timer(endsIn: TimeInterval, systemAlarm: Bool? = nil, recipe: UUID? = nil) -> CookTimer {
        CookTimer(recipeID: recipe ?? soup, recipeName: "Soup", stepIndex: 0, label: "10 min", duration: 600,
                  endDate: .now + endsIn, hasSystemAlarm: systemAlarm)
    }

    private func save(_ timers: [CookTimer]) throws {
        test.defaults.set(try JSONEncoder().encode(timers), forKey: key)
    }

    @Test func soonestFirstWhateverTheOrderStarted() async throws {
        let center = try await launch()
        for seconds in [600, 60, 300] { start(center, seconds: seconds) }
        #expect(center.pillTimers.map(\.duration) == [60, 300, 600])
        #expect(center.timers(forRecipe: soup).map(\.duration) == [60, 300, 600])
    }

    @Test func timersAreFoundByRecipeStepAndDuration() async throws {
        let center = try await launch()
        start(center, step: 1, seconds: 480)
        start(center, recipe: bread, step: 0, seconds: 60)
        #expect(center.timers(forRecipe: soup).map(\.stepIndex) == [1])
        #expect(center.running(recipe: soup, step: 1, seconds: 480)?.recipeID == soup)
        #expect(center.running(recipe: soup, step: 0, seconds: 480) == nil)
        #expect(center.running(recipe: soup, step: 1, seconds: 60) == nil)
        #expect(center.running(recipe: bread, step: 1, seconds: 480) == nil)
    }

    @Test func timersSurviveARelaunch() async throws {
        let first = try await launch()
        start(first, step: 2)
        try await eventually("alarm scheduled") { first.timers.first?.hasSystemAlarm == true }
        let second = try await launch()
        #expect(second.timers == first.timers)
        #expect(second.pillTimers.map(\.stepIndex) == [2])
    }

    @Test func timersThatEndedLongAgoAreDroppedAtLaunch() async throws {
        let old = timer(endsIn: -16 * 60), recent = timer(endsIn: -14 * 60)
        try save([old, recent])
        let center = try await launch()
        #expect(center.timers.map(\.id) == [recent.id])
        #expect(alerts.removedAlarms.contains(old.id) && alerts.removedPending.contains(old.id))
        #expect(!alerts.removedAlarms.contains(recent.id))
        #expect(!alerts.isSounding, "it was announced long ago")
    }

    @Test func aSavedTimerWithoutAnEndIsDroppedAndTheOthersKept() async throws {
        let kept = timer(endsIn: 600)
        let data = try JSONEncoder().encode([timer(endsIn: 600), kept])
        var saved = try #require(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        saved[0]["endDate"] = nil
        saved[0]["remaining"] = 120
        test.defaults.set(try JSONSerialization.data(withJSONObject: saved), forKey: key)
        let center = try await launch()
        #expect(center.timers.map(\.id) == [kept.id])
    }

    @Test func withAlarmsAllowedThereIsASystemAlarmAndNoNotification() async throws {
        let center = try await launch()
        start(center)
        try await eventually("alarm scheduled") { center.timers.first?.hasSystemAlarm == true }
        #expect(alerts.scheduled.map(\.id) == center.timers.map(\.id))
        #expect(alerts.notified.isEmpty)
        #expect(!center.alertsUnavailable)
    }

    @Test func withAlarmsRefusedThereIsANotificationAndNoAlarm() async throws {
        alerts.alarmsAllowed = false
        let center = try await launch()
        start(center)
        try await eventually("notified") { !alerts.notified.isEmpty }
        #expect(alerts.notified.map(\.id) == center.timers.map(\.id))
        #expect(alerts.scheduled.isEmpty && center.timers.first?.hasSystemAlarm == nil)
        #expect(!center.alertsUnavailable)
    }

    @Test func anAlarmThatCannotBeScheduledBecomesANotification() async throws {
        alerts.scheduleError = CocoaError(.featureUnsupported)
        let center = try await launch()
        start(center)
        try await eventually("notified") { !alerts.notified.isEmpty }
        #expect(alerts.scheduled.isEmpty && center.timers.first?.hasSystemAlarm == nil)
    }

    @Test func aTimerCancelledWhileThePermissionIsAskedGetsNeither() async throws {
        let center = try await launch()
        alerts.whileAsking = { center.dismissAll() }
        start(center)
        try await eventually("asked") { alerts.permissionRequests == 1 }
        #expect(center.timers.isEmpty)
        #expect(alerts.scheduled.isEmpty && alerts.notified.isEmpty)
    }

    @Test func withBothRefusedAlertsAreUnavailable() async throws {
        alerts.alarmsAllowed = false
        alerts.notificationsAllowed = false
        let center = try await launch()
        start(center)
        try await eventually("alerts unavailable") { center.alertsUnavailable }
    }

    @Test func anAlarmStoppedOutsideTheAppTakesItsTimerWithIt() async throws {
        let center = try await launch()
        start(center, seconds: 600)
        start(center, seconds: 300)
        try await eventually("both scheduled") { center.timers.allSatisfy { $0.hasSystemAlarm == true } }
        let stopped = center.timers[0].id, kept = center.timers[1].id
        alerts.registered?.remove(stopped)
        alerts.alarmsChanged()
        try await eventually("timer gone") { center.timer(stopped) == nil }
        #expect(center.timers.map(\.id) == [kept])
    }

    @Test func notBeingAbleToAskTheSystemKeepsAllTimers() async throws {
        let center = try await launch()
        start(center)
        try await eventually("scheduled") { center.timers.first?.hasSystemAlarm == true }
        alerts.registered = nil
        let reads = alerts.alarmIDReads
        alerts.alarmsChanged()
        try await eventually("change handled") { alerts.alarmIDReads > reads }
        #expect(center.timers.count == 1)
    }

    @Test func anAlarmScheduledWhileTheSystemIsAskedIsNotTakenForAStoppedOne() async throws {
        let center = try await launch()
        start(center, seconds: 600)
        try await eventually("scheduled") { center.timers.first?.hasSystemAlarm == true }
        var isReading = false, answered = false
        alerts.whileReading = {
            isReading = true
            while center.timers.filter({ $0.hasSystemAlarm == true }).count < 2 { await Task.yield() }
            answered = true
        }
        alerts.alarmsChanged()
        try await eventually("asked") { isReading }
        start(center, seconds: 300)
        try await eventually("answered") { answered }
        let reads = alerts.alarmIDReads
        alerts.alarmsChanged() // handled only after the first one
        try await eventually("handled") { alerts.alarmIDReads > reads }
        #expect(center.timers.count == 2)
    }

    @Test func anAlarmServiceThatNeverAnswersHoldsNothingUp() async throws {
        alerts.whileReading = { try? await Task.sleep(for: .seconds(3600)) }
        try save([timer(endsIn: -1), timer(endsIn: 600)])
        let center = TimerCenter(defaults: test.defaults, alerts: alerts)
        #expect(center.bannerTimers.count == 1 && center.pillTimers.count == 1 && alerts.isSounding)
        start(center)
        #expect(center.pillTimers.count == 2)
        center.reset()
        #expect(center.timers.isEmpty && !alerts.isSounding)
    }

    @Test func atLaunchStrayAlarmsAreRemovedAndTimersWithAnAlarmAreMarked() async throws {
        let saved = timer(endsIn: 600), stray = UUID()
        try save([saved])
        alerts.registered = [saved.id, stray]
        let center = try await launch()
        #expect(alerts.removedAlarms == [stray])
        #expect(center.timers.map(\.hasSystemAlarm) == [true])
        let again = try await launch()
        #expect(again.timers.map(\.hasSystemAlarm) == [true], "the mark is saved")
    }

    @Test func aTimerRunningOutWithoutASystemAlarmShowsABannerAndSounds() async throws {
        let saved = timer(endsIn: 1)
        try save([saved])
        let center = try await launch()
        #expect(center.pillTimers.map(\.id) == [saved.id] && center.bannerTimers.isEmpty && !alerts.isSounding)
        try await eventually("rang") { !center.ringing.isEmpty }
        #expect(center.bannerTimers.map(\.id) == [saved.id])
        #expect(center.pillTimers.isEmpty)
        #expect(alerts.isSounding)
    }

    @Test func aSystemAlarmRingingInFrontShowsNoBannerUntilTheAppIsActivatedAgain() async throws {
        let saved = timer(endsIn: 1, systemAlarm: true)
        try save([saved])
        alerts.registered = [saved.id]
        let center = try await launch()
        #expect(center.ringing.isEmpty)
        try await eventually("rang") { !center.ringing.isEmpty }
        #expect(center.bannerTimers.isEmpty && center.pillTimers.isEmpty)
        #expect(alerts.soundStarts == 0)
        center.becameActive()
        try await eventually("banner") { center.bannerTimers.map(\.id) == [saved.id] }
        #expect(alerts.soundStarts == 0, "the system alarm is what sounds")
    }

    @Test func aSystemAlarmAlreadyRingingWhenTheAppOpensHasABanner() async throws {
        let saved = timer(endsIn: -60, systemAlarm: true)
        try save([saved])
        alerts.registered = [saved.id]
        let center = try await launch()
        #expect(center.bannerTimers.map(\.id) == [saved.id])
        #expect(alerts.soundStarts == 0)
    }

    @Test func dismissingAllRingingTimersStopsTheSound() async throws {
        let running = timer(endsIn: 600)
        try save([timer(endsIn: 1), timer(endsIn: 1), running])
        let center = try await launch()
        try await eventually("both rang") { center.ringing.count == 2 }
        #expect(alerts.isSounding)
        center.dismissAllRinging()
        #expect(!alerts.isSounding && center.ringing.isEmpty)
        #expect(center.timers.map(\.id) == [running.id])
    }

    @Test func stopCookingClearsThatRecipeAndLeavesTheOthersAlone() async throws {
        let progress = CookingProgressStore(defaults: test.defaults)
        for id in [soup, bread] { progress.save(CookingProgress(recipeID: id, page: 1, checked: [], scale: 1, savedAt: .now)) }
        let center = try await launch()
        start(center, recipe: soup)
        start(center, recipe: bread)
        try await eventually("both scheduled") { alerts.scheduled.count == 2 }
        let stopped = center.timers(forRecipe: soup)[0].id, other = center.timers(forRecipe: bread)[0].id

        center.stopCooking(recipeID: soup)

        #expect(progress.load(soup) == nil && progress.load(bread) != nil)
        #expect(center.timers.map(\.id) == [other])
        #expect(alerts.removedAlarms == [stopped] && alerts.registered == [other])
        #expect(alerts.removedPending == [stopped] && alerts.removedDelivered == [stopped])
    }

    @Test func resetClearsEverythingIncludingAlarmsWithoutATimer() async throws {
        let progress = CookingProgressStore(defaults: test.defaults)
        progress.save(CookingProgress(recipeID: bread, page: 1, checked: [], scale: 1, savedAt: .now))
        try save([timer(endsIn: 1)])
        let center = try await launch()
        try await eventually("rang") { alerts.isSounding }
        start(center)
        try await eventually("scheduled") { alerts.scheduled.count == 1 }
        let unknown = UUID(), ids = center.timers.map(\.id)
        alerts.registered?.insert(unknown)

        center.reset()

        #expect(center.timers.isEmpty && center.ringing.isEmpty && !alerts.isSounding)
        #expect(Set(alerts.removedPending).isSuperset(of: ids))
        try await eventually("all alarms gone") { alerts.registered == [] }
        #expect(test.defaults.data(forKey: key) == nil)
        #expect(progress.load(bread) == nil)
    }

    @Test func showingATimerTurnsThePageOfTheOpenRecipeAndOtherwiseOpensIt() {
        let coordinator = CookingCoordinator()
        var saved = timer(endsIn: 60)
        saved.stepIndex = 2
        coordinator.show(saved)
        #expect(coordinator.target?.recipeID == soup && coordinator.target?.page == 3)
        #expect(coordinator.requestedPage == nil)

        let open = coordinator.target
        saved.stepIndex = 0
        coordinator.show(saved)
        #expect(coordinator.requestedPage == 1 && coordinator.target == open)

        coordinator.show(timer(endsIn: 60, recipe: bread))
        #expect(coordinator.target?.recipeID == bread && coordinator.target?.page == 1)
    }

    @Test func aTimerLinkLeadsBackToItsTimer() throws {
        let id = UUID()
        #expect(TimerLink.timerID(in: try #require(TimerLink.url(id))) == id)
    }

    @Test(arguments: ["dk.frankbille.mealie://oauth?code=1", "dk.frankbille.mealie://oauth/callback?code=1&state=2",
                      "dk.frankbille.mealie://timer/nonsense"])
    func otherAddressesAreNotTimerLinks(address: String) throws {
        #expect(TimerLink.timerID(in: try #require(URL(string: address))) == nil)
    }

    @Test func aTimerWithoutANameIsCalledAfterItsStep() {
        var saved = timer(endsIn: 60)
        saved.stepIndex = 2
        #expect(saved.title == String(localized: "Step \(3)"))
        saved.name = "Simmer lentils"
        #expect(saved.title == "Simmer lentils")
    }

    @Test(arguments: [(0.0, "0:00"), (0.2, "0:01"), (270, "4:30"), (3599, "59:59"), (3909, "1:05:09")])
    func durationsAsAClock(seconds: Double, text: String) {
        #expect(DurationText.clock(seconds) == text)
    }

    @Test(arguments: [(45, "45 s"), (600, "10 min"), (90, "1 min 30 s"), (3600, "1 h"), (5400, "1 h 30 min"), (3605, "1 h")])
    func durationsInShort(seconds: Int, text: String) {
        #expect(DurationText.short(seconds) == text)
    }
}

private extension TimerCenter {
    func dismissAll() { timers.map(\.id).forEach(dismiss) }
}
