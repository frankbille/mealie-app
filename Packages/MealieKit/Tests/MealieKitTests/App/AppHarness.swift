import Foundation
import Testing
@testable import AppLogic
@testable import MealieKit

/// Records what `TimerCenter` asks of iOS.
@MainActor
final class FakeTimerAlerts: TimerAlerts {
    var alarmsAllowed = true
    var notificationsAllowed = true
    var scheduleError: Error?
    /// Runs while the alarm permission is being asked.
    var whileAsking: () -> Void = {}
    /// nil: the system can't be asked.
    var registered: Set<UUID>? = []
    /// Runs after the alarms have been read, before the answer arrives.
    var whileReading: () async -> Void = {}
    func alarmIDs() async -> Set<UUID>? {
        alarmIDReads += 1
        let answer = registered
        await whileReading()
        return answer
    }

    private(set) var alarmIDReads = 0
    private(set) var permissionRequests = 0
    private(set) var authorizationReads = 0
    private(set) var scheduled: [CookTimer] = []
    private(set) var removedAlarms: [UUID] = []
    private(set) var notified: [CookTimer] = []
    private(set) var removedPending: [UUID] = []
    private(set) var removedDelivered: [UUID] = []
    private(set) var isSounding = false
    private(set) var soundStarts = 0

    let alarmChanges: AsyncStream<Void>
    private let changes: AsyncStream<Void>.Continuation

    init() { (alarmChanges, changes) = AsyncStream.makeStream() }

    /// The system says that its alarms changed.
    func alarmsChanged() { changes.yield() }

    func authorizeAlarms() async -> Bool {
        whileAsking()
        permissionRequests += 1
        return alarmsAllowed
    }
    func alarmsDenied() async -> Bool { !alarmsAllowed }
    func scheduleAlarm(_ timer: CookTimer) async throws {
        if let scheduleError { throw scheduleError }
        scheduled.append(timer)
        registered?.insert(timer.id)
    }
    func removeAlarm(_ id: UUID) { removedAlarms.append(id); registered?.remove(id) }
    func notificationsDenied(asking: Bool) async -> Bool { authorizationReads += 1; return !notificationsAllowed }
    func notify(_ timer: CookTimer) { notified.append(timer) }
    func removePendingNotifications(_ ids: [UUID]) { removedPending += ids }
    func removeDeliveredNotifications(_ ids: [UUID]) { removedDelivered += ids }
    func startSound() { isSounding = true; soundStarts += 1 }
    func stopSound() { isSounding = false }
}

/// A `UserDefaults` of the test's own, removed with the suite instance that holds it.
final class TestDefaults {
    /// A path rather than a name, so that nothing is left among the user's preferences.
    private let name = FileManager.default.temporaryDirectory.appending(path: "mealie-defaults-\(UUID().uuidString)").path
    let defaults: UserDefaults

    init() { defaults = UserDefaults(suiteName: name)! }

    deinit {
        defaults.removePersistentDomain(forName: name)
        try? FileManager.default.removeItem(atPath: name + ".plist")
    }
}

func ingredient(_ food: String, plural: String? = nil, quantity: Double? = 1, section: String? = nil) -> RecipeDetail.Ingredient {
    .init(sectionTitle: section, quantity: quantity, food: .init(name: food, pluralName: plural), display: food)
}

func recipe(id: UUID = UUID(), ingredients: [RecipeDetail.Ingredient] = [ingredient("lentil"), ingredient("onion")],
            steps: [String] = ["Chop the onion.", "Simmer the lentils for 8 minutes.", "Serve."]) -> RecipeDetail {
    RecipeDetail(id: id, slug: "soup", name: "Soup", ingredients: ingredients, steps: steps.map { .init(text: $0) })
}

/// Waits for something that happens in another task.
@MainActor
func eventually(_ what: String = "condition", sourceLocation: SourceLocation = #_sourceLocation,
                _ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(20)
    while !condition() {
        guard ContinuousClock.now < deadline else {
            Issue.record("Still not true after 20 s: \(what)", sourceLocation: sourceLocation)
            throw CancellationError()
        }
        try await Task.sleep(for: .milliseconds(5))
    }
}
