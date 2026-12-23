import XCTest

/// Browsing: scaling, favorites, filters, cookbooks, structured Danish recipes.
@MainActor
final class LibraryTests: UITestCase {
    func testScalingServingsChangesQuantitiesEverywhere() {
        launch(["-resetCooking", "-noPermission", "-recipe", "red-lentil-and-tomato-soup"])
        // Plain text on the recipe page; only the preparation view has ingredients to check off.
        let oil = text(containing: "olive oil")
        _ = oil.waitForExistence(timeout: 5)
        scrollTo(oil)
        let before = oil.label
        for _ in 0..<4 { app.buttons["More servings"].tap() }
        let after = oil.label
        XCTAssertFalse(button(containing: "olive oil").exists, "ingredients on the recipe page should not be tappable")
        XCTAssertNotEqual(before, after, "quantity unchanged after doubling servings"); snap("1-scaled-recipe")
        XCTAssertTrue(after.contains("2 tablespoons"), "expected doubled oil, got \(after)")
        app.swipeDown(velocity: .fast); app.swipeDown(velocity: .fast)
        startCooking()
        XCTAssertTrue(text(containing: "For 8 servings").waitForExistence(timeout: 3), "gather page should show 8 servings")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'olive oil' AND label CONTAINS '2 tablespoons'")).firstMatch.exists)
        snap("2-scaled-gather")
        next()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS '2 tablespoons'")).firstMatch.waitForExistence(timeout: 3), "step ingredients not scaled")
        snap("3-scaled-step")
    }

    /// The recipe page and an interrupted cooking session must never disagree about quantities.
    func testServingsStayInStepWithCookingInProgress() {
        let recipe = ["-noPermission", "-recipe", "red-lentil-and-tomato-soup"]
        func oil(_ amount: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label CONTAINS 'olive oil' AND label CONTAINS %@", amount)).firstMatch
        }
        launch(["-resetCooking"] + recipe)
        XCTAssertTrue(app.buttons["More servings"].waitForExistence(timeout: 8))
        scrollTo(app.buttons["More servings"])
        for _ in 0..<4 { app.buttons["More servings"].tap() }
        startCooking(); next()
        XCTAssertTrue(oil("2 tablespoons").waitForExistence(timeout: 3))

        relaunch(recipe)
        let listed = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'olive oil' AND label CONTAINS '2 tablespoons'")).firstMatch
        XCTAssertTrue(listed.waitForExistence(timeout: 8), "recipe page forgot the servings being cooked")
        scrollTo(app.buttons["Fewer servings"])
        for _ in 0..<4 { app.buttons["Fewer servings"].tap() }
        startCooking()
        XCTAssertTrue(oil("1 tablespoon").waitForExistence(timeout: 3), "continuing ignored the new servings")
        XCTAssertFalse(oil("2 tablespoons").exists)
    }

    func testFavoriteAppearsInFavorites() {
        launch(["-resetCooking", "-noPermission", "-recipe", "red-lentil-and-tomato-soup"])
        let add = app.buttons["Add to favorites"], remove = app.buttons["Remove from favorites"]
        if remove.waitForExistence(timeout: 3) { remove.tap() }
        add.tap(); sleep(1)
        XCTAssertTrue(remove.exists)
        app.navigationBars.buttons.firstMatch.tap()
        tapTab("Favorites")
        let card = button(containing: "Red Lentil")
        XCTAssertTrue(card.waitForExistence(timeout: 5), "favorite missing from Favorites"); snap("1-favorites")
        card.tap()
        remove.tap()   // leave the server as found
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertFalse(button(containing: "Red Lentil").waitForExistence(timeout: 2), "unfavorited recipe should leave Favorites")
    }

    func testFilterByCategoryShowsChipsAndCounts() {
        launch(["-noPermission"])
        XCTAssertTrue(recipeCount.waitForExistence(timeout: 20))
        sleep(3) // a first sync may still be adding recipes
        let total = recipeCount.label
        app.buttons["Filter"].tap()
        let soup = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Soup'")).firstMatch
        XCTAssertTrue(soup.waitForExistence(timeout: 3)); snap("1-filter-sheet")
        let count = soup.label.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
        soup.tap()
        app.buttons["Done"].tap()
        let chip = app.buttons["Remove filter Soup"]
        XCTAssertTrue(chip.waitForExistence(timeout: 3)); snap("2-chip")
        XCTAssertTrue(app.staticTexts["\(count) recipes"].waitForExistence(timeout: 3), "count should be \(count)")
        chip.tap()
        XCTAssertTrue(app.staticTexts[total].waitForExistence(timeout: 3), "full count restored")
    }

    func testCookbooksOpen() {
        launch(["-noPermission"])
        tapTab("Cookbooks")
        let first = app.buttons.matching(NSPredicate(format: "label CONTAINS 'recipe'")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5)); snap("1-cookbooks")
        let label = first.label
        first.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label MATCHES '\\\\d+ recipes?'")).firstMatch.waitForExistence(timeout: 5), "cookbook \(label) shows no list")
        snap("2-cookbook")
    }

    func testCombinedDanishTimerIsOneChip() {
        launch(["-noPermission", "-recipe", "ovnbagte-kyllingelar-med-kartofler-og-timian"])
        let chip = app.buttons["Start 1 h 15 min timer"]
        scrollTo(chip, maxSwipes: 12)
        XCTAssertTrue(chip.exists, "combined 1 time og 15 minutter should be one chip"); snap("1-danish-chip")
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == 'Start 1 h timer'")).count, 0)
    }
}
