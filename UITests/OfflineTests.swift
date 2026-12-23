import XCTest

/// `-offline` makes every request fail at the transport level while the server keeps running.
@MainActor
final class OfflineTests: UITestCase {
    func testEverythingWorksWithoutServer() {
        launch(["-offline", "-noPermission"])
        XCTAssertTrue(app.staticTexts["37 recipes"].waitForExistence(timeout: 5), "library lost offline")
        // A sync right after a successful one is skipped, so ask for one.
        app.typeKey("r", modifierFlags: .command)
        sleep(3); snap("0-after-refresh")
        XCTAssertTrue(app.descendants(matching: .any)["Offline"].firstMatch.waitForExistence(timeout: 20), "offline indicator missing"); snap("1-library-offline")
        XCTAssertFalse(button(containing: "Sign in again").exists, "being offline must not ask to sign in")
        let card = button(containing: "Gul karrypasta")
        XCTAssertTrue(card.waitForExistence(timeout: 5)); card.tap()
        XCTAssertTrue(button(containing: "cooking").waitForExistence(timeout: 5), "recipe body missing offline")
        sleep(2); snap("2-recipe-offline")
        startCooking(); next(); sleep(1); snap("3-cooking-offline")
    }
}
