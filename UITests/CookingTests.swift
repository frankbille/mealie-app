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
        XCTAssertTrue(cookingTimers.firstMatch.waitForExistence(timeout: 3), "timer bar missing on its own step")
        XCTAssertTrue(app.staticTexts["8 min timer running"].exists, "the start button should be replaced")
        XCTAssertFalse(start.exists)
        snap("2-step1-timer")
        for step in 2...4 {
            next()
            XCTAssertTrue(app.staticTexts["Step \(step) of 4"].waitForExistence(timeout: 3))
            XCTAssertTrue(cookingTimers.firstMatch.exists, "timer bar missing on step \(step)")
            // The navigation bar must stay clear of the timer bar.
            assertNoOverlap(cookingTimers.firstMatch, app.buttons["Previous step"], "step \(step)")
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
        XCTAssertTrue(cookingTimers.firstMatch.exists)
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
        XCTAssertTrue(cookingTimers.firstMatch.waitForExistence(timeout: 3))
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Leave cooking?"].waitForExistence(timeout: 3)); snap("quit-1-dialog")
        confirmStop()
        assertNotInProgress(); snap("quit-2-stopped")
        XCTAssertTrue(pill.exists, "the other recipe's timers must survive")

        startCooking()
        XCTAssertTrue(app.staticTexts["Gather ingredients"].exists, "should start from the beginning")
        next()
        XCTAssertTrue(app.staticTexts["Step 1 of 4"].waitForExistence(timeout: 3))
        XCTAssertFalse(cookingTimers.firstMatch.exists, "the stopped timer is still there")
        XCTAssertTrue(button(containing: "Start 8 min timer").exists)
        app.buttons["Close"].firstMatch.tap(); confirmStop()

        relaunch(["-noPermission", "-recipe", soup])
        assertNotInProgress()
        XCTAssertTrue(pill.waitForExistence(timeout: 3))
        pill.tap()
        XCTAssertTrue(cookingTimers.element(boundBy: 1).waitForExistence(timeout: 5), "both of the other timers should run")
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
        field.tap(); field.typeText("soup"); snap("1-keyboard")
        // The system hides the accessory behind the keyboard; if it is visible at all it must not cover the field.
        if pill.isHittable { assertNoOverlap(pill, field, "search field"); assertNoOverlap(pill, app.keyboards.firstMatch, "keyboard") }
    }

    // MARK: One timer and several

    /// One wide capsule for one timer, tiles that share the width for more, soonest first.
    func testOneTimerThenSeveral() {
        launch(["-resetCooking", "-noPermission", "-recipe", soup])
        startCooking(); next()
        button(containing: "Start 8 min timer").tap()
        XCTAssertTrue(cookingTimers.firstMatch.waitForExistence(timeout: 3))
        XCTAssertEqual(cookingTimers.count, 1)
        let alone = cookingTimers.firstMatch.frame.width
        XCTAssertGreaterThan(alone, 300)
        snap("timers-1-one")
        next(); next()
        button(containing: "Start 20 min timer").tap()
        XCTAssertTrue(cookingTimers.element(boundBy: 1).waitForExistence(timeout: 3))
        // The timers slide into place, so give them a moment.
        poll(timeout: 3) { cookingTimers.firstMatch.frame.width < alone / 2 + 1 }
        XCTAssertLessThan(cookingTimers.firstMatch.frame.width, alone / 2 + 1)
        XCTAssertEqual(cookingTimers.firstMatch.frame.width, cookingTimers.element(boundBy: 1).frame.width, accuracy: 1)
        snap("timers-2-two")
        app.buttons["Previous step"].tap()
        button(containing: "Start 1 min timer").tap()
        XCTAssertTrue(cookingTimers.element(boundBy: 2).waitForExistence(timeout: 3))
        XCTAssertTrue(poll(timeout: 3) { [", 0:", ", 1:00"].contains { cookingTimers.firstMatch.label.contains($0) } },
                      "soonest should be first: \(cookingTimers.firstMatch.label)")
        snap("timers-3-three")
    }

    func testTappingTimerGoesToItsStep() {
        launch(["-resetCooking", "-noPermission", "-recipe", soup])
        startCooking(); next()
        button(containing: "Start 8 min timer").tap()
        next(); next()
        assertStep(3)
        cookingTimers.firstMatch.tap()
        assertStep(1)
    }

    func testCancelOnTheStep() {
        launch(["-resetCooking", "-noPermission", "-recipe", soup])
        startCooking(); next()
        button(containing: "Start 8 min timer").tap()
        let cancel = app.buttons["step-timer-cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 3))
        XCTAssertEqual(cancel.label, "Cancel timer")
        XCTAssertGreaterThanOrEqual(cancel.frame.height, 56)
        cancel.tap()
        XCTAssertTrue(button(containing: "Start 8 min timer").waitForExistence(timeout: 3))
        XCTAssertFalse(cookingTimers.firstMatch.exists)
    }

    func testCancelByHoldingTimer() {
        launch(["-resetCooking", "-noPermission", "-recipe", soup])
        startCooking(); next()
        button(containing: "Start 8 min timer").tap()
        next()
        assertStep(2)
        cookingTimers.firstMatch.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Go to step 1"].waitForExistence(timeout: 3)); snap("hold-1-menu")
        app.buttons["Cancel timer"].firstMatch.tap()
        XCTAssertTrue(cookingTimers.firstMatch.waitForNonExistence(timeout: 3))
        assertStep(2)
    }

    /// The recipe page: a running step's chip opens that step, and holding the lone pill cancels.
    func testRunningTimerOnRecipePage() {
        launch(["-resetCooking", "-noPermission", "-recipe", soup])
        let chip = app.buttons["Start 8 min timer"]
        scrollTo(chip)
        chip.tap()
        let running = app.buttons["8 min timer running"]
        XCTAssertTrue(running.waitForExistence(timeout: 3)); XCTAssertTrue(pill.exists); snap("page-1-running")
        running.tap()
        assertStep(1)
        XCTAssertEqual(cookingTimers.count, 1, "a second tap must not start another timer")
        app.buttons["Close"].firstMatch.tap(); app.buttons["Save and Leave"].tap()
        XCTAssertTrue(pill.waitForExistence(timeout: 3))
        pill.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Cancel timer"].waitForExistence(timeout: 3)); snap("page-2-pill-menu")
        app.buttons["Cancel timer"].firstMatch.tap()
        XCTAssertTrue(pill.waitForNonExistence(timeout: 3))
    }

    // MARK: Outside the app
    // Alarm permission can't be reset in a simulator. These need an install where it was never refused.

    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    /// Starts the soup's one minute timer as a system alarm, so that its own step shows it.
    private func launchWithAlarm() {
        launch(["-resetCooking", "-recipe", soup, "-timer", "60", "-cook", "2"])
        let allow = springboard.buttons["Allow"]
        if allow.waitForExistence(timeout: 8) { snap("alarm-0-permission"); allow.tap() }
        XCTAssertTrue(cookingTimers.firstMatch.waitForExistence(timeout: 5))
        sleep(2)
    }

    /// The system can take many seconds to draw the timer, and before that a touch does nothing or only opens the app.
    /// The island is wider then: black beside its usual place, where there is otherwise wallpaper.
    private func waitForTimerInIsland() {
        let shown = poll(timeout: 25) {
            let image = XCUIScreen.main.screenshot().image, scale = CGFloat(image.cgImage!.width) / image.size.width
            let beside = CGRect(x: image.size.width / 2 - 86, y: 28, width: 4, height: 4)
            var pixel: [UInt8] = [255]
            CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1, space: CGColorSpaceCreateDeviceGray(),
                      bitmapInfo: CGImageAlphaInfo.none.rawValue)!
                .draw(image.cgImage!.cropping(to: beside.applying(CGAffineTransform(scaleX: scale, y: scale)))!, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return pixel[0] < 10
        }
        XCTAssertTrue(shown, "no timer in the Dynamic Island")
    }

    private func expandIsland() {
        waitForTimerInIsland()
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: 30)).press(forDuration: 1.5)
        sleep(1)
    }

    /// Ringing with the app in front: the system's own alert, and nothing of ours on top of it.
    func testSystemAlarmRingsOverTheApp() {
        launchWithAlarm()
        // It survives a relaunch: the app must not take a registered alarm for a stopped one.
        relaunch(["-recipe", soup, "-cook", "2"])
        XCTAssertTrue(app.staticTexts["1 min timer running"].waitForExistence(timeout: 5), "timer lost on relaunch")
        XCTAssertTrue(app.staticTexts["Timer done"].waitForExistence(timeout: 70), "never rang")
        sleep(2); snap("alarm-5-alert-over-app")
        XCTAssertFalse(app.buttons["Stop"].exists, "the app must not add its own banner to the system's alert")
        stopSystemAlert()
        XCTAssertTrue(button(containing: "Start 1 min timer").waitForExistence(timeout: 8), "stopped outside, still in the app")
        snap("alarm-6-stopped")
    }

    /// Outside the app: the countdown, and the alert on a locked screen.
    func testSystemAlarmOnTheLockScreen() {
        launchWithAlarm()
        XCUIDevice.shared.press(.home); sleep(2); snap("alarm-1-home")
        if !isPad { expandIsland(); snap("alarm-2-expanded"); XCUIDevice.shared.press(.home) }
        sleep(1)
        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton")); sleep(1)
        XCUIDevice.shared.press(.home); sleep(2); snap("alarm-3-lock-screen")
        let slider = lockedStop
        XCTAssertTrue(slider.waitForExistence(timeout: 70), "no system alert")
        sleep(1); snap("alarm-4-alert-locked")
        if isPad { slider.tap() } else {
            // "slide to stop": the knob sits at the left end of the button.
            slider.coordinate(withNormalizedOffset: CGVector(dx: 0.14, dy: 0.5))
                .press(forDuration: 0.1, thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: 1.1, dy: 0.5)))
        }
        sleep(2)
        XCUIDevice.shared.press(.home); sleep(1)
        app.activate()
        XCTAssertTrue(button(containing: "Start 1 min timer").waitForExistence(timeout: 8), "stopped on the lock screen, still in the app")
    }

    /// Unlocking from the alert leaves the alarm ringing with nothing of the system's over the app.
    func testUnlockingWhileRingingLeavesAStopInTheApp() {
        launchWithAlarm()
        XCUIDevice.shared.press(.home); sleep(1)
        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton")); sleep(1)
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(lockedStop.waitForExistence(timeout: 70), "no system alert")
        sleep(1); XCUIDevice.shared.press(.home); sleep(1)
        app.activate()
        let stop = app.buttons["Stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 8), "still ringing and no way to stop it")
        sleep(1); snap("alarm-8-unlocked")
        stop.tap()
        XCTAssertTrue(button(containing: "Start 1 min timer").waitForExistence(timeout: 8))
    }

    /// The full screen alert of a locked device: a slider on iPhone, a plain button on iPad.
    private var lockedStop: XCUIElement {
        springboard.buttons.matching(NSPredicate(format: "identifier ENDSWITH '-FullScreen'")).firstMatch
    }

    private func stopSystemAlert() {
        let stop = springboard.buttons.matching(NSPredicate(format: "label IN {'Stop', 'Close', 'xmark', 'Dismiss'}")).firstMatch
        if !stop.waitForExistence(timeout: 3) { print(springboard.debugDescription) }
        XCTAssertTrue(stop.exists, "no way to stop the alert")
        stop.tap()
        sleep(1)
    }

    func testTappingLiveActivityOpensTheStep() throws {
        try XCTSkipIf(isPad, "no Dynamic Island")
        launch(["-resetCooking", "-recipe", soup, "-timer", "60"])
        let allow = springboard.buttons["Allow"]
        if allow.waitForExistence(timeout: 5) { allow.tap() }
        XCTAssertTrue(pill.waitForExistence(timeout: 5)); sleep(2)
        XCUIDevice.shared.press(.home)
        waitForTimerInIsland()
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: -60, dy: 30)).tap()
        assertStep(2)
    }

    func testCancelFromLiveActivity() throws {
        try XCTSkipIf(isPad, "no Dynamic Island")
        launchWithAlarm()
        XCUIDevice.shared.press(.home)
        expandIsland()
        let cancel = springboard.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 5), "no cancel button on the Live Activity")
        snap("alarm-7-cancel-button")
        cancel.tap(); sleep(2)
        app.activate()
        XCTAssertTrue(button(containing: "Start 1 min timer").waitForExistence(timeout: 8), "cancelled outside, still in the app")
    }

    func testNotificationFiresInBackground() {
        // As when alarms are refused: an ordinary notification instead.
        launch(["-resetCooking", "-noAlarms", "-recipe", soup, "-timer", "20"])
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
