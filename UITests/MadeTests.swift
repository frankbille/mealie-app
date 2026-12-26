import XCTest

/// Finishing a recipe registers it as made, with optional stars and a note. Everything is taken back at the end.
@MainActor
final class MadeTests: UITestCase {
    /// One each, so an iPhone and an iPad testing at the same time don't undo each other's dates on a shared server.
    private var recipe: String { isPad ? "banana-bread" : "fluffy-buttermilk-pancakes" }
    /// Opens the preparation view on the Done page.
    private var finish: [String] { ["-resetCooking", "-noPermission", "-recipe", recipe, "-cook", "99"] }

    func testFinishRateNoteAndUndo() {
        startClean()
        relaunch(finish)
        expect(app.staticTexts["Saved as made today"]); snap("1-done")
        rate(4)
        app.buttons["Add a note"].tap()
        writeNote("Less salt next time", save: "Save", snapAs: "2-note-sheet")
        expect(app.buttons["Less salt next time"]); snap("3-done-with-feedback")
        app.buttons["Close"].firstMatch.tap()

        expect(app.staticTexts["Last made today"])
        let again = app.buttons["How did it turn out?"]
        expect(again); snap("4-recipe-page")
        again.tap()
        expect(app.buttons["Less salt next time"])
        XCTAssertTrue(app.buttons["Rate 4 out of 5"].isSelected, "rating lost"); snap("5-feedback-sheet")
        takeBack(rating: 4)
        expect(app.buttons["I made this"]); snap("6-undone")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Last made today"].waitForNonExistence(timeout: 5))
        XCTAssertFalse(again.exists); snap("7-recipe-page-after-undo")
        sleep(2) // for the server
    }

    func testUndoIsNotOverruledByPaging() {
        startClean()
        relaunch(finish)
        app.buttons["Undo"].tap()
        expect(app.buttons["I made this"])
        app.buttons["Previous step"].tap()
        XCTAssertTrue(app.buttons["Finish"].waitForExistence(timeout: 3))
        next()
        expect(app.buttons["I made this"]); snap("1-still-undone")
        XCTAssertFalse(app.staticTexts["Saved as made today"].exists, "registered again")
        app.buttons["I made this"].tap()
        expect(app.staticTexts["Saved as made today"]); snap("2-registered")
        app.buttons["Undo"].tap()
        expect(app.buttons["I made this"])
        sleep(2)
    }

    func testDanish() {
        startClean()
        relaunch(finish + Self.danish)
        expect(app.staticTexts["Gemt som lavet i dag"]); sleep(1); snap("da-1-done")
        app.buttons["Giv 4 ud af 5"].tap()
        app.buttons["Tilføj en note"].tap()
        writeNote("Mindre salt næste gang", save: "Gem", snapAs: "da-2-note-sheet")
        expect(app.buttons["Mindre salt næste gang"]); sleep(1); snap("da-3-done-with-feedback")
        app.buttons["Luk"].firstMatch.tap()
        expect(app.staticTexts["Senest lavet i dag"]); sleep(1); snap("da-4-recipe-page")
        app.buttons["Hvordan blev det?"].tap()
        expect(app.buttons["Fortryd"]); sleep(1); snap("da-5-feedback-sheet")
        app.buttons["Giv 4 ud af 5"].tap()
        app.buttons["Fortryd"].tap()
        expect(app.buttons["Jeg har lavet denne"])
        app.buttons["OK"].firstMatch.tap()
        sleep(2)
    }

    /// Nothing registered or rated, whatever an interrupted run left behind.
    private func startClean() {
        launch(finish)
        expect(app.buttons["Rate 1 out of 5"])
        if app.buttons["Undo"].exists { app.buttons["Undo"].tap() }
        for stars in 1...5 where app.buttons["Rate \(stars) out of 5"].isSelected { app.buttons["Rate \(stars) out of 5"].tap() }
        sleep(1)
    }

    private func rate(_ stars: Int) {
        let star = app.buttons["Rate \(stars) out of 5"]
        XCTAssertGreaterThanOrEqual(star.frame.height, 52)
        star.tap()
        XCTAssertTrue(star.isSelected)
    }

    private func takeBack(rating: Int) {
        app.buttons["Rate \(rating) out of 5"].tap()
        XCTAssertFalse(app.buttons["Rate \(rating) out of 5"].isSelected, "a second tap should remove the rating")
        app.buttons["Undo"].tap()
    }

    private func writeNote(_ note: String, save: String, snapAs name: String) {
        let field = app.descendants(matching: .any)["made-note"].firstMatch
        expect(field)
        // No tap: the field has the focus from the start.
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5) || isPad)
        sleep(1)
        field.typeText(note)
        snap(name)
        app.buttons[save].firstMatch.tap()
    }

    private func expect(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 5), "missing \(element)", file: file, line: line)
    }
}
