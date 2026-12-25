import XCTest

/// Shared helpers: real sign-in against the dev server, screenshots, common lookups.
@MainActor
class UITestCase: XCTestCase {
    let app = XCUIApplication()
    private static var sessionChecked = false
    /// The assertions are written in English, whatever the simulator is set to.
    static let english = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
    static let danish = ["-AppleLanguages", "(da)", "-AppleLocale", "da_DK"]
    var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    override func setUp() async throws { continueAfterFailure = false }

    /// Waits until the screen stands still, so that a transition is not caught halfway.
    func snap(_ name: String) {
        var screen = XCUIScreen.main.screenshot(), previous: Data?
        for _ in 0..<8 where screen.pngRepresentation != previous {
            previous = screen.pngRepresentation
            usleep(100_000)
            screen = XCUIScreen.main.screenshot()
        }
        let shot = XCTAttachment(screenshot: screen)
        shot.name = name; shot.lifetime = .keepAlways
        add(shot)
    }

    /// Launches with debug arguments and signs in through the UI if this simulator has no (valid) session yet.
    func launch(_ arguments: [String] = [], file: StaticString = #filePath, line: UInt = #line) {
        if !Self.sessionChecked {
            // Debug arguments can hide the library, and with it the "Sign in again" banner; look once, plainly.
            Self.sessionChecked = true
            open(["-noPermission"], file: file, line: line)
            if button(containing: "Sign in again").waitForExistence(timeout: 3) { signOut(); signIn(); dismissSavePasswordPrompt() }
            app.terminate()
        }
        open(arguments, file: file, line: line)
    }

    private func open(_ arguments: [String], file: StaticString, line: UInt) {
        // Sort order is persisted by the app; pin it so tests do not depend on what a previous run chose.
        let language = arguments.contains("-AppleLanguages") ? [] : Self.english
        app.launchArguments = arguments + language + ["-librarySort", "recentlyAdded"]
        app.launch()
        let server = app.textFields.firstMatch, bar = app.navigationBars.firstMatch
        poll(timeout: 20) { server.exists || bar.exists }
        if server.exists { signIn(); dismissSavePasswordPrompt() }
        XCTAssertTrue(bar.waitForExistence(timeout: 20), "nothing opened after launch", file: file, line: line)
    }

    func relaunch(_ arguments: [String] = []) {
        app.terminate()
        launch(arguments)
    }

    /// Enters the server address and waits for the sign-in methods.
    func connect() {
        let server = app.textFields.firstMatch
        server.tap()
        if let old = server.value as? String, old.hasPrefix("http") {
            server.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count))
        }
        server.typeText("localhost:9925\n")
        let password = app.secureTextFields.firstMatch
        XCTAssertTrue(password.waitForExistence(timeout: 15), "server was not recognised")
    }

    func signIn() {
        connect()
        let password = app.secureTextFields.firstMatch
        app.textFields.firstMatch.tap()
        app.textFields.firstMatch.typeText("changeme@example.com")
        password.tap()
        password.typeText("MyPassword\n")
        XCTAssertTrue(app.navigationBars["Recipes"].waitForExistence(timeout: 25), "library did not open")
    }

    func signOut() {
        // A timer left ringing by an earlier test covers the navigation bar.
        while app.buttons["Stop"].firstMatch.exists { app.buttons["Stop"].firstMatch.tap(); usleep(500_000) }
        app.buttons["Settings"].firstMatch.tap()
        let out = app.buttons["Sign Out"].firstMatch
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10), "settings did not open")
        for _ in 0..<5 where !(out.exists && out.isHittable) { app.swipeUp() }
        out.tap()
        sleep(1)
        let confirm = app.buttons.matching(NSPredicate(format: "label == 'Sign Out'")).allElementsBoundByIndex.reversed().first { $0.isHittable }
        XCTAssertNotNil(confirm, "no confirmation dialog")
        confirm?.tap()
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 10))
    }

    /// The system offers to save the password a moment after signing in with it, but not every time.
    private func dismissSavePasswordPrompt() {
        let prompts = [app, XCUIApplication(bundleIdentifier: "com.apple.springboard")].map { $0.buttons["Not Now"] }
        poll(timeout: 4) { prompts.contains { $0.exists } }
        prompts.first { $0.exists }?.tap()
    }

    func button(containing text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@ AND NOT label BEGINSWITH 'Timer,'", text)).firstMatch
    }

    func text(containing text: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch
    }

    func tapTab(_ name: String) {
        let tab = app.tabBars.buttons[name].firstMatch
        (tab.exists ? tab : app.buttons[name].firstMatch).tap()
    }

    func scrollTo(_ element: XCUIElement, maxSwipes: Int = 8) {
        var swipes = 0
        while !(element.exists && element.isHittable), swipes < maxSwipes { app.swipeUp(); swipes += 1 }
    }

    /// Opens a recipe from the library (Recipes tab) through search.
    func openRecipeBySearch(_ query: String, card: String) {
        tapTab("Search")
        let field = app.searchFields.firstMatch
        if !field.waitForExistence(timeout: 3) { app.navigationBars["Search"].buttons["Search"].tap() }
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap(); field.typeText(query)
        let result = button(containing: card)
        XCTAssertTrue(result.waitForExistence(timeout: 10), "\(card) not found")
        sleep(1)
        result.tap()
    }

    /// Enters the preparation view with the big button on the recipe page.
    func startCooking() {
        let start = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Start cooking' OR label BEGINSWITH 'Continue cooking'")).firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 8), "no cooking button")
        start.tap()
        let page = app.staticTexts.matching(NSPredicate(format: "label == 'Gather ingredients' OR label MATCHES 'Step [0-9]+ of [0-9]+'")).firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 5), "cooking did not open")
    }

    func next() { app.buttons.matching(NSPredicate(format: "label IN {'Next step','Start cooking','Finish'}")).firstMatch.tap() }

    func assertNoOverlap(_ a: XCUIElement, _ b: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        guard a.exists, b.exists else { return }
        XCTAssertFalse(a.frame.intersects(b.frame), "\(what): \(a.frame) overlaps \(b.frame)", file: file, line: line)
    }

    /// "25 recipes" above the library grid.
    var recipeCount: XCUIElement { app.staticTexts.matching(NSPredicate(format: "label MATCHES '[0-9]+ recipes'")).firstMatch }

    /// The running timers in the preparation view, soonest first.
    var cookingTimers: XCUIElementQuery { app.buttons.matching(identifier: "cooking-timer") }

    var pill: XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Timer,'")).firstMatch }
}

/// Looks at once and then five times a second, until the condition holds or the time is up.
@MainActor @discardableResult
func poll(timeout: TimeInterval, until condition: () -> Bool) -> Bool {
    let deadline = Date.now + timeout
    while !condition() {
        guard Date.now < deadline else { return false }
        usleep(200_000)
    }
    return true
}

/// These take the place of XCTest's own in all tests. Those wait a second before the first look, and between looks,
/// also for something that is already on screen.
extension XCUIElement {
    @nonobjc func waitForExistence(timeout: TimeInterval) -> Bool { poll(timeout: timeout) { exists } }
    @nonobjc func waitForNonExistence(timeout: TimeInterval) -> Bool { poll(timeout: timeout) { !exists } }
}
