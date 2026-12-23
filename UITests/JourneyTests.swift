import XCTest

/// Real journeys against the dev server from docs/ARCHITECTURE.md. Each test signs in through the UI when needed.
@MainActor
final class JourneyTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws { continueAfterFailure = false }

    private func snap(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name; shot.lifetime = .keepAlways
        add(shot)
    }

    private func launchSignedIn() {
        app.launch()
        let server = app.textFields.firstMatch
        let library = app.navigationBars["Recipes"]
        let deadline = Date.now + 15
        while !server.exists, !library.exists, Date.now < deadline { usleep(200_000) }
        if server.exists {
            snap("signin-1")
            server.tap()
            if let old = server.value as? String, old.hasPrefix("http") {
                server.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count))
            }
            server.typeText("localhost:9925\n")
            let password = app.secureTextFields.firstMatch
            XCTAssertTrue(password.waitForExistence(timeout: 15), "server was not recognised")
            snap("signin-2")
            app.textFields.firstMatch.tap()
            app.textFields.firstMatch.typeText("changeme@example.com")
            password.tap()
            password.typeText("MyPassword\n")
        }
        XCTAssertTrue(library.waitForExistence(timeout: 20), "library did not open")
        dismissSavePasswordPrompt()
    }

    private func dismissSavePasswordPrompt() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for host in [app, springboard] where host.buttons["Not Now"].waitForExistence(timeout: 2) { host.buttons["Not Now"].tap() }
    }

    private func card(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", name)).firstMatch
    }

    private func openSearch(_ text: String) {
        app.buttons["Search"].firstMatch.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(text)
    }

    func testSignInSearchAndCook() {
        launchSignedIn()
        sleep(4); snap("library")
        openSearch("lentil")
        let recipe = card("Red Lentil")
        XCTAssertTrue(recipe.waitForExistence(timeout: 10))
        snap("search")
        recipe.tap()
        let cook = card("cooking")
        XCTAssertTrue(cook.waitForExistence(timeout: 5))
        sleep(2); snap("recipe-top")
        app.swipeUp(); sleep(1); snap("recipe-ingredients")
        app.swipeUp(); sleep(1); snap("recipe-steps")
        cook.tap()
        sleep(2); snap("cook-gather")
        for page in 1...3 {
            let next = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Next' OR label CONTAINS[c] 'Start' OR label CONTAINS[c] 'first step'")).firstMatch
            guard next.exists, next.isHittable else { break }
            next.tap(); sleep(1); snap("cook-\(page)")
        }
    }

    func testBrowse() {
        launchSignedIn()
        sleep(2)
        app.swipeUp(velocity: .fast); sleep(1); snap("library-scrolled")
        app.buttons["Favorites"].firstMatch.tap(); sleep(1); snap("favorites")
        app.buttons["Cookbooks"].firstMatch.tap(); sleep(1); snap("cookbooks")
        app.buttons["Settings"].firstMatch.tap(); sleep(2); snap("settings")
    }
}
