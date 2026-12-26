import XCTest

/// Only shows that the app starts, that its main screens open and that cooking works, on the app's built-in sample recipes.
/// What the app decides is tested without a simulator, in Packages/MealieKit/Tests.
@MainActor
final class SmokeTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws { continueAfterFailure = false }

    /// The app as it is installed: it asks for the server, or shows the library where somebody has signed in before.
    func testFirstLaunch() {
        launch([])
        let opened = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == 'Welcome to Mealie' OR identifier == 'Recipes'")).firstMatch
        expect(opened, timeout: 60); snap("1-first-launch")
    }

    func testBrowseAndCook() {
        launch(["-preview", "-noPermission", "-resetCooking"])
        let card = button("CONTAINS", "Rigatoni")
        expect(card, timeout: 60); snap("1-library")
        for tab in ["Favorites", "Cookbooks", "Recipes"] { open(tab: tab) }
        app.buttons["Settings"].firstMatch.tap()
        expect(app.navigationBars["Settings"]); snap("2-settings")
        app.buttons["Done"].firstMatch.tap()

        card.tap()
        let start = button("BEGINSWITH", "Start cooking")
        expect(start); snap("3-recipe")
        start.tap()
        expect(app.staticTexts["Gather ingredients"]); snap("4-gather")
        next()
        let timer = button("CONTAINS", "Start 2 min timer")
        expect(app.staticTexts["Step 1 of 3"]); expect(timer)
        timer.tap()
        expect(app.buttons["cooking-timer"].firstMatch); snap("5-step-with-timer")
        for step in 2...3 { next(); expect(app.staticTexts["Step \(step) of 3"]) }
        next()
        expect(app.staticTexts["Enjoy your meal!"]); snap("6-done")
        app.buttons["Close"].firstMatch.tap()
        expect(start)
        app.navigationBars.buttons.firstMatch.tap()
        open(tab: "Search") // last, because iPhone puts the other tabs away while searching
    }

    // MARK: Helpers

    private func launch(_ arguments: [String]) {
        app.launchArguments = arguments + ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
    }

    private func open(tab: String) {
        let inBar = app.tabBars.buttons[tab].firstMatch // on iPad there is no tab bar
        (inBar.exists ? inBar : app.buttons[tab].firstMatch).tap()
        expect(app.navigationBars[tab])
    }

    private func next() { app.buttons.matching(NSPredicate(format: "label IN {'Start cooking', 'Next step', 'Finish'}")).firstMatch.tap() }

    private func button(_ how: String, _ text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label \(how) %@", text)).firstMatch
    }

    private func expect(_ element: XCUIElement, timeout: TimeInterval = 15, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "missing \(element)", line: line)
    }

    private func snap(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name; shot.lifetime = .keepAlways
        add(shot)
    }
}
