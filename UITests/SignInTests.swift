import XCTest

/// Every sign-in method besides the password form, which all other tests use.
/// Single sign-on needs scripts/mock_oidc.py and a server configured for it, see docs/ARCHITECTURE.md.
@MainActor
final class SignInTests: UITestCase {
    private func openSignIn() async throws {
        launch(["-noPermission", "-resetCooking"])
        signOut()
        connect()
    }

    private func requireSSO() async throws {
        let (data, _) = try await URLSession.shared.data(from: URL(string: "http://localhost:9925/api/app/about")!)
        let about = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        try XCTSkipUnless(about?["enableOidc"] as? Bool == true, "server has no OIDC")
    }

    private func assertSignedIn(as name: String) {
        XCTAssertTrue(app.navigationBars["Recipes"].waitForExistence(timeout: 25), "library did not open")
        app.buttons["Settings"].firstMatch.tap()
        XCTAssertTrue(text(containing: name).waitForExistence(timeout: 5), "wrong account"); snap("signed-in")
    }

    func testSystemBrowserSSO() async throws {
        try await requireSSO(); try await openSignIn()
        button(containing: "Sign in with TestID").tap()
        let consent = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Continue"]
        if consent.waitForExistence(timeout: 8) { consent.tap() }
        assertSignedIn(as: "Sso Cook")
    }

    func testWebSSO() async throws {
        try await requireSSO(); try await openSignIn()
        text(containing: "Other ways").tap()
        button(containing: "Sign in on the web").tap()
        let sso = app.webViews.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'TestID'")).firstMatch
        XCTAssertTrue(sso.waitForExistence(timeout: 20), "Mealie's login page did not load"); snap("web-login")
        sso.tap()
        assertSignedIn(as: "Sso Cook")
    }

    func testAPIToken() async throws {
        func post(_ path: String, _ type: String, _ body: String, token: String? = nil) async throws -> [String: Any] {
            var request = URLRequest(url: URL(string: "http://localhost:9925/api/\(path)")!)
            request.httpMethod = "POST"; request.httpBody = Data(body.utf8)
            request.setValue(type, forHTTPHeaderField: "Content-Type")
            if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            return try JSONSerialization.jsonObject(with: await URLSession.shared.data(for: request).0) as? [String: Any] ?? [:]
        }
        let login = try await post("auth/token", "application/x-www-form-urlencoded", "username=changeme@example.com&password=MyPassword")
        let created = try await post("users/api-tokens", "application/json", #"{"name":"ui-test","integrationId":"generic"}"#, token: login["access_token"] as? String)
        let token = try XCTUnwrap(created["token"] as? String)
        try await openSignIn()
        text(containing: "Other ways").tap()
        let field = app.secureTextFields["Paste a token from your Mealie profile"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap(); field.typeText(token + "\n")
        assertSignedIn(as: "Change Me")
    }

    func testWrongPasswordExplainsItself() async throws {
        try await openSignIn()
        app.textFields.firstMatch.tap(); app.textFields.firstMatch.typeText("changeme@example.com")
        app.secureTextFields.firstMatch.tap(); app.secureTextFields.firstMatch.typeText("wrong\n")
        sleep(3); snap("wrong-password")
        XCTAssertFalse(app.navigationBars["Recipes"].exists)
    }

    /// Creates a recipe behind the app's back; only a real sync can make it appear.
    func testPullToRefresh() async throws {
        launch(["-noPermission", "-resetCooking"])
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH ' recipes'")).firstMatch.waitForExistence(timeout: 20))
        sleep(3)
        let before = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH ' recipes'")).firstMatch.label
        var login = URLRequest(url: URL(string: "http://localhost:9925/api/auth/token")!)
        login.httpMethod = "POST"; login.httpBody = Data("username=changeme@example.com&password=MyPassword".utf8)
        let json = try JSONSerialization.jsonObject(with: await URLSession.shared.data(for: login).0) as? [String: Any]
        let bearer = "Bearer \(try XCTUnwrap(json?["access_token"] as? String))"
        var create = URLRequest(url: URL(string: "http://localhost:9925/api/recipes")!)
        create.httpMethod = "POST"; create.httpBody = Data(#"{"name":"Pull Probe"}"#.utf8)
        create.setValue("application/json", forHTTPHeaderField: "Content-Type"); create.setValue(bearer, forHTTPHeaderField: "Authorization")
        let slug = try JSONDecoder().decode(String.self, from: await URLSession.shared.data(for: create).0)
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
        top.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)), withVelocity: .slow, thenHoldForDuration: 0.3)
        let appeared = button(containing: "Pull Probe").waitForExistence(timeout: 8)
        snap("after-pull")
        var delete = URLRequest(url: URL(string: "http://localhost:9925/api/recipes/\(slug)")!)
        delete.httpMethod = "DELETE"; delete.setValue(bearer, forHTTPHeaderField: "Authorization")
        _ = try await URLSession.shared.data(for: delete)
        XCTAssertTrue(appeared, "pulling did not sync (was \(before))")
    }
}
