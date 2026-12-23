import Foundation
import Testing
@testable import MealieKit

@Test func oidcCallbackRequiresMatchingState() {
    let request = OIDCAuthorizationRequest(config: .init(authorizationEndpoint: URL(string: "https://idp.test/auth")!, clientID: "c", scope: "openid"))
    #expect(request.code(fromCallback: URL(string: "x://oauth/callback?code=abc&state=\(request.state)")!) == "abc")
    #expect(request.code(fromCallback: URL(string: "x://oauth/callback?code=abc&state=wrong")!) == nil)
}
