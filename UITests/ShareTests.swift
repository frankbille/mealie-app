import XCTest

/// Sharing sends Mealie's own public link through the system share sheet.
@MainActor
final class ShareTests: UITestCase {
    private let soup = "red-lentil-and-tomato-soup"
    private var shareSheet: XCUIElement { app.otherElements["ActivityListView"].firstMatch }

    func testShareCreatesMealieLink() {
        launch(["-resetCooking", "-noPermission", "-recipe", soup])
        let share = app.navigationBars.buttons["Share"]
        XCTAssertTrue(share.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Open original recipe"].exists)
        share.tap()
        XCTAssertTrue(shareSheet.waitForExistence(timeout: 15), "no share sheet")
        sleep(2); snap("share-recipe-page")
    }

    func testShareFromGridContextMenu() {
        launch(["-resetCooking", "-noPermission"])
        let card = button(containing: "Red Lentil")
        XCTAssertTrue(recipeCount.waitForExistence(timeout: 20))
        scrollTo(card)
        card.press(forDuration: 1.2)
        XCTAssertFalse(app.buttons["Open in Browser"].exists)
        app.buttons["Share"].firstMatch.tap()
        XCTAssertTrue(shareSheet.waitForExistence(timeout: 15), "no share sheet")
        sleep(2); snap("share-context-menu")
    }

    func testShareOfflineExplains() {
        launch(["-offline", "-resetCooking", "-noPermission", "-recipe", soup])
        let share = app.navigationBars.buttons["Share"]
        XCTAssertTrue(share.waitForExistence(timeout: 8))
        share.tap()
        XCTAssertTrue(app.alerts["Couldn't share recipe"].waitForExistence(timeout: 15)); snap("share-offline")
    }
}
