import XCTest

/// The preparation flow: pages, timers, leaving, coming back, resuming after a relaunch.
@MainActor
final class CookingTests: UITestCase {
    private let soup = "red-lentil-and-tomato-soup"

    func testFullPreparationFlowToDonePage() {
        launch(["-resetCooking", "-noPermission", "-recipe", soup])
        XCTAssertFalse(pill.exists)
        startCooking(); snap("1-gather")
        next()
        XCTAssertTrue(app.staticTexts["Step 1 of 4"].waitForExistence(timeout: 3))
        let start = button(containing: "Start 8 min timer")
        XCTAssertTrue(start.waitForExistence(timeout: 3)); start.tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 3), "timer bar missing on its own step")
        snap("2-step1-timer")
        for step in 2...4 {
            next()
            XCTAssertTrue(app.staticTexts["Step \(step) of 4"].waitForExistence(timeout: 3))
            XCTAssertTrue(app.buttons["Pause"].exists, "timer bar missing on step \(step)")
            // The navigation bar must stay clear of the timer bar.
            assertNoOverlap(app.buttons["Pause"], app.buttons["Previous step"], "step \(step)")
        }
        snap("3-last-step")
        next()
        XCTAssertTrue(app.staticTexts["Enjoy your meal!"].waitForExistence(timeout: 3)); snap("4-done")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(button(containing: "Start cooking").waitForExistence(timeout: 3), "progress should be cleared after finishing")
        XCTAssertTrue(pill.exists, "timer still runs, pill expected on the recipe page")
    }

    func testLeaveShowsPillAndReturnsToStep() {
        launch(["-resetCooking", "-noPermission", "-recipe", soup])
        startCooking(); next()
        button(containing: "Start 8 min timer").tap()
        next()
        XCTAssertTrue(app.staticTexts["Step 2 of 4"].waitForExistence(timeout: 3))
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Leave cooking?"].waitForExistence(timeout: 3)); snap("1-confirm-leave")
        // Dismiss by tapping outside; the popover has no Cancel button on every device.
        if app.buttons["Keep cooking"].exists { app.buttons["Keep cooking"].tap() }
        else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap() }
        XCTAssertTrue(app.staticTexts["Step 2 of 4"].exists)
        app.buttons["Close"].firstMatch.tap(); app.buttons["Leave"].tap()

        // Recipe page: "Continue cooking" and the pill share the bottom edge without overlapping.
        let cont = button(containing: "Continue cooking – step 2")
        XCTAssertTrue(cont.waitForExistence(timeout: 3)); XCTAssertTrue(pill.waitForExistence(timeout: 3))
        assertNoOverlap(pill, cont, "recipe page")
        XCTAssertFalse(app.tabBars.firstMatch.exists && app.tabBars.firstMatch.isHittable && !isPad, "tab bar should be hidden on iPhone recipe page")
        snap("2-recipe-page")

        // Library: pill above the tab bar, tab bar still tappable.
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(pill.waitForExistence(timeout: 3)); snap("3-library-pill")
        let favorites = app.tabBars.buttons["Favorites"].firstMatch
        if favorites.exists { assertNoOverlap(pill, app.tabBars.firstMatch, "library"); }
        tapTab("Favorites")
        XCTAssertTrue(app.navigationBars["Favorites"].waitForExistence(timeout: 3), "tab bar taps must not be eaten by the pill")
        pill.tap()
        XCTAssertTrue(app.staticTexts["Step 1 of 4"].waitForExistence(timeout: 3), "pill should return to the timer's step"); snap("4-from-pill")
        app.buttons["Close"].firstMatch.tap(); app.buttons["Leave"].tap()

    }

    func testResumeAfterTerminateAndRelaunch() {
        launch(["-resetCooking", "-noPermission", "-recipe", soup])
        startCooking(); next()
        button(containing: "Start 8 min timer").tap()
        next()
        app.buttons["Close"].firstMatch.tap(); app.buttons["Leave"].tap()
        relaunch(["-noPermission"])
        XCTAssertTrue(pill.waitForExistence(timeout: 5), "timer lost on relaunch"); snap("1-relaunched")
        openRecipeBySearch("lentil", card: "Red Lentil")
        let resume = button(containing: "Continue cooking – step 2")
        XCTAssertTrue(resume.waitForExistence(timeout: 5), "place lost on relaunch"); snap("2-resume")
        resume.tap()
        XCTAssertTrue(app.staticTexts["Step 2 of 4"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Pause"].exists)
    }

    func testPillStaysClearOfSearchKeyboard() {
        launch(["-resetCooking", "-noPermission", "-recipe", soup, "-timers"])
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(pill.waitForExistence(timeout: 3))
        tapTab("Search")
        let field = app.searchFields.firstMatch
        if !field.waitForExistence(timeout: 3) { app.navigationBars["Search"].buttons["Search"].tap() }
        field.tap(); field.typeText("soup"); sleep(1); snap("1-keyboard")
        // The system hides the accessory behind the keyboard; if it is visible at all it must not cover the field.
        if pill.isHittable { assertNoOverlap(pill, field, "search field"); assertNoOverlap(pill, app.keyboards.firstMatch, "keyboard") }
    }

    func testNotificationFiresInBackground() {
        launch(["-resetCooking", "-recipe", soup, "-timer", "20"])
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons["Allow"]
        if allow.waitForExistence(timeout: 8) { allow.tap() }
        XCTAssertTrue(pill.waitForExistence(timeout: 3))
        XCUIDevice.shared.press(.home)
        // The banner stays on screen for only a few seconds, so poll and capture the moment it appears.
        var seen = false
        let deadline = Date.now + 30
        while !seen, Date.now < deadline {
            seen = springboard.staticTexts["Timer done"].exists || springboard.otherElements["NotificationShortLookView"].exists
            if !seen { usleep(300_000) }
        }
        if seen { sleep(1) }
        snap("notification")
        XCTAssertTrue(seen, "no notification banner")
    }
}
