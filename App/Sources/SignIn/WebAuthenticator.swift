import AuthenticationServices
import UIKit

/// Runs the system browser flow (passkeys and password managers work there).
@MainActor
final class WebAuthenticator: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    func authenticate(url: URL, callbackScheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let session = Self.makeSession(url: url, scheme: callbackScheme, continuation: continuation)
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.session = session
            if !session.start() { continuation.resume(throwing: URLError(.cannotLoadFromNetwork)) }
        }
    }

    /// Built outside the main actor because the system calls the completion handler on its own queue.
    private nonisolated static func makeSession(url: URL, scheme: String,
                                                continuation: CheckedContinuation<URL, Error>) -> ASWebAuthenticationSession {
        ASWebAuthenticationSession(url: url, callback: .customScheme(scheme)) { callback, error in
            if let callback { continuation.resume(returning: callback) }
            else { continuation.resume(throwing: error ?? URLError(.cancelled)) }
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first!
        return scene.windows.first(where: \.isKeyWindow) ?? ASPresentationAnchor(windowScene: scene)
    }
}
