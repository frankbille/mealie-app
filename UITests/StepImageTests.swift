import XCTest

/// Pictures inside steps, the Synchronization settings and the indicator. Needs the recipe that
/// `scripts/seed_dev_server.py --step-images` creates.
@MainActor
final class StepImageTests: UITestCase {
    private let bread = "folded-flatbread-with-pictures"

    private var pictures: XCUIElementQuery { app.descendants(matching: .any).matching(identifier: "step-image") }

    func testPicturesOnRecipePageAndWhileCooking() {
        launch(["-resetCooking", "-noPermission", "-recipe", bread])
        XCTAssertTrue(app.staticTexts["Steps"].firstMatch.waitForExistence(timeout: 10))
        let first = pictures.firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10), "no picture in the steps")
        XCTAssertFalse(text(containing: "<img").exists || text(containing: "api/media").exists, "markup on screen")
        scrollTo(first)
        app.swipeUp()
        sleep(1); snap("1-recipe-steps")
        let folded = app.buttons["Folded dough"].firstMatch
        scrollTo(folded)
        XCTAssertTrue(folded.exists, "markdown picture with its alt text missing")
        sleep(1); snap("2-recipe-portrait")
        folded.tap()
        XCTAssertTrue(app.images["enlarged-image"].waitForExistence(timeout: 5), "picture did not open large")
        snap("3-enlarged")
        app.buttons["Close"].firstMatch.tap()

        startCooking(); next()
        XCTAssertTrue(app.staticTexts["Step 1 of 3"].waitForExistence(timeout: 3))
        XCTAssertTrue(pictures.firstMatch.waitForExistence(timeout: 10), "no picture while cooking")
        sleep(1); snap("4-cooking-step")
        next(); next()
        XCTAssertTrue(app.staticTexts["Step 3 of 3"].waitForExistence(timeout: 3))
        sleep(1); snap("5-cooking-picture-only")
        XCTAssertTrue(pictures.firstMatch.exists, "a step with only a picture must show it")
        XCTAssertFalse(app.staticTexts["This step has no text."].exists)
    }

    /// A picture that has been seen stays without a connection.
    func testSeenPicturesWorkOffline() {
        launch(["-resetCooking", "-noPermission", "-recipe", bread])
        scrollTo(pictures.firstMatch)
        XCTAssertTrue(pictures.firstMatch.waitForExistence(timeout: 10))
        relaunch(["-resetCooking", "-noPermission", "-offline", "-recipe", bread])
        XCTAssertTrue(app.staticTexts["Steps"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(pictures.firstMatch.waitForExistence(timeout: 5), "picture gone offline")
    }

    func testSynchronizationSettings() {
        launch(["-resetCooking", "-noPermission"])
        app.buttons["Settings"].firstMatch.tap()
        let images = app.switches["Sync Images"].firstMatch
        XCTAssertTrue(images.waitForExistence(timeout: 5))
        for label in ["Synchronization", "Status", "Last Synced", "Storage Used", "Sync Now"] {
            XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", label)).firstMatch.exists, "missing \(label)")
        }
        XCTAssertFalse(app.staticTexts["OFFLINE"].exists || app.switches["Download All Photos"].exists)
        sleep(2); snap("1-settings")
        // Off and on again, so the setting is left as it was.
        let was = images.value as? String
        images.switches.firstMatch.tap()
        XCTAssertNotEqual(images.value as? String, was)
        images.switches.firstMatch.tap()
        XCTAssertEqual(images.value as? String, was)

        relaunch(["-resetCooking", "-noPermission", "-screen", "settings"] + Self.danish)
        XCTAssertTrue(app.switches["Synkroniser billeder"].waitForExistence(timeout: 10))
        sleep(2); snap("2-settings-danish")
    }

    func testIndicatorWhileImagesDownload() {
        launch(["-resetCooking", "-noPermission", "-slowSync"])
        let indicator = app.buttons["Synchronizing"].firstMatch
        XCTAssertTrue(indicator.waitForExistence(timeout: 15), "no indicator while synchronizing")
        sleep(3); snap("1-indicator")
        indicator.tap()
        let status = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Downloading images'")).firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 15), "settings do not show the download")
        snap("2-settings-downloading")
        // Switching image sync off stops the download and the indicator.
        let images = app.switches["Sync Images"].firstMatch
        images.switches.firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Up to date'")).firstMatch.waitForExistence(timeout: 15))
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(indicator.waitForNonExistence(timeout: 5), "indicator stayed")
        app.buttons["Settings"].firstMatch.tap()
        images.switches.firstMatch.tap()
        XCTAssertEqual(images.value as? String, "1")
    }
}
