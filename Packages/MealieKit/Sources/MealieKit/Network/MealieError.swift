import Foundation

/// Failures with short messages fit for display.
enum MealieError: LocalizedError, Equatable {
    case offline
    case timedOut
    case unreachable(String)
    case secureConnection
    case notMealie
    /// HTML, a login redirect or a 401/403 that did not come from Mealie: an auth proxy or captive portal.
    case blockedByProxy
    case unauthorized
    case invalidCredentials
    case invalidToken
    case forbidden
    case notFound
    case server(Int)
    case badResponse
    case tokenCreationFailed

    var errorDescription: String? {
        switch self {
        case .offline: String(localized: "You are offline.", bundle: .module)
        case .timedOut: String(localized: "The server took too long to respond.", bundle: .module)
        case .unreachable(let host): String(localized: "Can't reach \(host).", bundle: .module)
        case .secureConnection: String(localized: "Secure connection failed. Check the address or certificate.", bundle: .module)
        case .notMealie: String(localized: "That doesn't look like a Mealie server.", bundle: .module)
        case .blockedByProxy: String(localized: "A login page or proxy answered instead of Mealie. Check the extra headers.", bundle: .module)
        case .unauthorized: String(localized: "Your session has expired. Sign in again.", bundle: .module)
        case .invalidCredentials: String(localized: "Wrong username or password.", bundle: .module)
        case .invalidToken: String(localized: "That token wasn't accepted by the server.", bundle: .module)
        case .forbidden: String(localized: "You don't have access to that.", bundle: .module)
        case .notFound: String(localized: "Not found on the server.", bundle: .module)
        case .server(let code): String(localized: "The server had a problem (\(code)).", bundle: .module)
        case .badResponse: String(localized: "The server sent something unexpected.", bundle: .module)
        case .tokenCreationFailed: String(localized: "Couldn't create an access token.", bundle: .module)
        }
    }

    /// True when retrying later may help and local data should be left alone.
    var isConnectivity: Bool {
        switch self { case .offline, .timedOut, .unreachable: true; default: false }
    }

    static func from(_ error: Error, host: String = "") -> Error {
        if let known = error as? MealieError { return known }
        guard let url = error as? URLError else { return error }
        switch url.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff: return MealieError.offline
        case .timedOut: return MealieError.timedOut
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed: return MealieError.unreachable(host)
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRejected: return MealieError.secureConnection
        case .cancelled: return CancellationError()
        default: return error
        }
    }
}
