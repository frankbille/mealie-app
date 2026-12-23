import Foundation
import Observation

/// Owns sign-in state. STUB: public signatures are the contract; the core agent replaces the internals.
@MainActor @Observable
public final class AppSession {
    public enum Phase { case signedOut, signedIn(RecipeStore) }

    public private(set) var phase: Phase
    public private(set) var account: Account?
    /// The server rejected our token. Local recipes stay usable; the UI offers to sign in again.
    public private(set) var needsReauthentication = false

    private init(phase: Phase) { self.phase = phase }

    /// Restores the stored account synchronously, so launch goes straight to recipes even offline.
    public static func live() -> AppSession { AppSession(phase: .signedOut) }

    public static func preview() -> AppSession { AppSession(phase: .signedIn(.preview())) }

    /// Accepts sloppy input ("mealie.local:9925", trailing slashes, pasted page URLs); tries https then http.
    /// Throws `LocalizedError` with messages fit for display.
    public func probe(server: String, headers: [HTTPHeader]) async throws -> ServerInfo {
        throw URLError(.cannotConnectToHost)
    }

    /// Signs in, or refreshes credentials when `needsReauthentication`. Throws `LocalizedError`.
    public func signIn(to server: ServerInfo, headers: [HTTPHeader], method: SignInMethod) async throws {
        phase = .signedIn(.preview())
    }

    /// Deletes credentials and all local data.
    public func signOut() { phase = .signedOut; account = nil }
}
