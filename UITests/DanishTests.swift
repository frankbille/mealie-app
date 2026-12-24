import XCTest

/// Walks the main screens in Danish; the screenshots are for spotting English or truncated text.
@MainActor
final class DanishTests: UITestCase {
    private let soup = "red-lentil-and-tomato-soup"

    private func launchDanish(_ arguments: [String] = []) {
        launch(["-resetCooking", "-noPermission"] + Self.danish + arguments)
    }

    private func expect(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.descendants(matching: .any)[label].firstMatch.waitForExistence(timeout: 5), "missing \(label)", file: file, line: line)
    }

    func testLibraryAndSettings() {
        launchDanish()
        expect("Opskrifter")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label MATCHES '[0-9]+ opskrifter'")).firstMatch.waitForExistence(timeout: 20))
        sleep(2); snap("da-1-library")
        app.buttons["Sorter"].tap(); expect("Senest tilføjet"); snap("da-2-sort")
        app.buttons["Senest tilføjet"].firstMatch.tap()
        tapTab("Favoritter"); sleep(1); snap("da-3-favorites")
        tapTab("Kogebøger"); sleep(1); snap("da-4-cookbooks")
        app.buttons["Indstillinger"].firstMatch.tap()
        for label in ["Indstillinger", "Konto", "Synkronisering", "Synkroniser nu"] { expect(label) }
        snap("da-5-settings")
        scrollTo(app.buttons["Log ud"])
        for label in ["Udseende", "Lys", "Mørk", "Log ud"] { expect(label) }
        XCTAssertTrue(button(containing: "Dansk").label.contains("Sprog"), "language row")
        snap("da-6-settings-end")
        app.buttons["Log ud"].tap(); expect("Log ud af Mealie?"); snap("da-7-sign-out")
    }

    func testSearchAndFilter() {
        launchDanish()
        app.buttons["Filtrer"].tap()
        for label in ["Kategorier", "Ryd", "OK"] { expect(label) }
        snap("da-1-filter")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Soup'")).firstMatch.tap()
        app.buttons["OK"].tap()
        expect("Fjern filteret Soup"); snap("da-2-filtered")
        tapTab("Søg")
        expect("Kategorier"); sleep(1); snap("da-3-search")
        let field = app.searchFields.firstMatch
        if !field.waitForExistence(timeout: 3) { app.navigationBars["Søg"].buttons["Søg"].tap() }
        field.tap(); field.typeText("lentil"); sleep(1); snap("da-4-results")
    }

    func testRecipeAndCooking() {
        launchDanish(["-recipe", soup])
        expect("Ingredienser")
        sleep(2); snap("da-1-recipe")
        app.swipeUp(); sleep(1); snap("da-2-ingredients")
        app.swipeUp(); sleep(1); snap("da-3-steps")
        app.swipeUp(velocity: .fast); app.swipeUp(velocity: .fast); sleep(1); snap("da-4-recipe-end")
        button(containing: "Begynd at lave mad").tap()
        expect("Find ingredienserne frem"); sleep(1); snap("da-5-gather")
        app.buttons["Alle ingredienser"].firstMatch.tap(); sleep(1); snap("da-6-all-ingredients")
        app.buttons["OK"].firstMatch.tap()
        button(containing: "Begynd at lave mad").tap()
        expect("Trin 1 af 4")
        button(containing: "Start timer på 8 min").tap()
        XCTAssertTrue(cookingTimers.firstMatch.waitForExistence(timeout: 3))
        sleep(1); snap("da-7-step")
        app.buttons["Næste trin"].tap()
        cookingTimers.firstMatch.press(forDuration: 1.2)
        expect("Gå til trin 1"); expect("Annuller timer"); sleep(1); snap("da-7b-timer-menu")
        app.buttons["Gå til trin 1"].tap()
        expect("Trin 1 af 4")
        for _ in 0..<2 { app.buttons["Næste trin"].tap() }
        button(containing: "Start timer på 20 min").tap()
        sleep(1); snap("da-7c-two-timers")
        app.buttons["Næste trin"].tap()
        app.buttons["Afslut"].tap()
        expect("Velbekomme!"); expect("Færdig"); sleep(1); snap("da-8-done")
        app.buttons["Luk"].firstMatch.tap()
        sleep(1); snap("da-9-pill")
    }

    func testStopCooking() {
        launchDanish(["-recipe", soup])
        button(containing: "Begynd at lave mad").tap()
        button(containing: "Begynd at lave mad").tap()
        expect("Trin 1 af 4")
        app.buttons["Luk"].firstMatch.tap()
        for label in ["Forlad madlavningen?", "Gem og forlad", "Stop madlavningen", "Lav videre"] { expect(label) }
        sleep(1); snap("da-1-leave-dialog")
        app.buttons["Gem og forlad"].tap()
        let stop = app.buttons["stop-cooking"]
        XCTAssertTrue(stop.waitForExistence(timeout: 5))
        XCTAssertEqual(stop.label, "Stop madlavningen")
        sleep(1); snap("da-2-recipe-page")
        stop.tap()
        expect("Stop madlavningen?"); sleep(1); snap("da-3-stop-dialog")
        app.buttons.matching(NSPredicate(format: "label == 'Stop madlavningen' AND identifier != 'stop-cooking'")).firstMatch.tap()
        XCTAssertTrue(button(containing: "Begynd at lave mad").waitForExistence(timeout: 5))
        XCTAssertFalse(stop.exists)
    }

    func testSignInScreen() {
        launch(["-noPermission", "-resetCooking"])
        signOut()
        app.terminate()
        app.launchArguments = Self.danish
        app.launch()
        expect("Velkommen til Mealie"); snap("da-1-sign-in")
        connect()
        expect("Log ind"); snap("da-2-methods")
        launch(["-noPermission"])   // signs in again for the tests that follow
    }
}
