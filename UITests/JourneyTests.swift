import XCTest

/// Smoke journeys: sign in, search, open, cook, browse.
@MainActor
final class JourneyTests: UITestCase {
    func testSignInSearchAndCook() {
        launch(["-resetCooking", "-noPermission"])
        sleep(3); snap("library")
        openRecipeBySearch("lentil", card: "Red Lentil")
        sleep(2); snap("recipe-top")
        app.swipeUp(); snap("recipe-ingredients")
        app.swipeUp(); snap("recipe-steps")
        startCooking(); snap("cook-gather")
        for page in 1...3 { next(); snap("cook-\(page)") }
    }

    func testBrowse() {
        launch(["-noPermission"])
        sleep(2)
        app.swipeUp(velocity: .fast); snap("library-scrolled")
        tapTab("Favorites"); snap("favorites")
        tapTab("Cookbooks"); snap("cookbooks")
        app.buttons["Settings"].firstMatch.tap(); sleep(2); snap("settings")
    }
}
