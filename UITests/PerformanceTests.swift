import XCTest

/// Meant for a large library (`scripts/seed_dev_server.py --bulk 1500`).
@MainActor
final class PerformanceTests: UITestCase {
    func testFirstSyncShowsRecipesQuickly() {
        launch(["-noPermission"])
        signOut()
        let start = Date.now
        signIn()
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS ','")).firstMatch
        _ = card.waitForExistence(timeout: 60)
        let firstCard = Date.now.timeIntervalSince(start)
        var counts: [(TimeInterval, String)] = []
        for _ in 0..<12 {
            let label = app.staticTexts.matching(NSPredicate(format: "label MATCHES '\\\\d[\\\\d,.]* recipes?'")).firstMatch
            counts.append((Date.now.timeIntervalSince(start), label.exists ? label.label : "-"))
            sleep(2)
        }
        print("PERF first-sync: first card after \(String(format: "%.1f", firstCard)) s; counts \(counts.map { "\(String(format: "%.0f", $0.0))s:\($0.1)" })")
        snap("first-sync")
    }

    func testScrollSearchAndSortStayResponsive() {
        launch(["-noPermission"])
        _ = app.staticTexts.matching(NSPredicate(format: "label MATCHES '\\\\d[\\\\d,.]* recipes'")).firstMatch.waitForExistence(timeout: 10)
        let options = XCTMeasureOptions(); options.iterationCount = 3
        measure(metrics: [XCTOSSignpostMetric.scrollDecelerationMetric, XCTHitchMetric(application: app), XCTClockMetric()], options: options) {
            for _ in 0..<4 { app.swipeUp(velocity: .fast) }
            for _ in 0..<4 { app.swipeDown(velocity: .fast) }
        }
        var t = Date.now
        app.buttons["Sort"].tap(); sleep(1)
        app.buttons["Alphabetical"].firstMatch.tap()
        _ = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'A'")).firstMatch.waitForExistence(timeout: 10)
        print("PERF sort applied in \(Date.now.timeIntervalSince(t)) s (includes menu taps)")
        tapTab("Search")
        let field = app.searchFields.firstMatch
        _ = field.waitForExistence(timeout: 5)
        field.tap(); t = Date.now
        field.typeText("chicken")
        _ = app.staticTexts.matching(NSPredicate(format: "label MATCHES '\\\\d+ recipes?'")).firstMatch.waitForExistence(timeout: 10)
        print("PERF typed 'chicken' and results visible in \(Date.now.timeIntervalSince(t)) s")
        snap("search-bulk")
    }
}
