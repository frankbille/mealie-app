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
        app.buttons["Keep cooking"].tap()
        XCTAssertTrue(app.staticTexts["Step 2 of 4"].exists)
        app.buttons["Close"].firstMatch.tap(); app.buttons["Save and Leave"].tap()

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
        app.buttons["Close"].firstMatch.tap(); app.buttons["Save and Leave"].tap()

    }

    func testResumeAfterTerminateAndRelaunch() {
        launch(["-resetCooking", "-noPermission", "-recipe", soup])
        startCooking(); next()
        button(containing: "Start 8 min timer").tap()
        next()
        app.buttons["Close"].firstMatch.tap(); app.buttons["Save and Leave"].tap()
        relaunch(["-noPermission"])
        XCTAssertTrue(pill.waitForExistence(timeout: 5), "timer lost on relaunch"); snap("1-relaunched")
        openRecipeBySearch("lentil", card: "Red Lentil")
        let resume = button(containing: "Continue cooking – step 2")
        XCTAssertTrue(resume.waitForExistence(timeout: 5), "place lost on relaunch"); snap("2-resume")
        resume.tap()
        XCTAssertTrue(app.staticTexts["Step 2 of 4"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Pause"].exists)
    }

    func testStopFromRecipePage() {
        launch(["-resetCooking", "-noPermission", "-recipe", soup])
        startCooking(); next()
        button(containing: "Start 8 min timer").tap()
        app.buttons["Close"].firstMatch.tap(); app.buttons["Save and Leave"].tap()
        let cont = button(containing: "Continue cooking – step 1")
        XCTAssertTrue(cont.waitForExistence(timeout: 3)); snap("stop-1-recipe-page")

        let stop = app.buttons["stop-cooking"]
        stop.tap()
        XCTAssertTrue(app.staticTexts["Stop cooking?"].waitForExistence(timeout: 3)); snap("stop-2-confirm")
        app.buttons["Keep cooking"].tap()
        XCTAssertTrue(cont.waitForExistence(timeout: 3), "cancelling must keep the session")
        XCTAssertTrue(pill.exists, "cancelling must keep the timer")

        stop.tap()
        confirmStop()
        assertNotInProgress(); snap("stop-3-stopped")
        XCTAssertFalse(app.staticTexts["Gather ingredients"].exists, "stopping must not open cooking")

        app.navigationBars.buttons.firstMatch.tap()
        openRecipeBySearch("lentil", card: "Red Lentil")
        assertNotInProgress()
        relaunch(["-noPermission", "-recipe", soup])
        assertNotInProgress()
    }

    func testStopFromCookingLeavesOtherRecipesAlone() {
        launch(["-resetCooking", "-noPermission", "-recipe", "ovnbagte-kyllingelar-med-kartofler-og-timian", "-timers"])
        XCTAssertTrue(pill.waitForExistence(timeout: 5))
        relaunch(["-noPermission", "-recipe", soup])
        // A first run that is stopped without ever having been left: nothing may save it again while it closes.
        startCooking(); next()
        button(containing: "Start 8 min timer").tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 3))
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Leave cooking?"].waitForExistence(timeout: 3)); snap("quit-1-dialog")
        confirmStop()
        assertNotInProgress(); snap("quit-2-stopped")
        XCTAssertTrue(pill.exists, "the other recipe's timers must survive")

        startCooking()
        XCTAssertTrue(app.staticTexts["Gather ingredients"].exists, "should start from the beginning")
        next()
        XCTAssertTrue(app.staticTexts["Step 1 of 4"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["Pause"].exists, "the stopped timer is still there")
        XCTAssertTrue(button(containing: "Start 8 min timer").exists)
        app.buttons["Close"].firstMatch.tap(); confirmStop()

        relaunch(["-noPermission", "-recipe", soup])
        assertNotInProgress()
        XCTAssertTrue(pill.waitForExistence(timeout: 3))
        pill.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "Pause").element(boundBy: 1).waitForExistence(timeout: 5), "both of the other timers should run")
        snap("quit-3-other-recipe")
    }

    private func assertNotInProgress(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(button(containing: "Start cooking").waitForExistence(timeout: 5), "no start button", file: file, line: line)
        XCTAssertFalse(button(containing: "Continue cooking").exists, "still in progress", file: file, line: line)
        XCTAssertFalse(app.buttons["stop-cooking"].exists, "stop button left behind", file: file, line: line)
    }

    /// The destructive button in the dialog, not the one on the recipe page that opens it.
    private func confirmStop() {
        let confirm = app.buttons.matching(NSPredicate(format: "label == 'Stop Cooking' AND identifier != 'stop-cooking'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 3), "no confirmation dialog")
        confirm.tap()
    }

    /// Arrows and space must keep working whatever was last touched or covered the steps.
    func testHardwareKeyboardOnIPad() throws {
        try XCTSkipUnless(isPad)
        defer { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        launch(["-resetCooking", "-noPermission", "-recipe", soup])
        startCooking(); next()
        assertStep(1)
        assertKeys("untouched")
        text(containing: "olive oil in").tap()
        assertKeys("after tapping the step text")
        app.staticTexts.matching(identifier: "Ingredients").firstMatch.tap()
        assertKeys("after tapping the side panel")
        next(); assertStep(2); app.buttons["Previous step"].tap(); assertStep(1)
        assertKeys("after the step buttons")
        app.swipeLeft(); assertStep(2)
        // Not `swipeRight()`, which moves nothing on an iPad in landscape.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.6))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.6)))
        assertStep(1)
        assertKeys("after swiping")
        app.buttons["Text size"].tap(); app.buttons["Large"].firstMatch.tap()
        assertKeys("after the text size menu")

        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Leave cooking?"].waitForExistence(timeout: 3))
        app.typeKey(.rightArrow, modifierFlags: []); sleep(1)
        app.buttons["Keep cooking"].tap()
        assertStep(1, "a key pressed under the alert turned the page")
        assertKeys("after the alert")

        // Portrait is narrow: the ingredients are a sheet there.
        XCUIDevice.shared.orientation = .portrait
        let list = app.buttons["All ingredients"]
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        assertKeys("after rotating")
        list.tap()
        let done = app.buttons["Done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 3))
        app.typeKey(.rightArrow, modifierFlags: []); sleep(1)
        done.tap()
        assertStep(1, "a key pressed under the sheet turned the page")
        assertKeys("after the sheet")
    }

    private func assertStep(_ step: Int, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.staticTexts["Step \(step) of 4"].waitForExistence(timeout: 3), "not on step \(step) \(message)", file: file, line: line)
    }

    /// Starts and ends on step 1; one page per key press.
    private func assertKeys(_ when: String, file: StaticString = #filePath, line: UInt = #line) {
        app.typeKey(.rightArrow, modifierFlags: []); assertStep(2, "right arrow \(when)", file: file, line: line)
        app.typeKey(.leftArrow, modifierFlags: []); assertStep(1, "left arrow \(when)", file: file, line: line)
        app.typeKey(.space, modifierFlags: []); assertStep(2, "space \(when)", file: file, line: line)
        app.typeKey(.leftArrow, modifierFlags: []); assertStep(1, "left arrow \(when)", file: file, line: line)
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
