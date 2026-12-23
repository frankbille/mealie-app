import XCTest

/// Key screens for visual review. Run once per appearance / text size / device; the caller names the output.
@MainActor
final class ScreenshotTests: UITestCase {
    private let soup = "red-lentil-and-tomato-soup"

    func testKeyScreens() {
        launch(["-resetCooking", "-noPermission", "-recipe", soup, "-timers", "-cook", "1"])
        // Preparation step with timers running.
        XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 5)); sleep(1); snap("3-prep-step")
        app.buttons["Close"].firstMatch.tap(); app.buttons["Save and Leave"].tap()
        sleep(1); snap("2-recipe")
        app.swipeUp(); sleep(1); snap("2b-recipe-ingredients")
        app.navigationBars.buttons.firstMatch.tap()
        sleep(1); snap("1-library")
    }

    func testIPadLandscape() throws {
        try XCTSkipUnless(isPad)
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        launch(["-resetCooking", "-noPermission"])
        sleep(2); snap("1-library-landscape")
        let entry = app.descendants(matching: .any)["Weeknight Dinners"].firstMatch
        if !entry.exists {
            app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'sidebar'")).firstMatch.tap(); sleep(1)
        }
        snap("2-sidebar")
        for name in ["Weeknight Dinners", "Soup"] { XCTAssertTrue(app.descendants(matching: .any)[name].firstMatch.exists, "sidebar lacks section entry \(name)") }
        app.launchArguments = ["-noPermission", "-recipe", soup, "-cook", "1"] + Self.english; app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 10)); sleep(1); snap("3-prep-landscape")
        XCTAssertTrue(app.staticTexts["Ingredients"].exists, "side panel expected in landscape")
        let before = app.staticTexts["Step 1 of 4"].exists
        app.windows.firstMatch.tap(); app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertTrue(before && app.staticTexts["Step 2 of 4"].waitForExistence(timeout: 3), "arrow key should advance")
        app.typeKey(.leftArrow, modifierFlags: [])
        XCTAssertTrue(app.staticTexts["Step 1 of 4"].waitForExistence(timeout: 3))
    }
}
