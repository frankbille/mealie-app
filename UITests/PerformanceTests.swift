import XCTest

/// Meant for a large library (`scripts/seed_dev_server.py --bulk 1500`).
@MainActor
final class PerformanceTests: UITestCase {
    func testFirstSyncShowsRecipesQuickly() {
        launch(["-resetCooking", "-noPermission"])
        signOut()
        signIn()   // returns when the Recipes screen is on screen
        let start = Date.now
        let countLabel = app.staticTexts.matching(NSPredicate(format: "label MATCHES '\\\\d[\\\\d,.]* recipes?'")).firstMatch
        var firstCount: (TimeInterval, String)?, firstCard: TimeInterval?
        var last = ""
        while Date.now.timeIntervalSince(start) < 40 {
            let elapsed = Date.now.timeIntervalSince(start)
            if firstCard == nil, app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Bulk Recipe' OR label BEGINSWITH 'Red Lentil'")).firstMatch.exists { firstCard = elapsed }
            if countLabel.exists, countLabel.label != last { last = countLabel.label; if firstCount == nil { firstCount = (elapsed, last) }; print("PERF t=\(String(format: "%.1f", elapsed))s count label \(last)") }
            usleep(250_000)
        }
        print("PERF first-sync: first recipe card \(firstCard.map { String(format: "%.1f s", $0) } ?? "never") after the library appeared; first count \(String(describing: firstCount))")
        snap("first-sync")
    }

    func testScrollSearchAndSortStayResponsive() {
        launch(["-resetCooking", "-noPermission"])
        _ = app.staticTexts.matching(NSPredicate(format: "label MATCHES '\\\\d[\\\\d,.]* recipes'")).firstMatch.waitForExistence(timeout: 10)
        let options = XCTMeasureOptions(); options.iterationCount = 3
        measure(metrics: [XCTOSSignpostMetric.scrollDecelerationMetric, XCTClockMetric()], options: options) {
            for _ in 0..<4 { app.swipeUp(velocity: .fast) }
            for _ in 0..<4 { app.swipeDown(velocity: .fast) }
        }
        var t = Date.now
        app.buttons["Sort"].tap(); sleep(1)
        app.buttons["Name"].firstMatch.tap()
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
