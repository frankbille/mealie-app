import Foundation
import Security
import os

/// What survives app restarts: who we are, how to talk to the server, and the token.
struct StoredSession: Codable, Equatable, Sendable {
    var account: Account
    var token: String
    var headers: [HTTPHeader]
    /// False when minting an API token failed and `token` is a short-lived session token that needs refreshing.
    var isLongLived: Bool
    /// Id of the API token we minted, so sign-out can revoke it. Nil for tokens the user supplied.
    var mintedTokenID: Int?
}

protocol CredentialStore: Sendable {
    func load() -> StoredSession?
    func save(_ session: StoredSession) throws
    func delete()
}

final class InMemoryCredentialStore: CredentialStore {
    private let state = OSAllocatedUnfairLock<StoredSession?>(initialState: nil)
    init(_ session: StoredSession? = nil) { state.withLock { $0 = session } }
    func load() -> StoredSession? { state.withLock { $0 } }
    func save(_ session: StoredSession) throws { state.withLock { $0 = session } }
    func delete() { state.withLock { $0 = nil } }
}

struct KeychainCredentialStore: CredentialStore {
    var service = "dk.frankbille.mealie.session"

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "session"]
    }

    func load() -> StoredSession? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(StoredSession.self, from: data)
    }

    func save(_ session: StoredSession) throws {
        let data = try JSONEncoder().encode(session)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let added = SecItemAdd(add as CFDictionary, nil)
        guard added == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(added)) }
    }

    func delete() { SecItemDelete(query as CFDictionary) }
}
