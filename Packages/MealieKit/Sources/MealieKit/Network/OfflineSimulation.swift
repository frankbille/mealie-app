#if DEBUG
import Foundation

/// Fails every request the way a missing connection does. Enabled by the `-offline` launch argument,
/// so offline behaviour can be tested while the server keeps running.
final class OfflineProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
    override func stopLoading() {}
}
/// Lets every recipe and image request wait, so progress is on screen long enough to look at and test.
/// Enabled by the `-slowSync` launch argument, which also starts with no images on the device.
final class SlowProtocol: URLProtocol, @unchecked Sendable {
    private var forwarded: URLSessionDataTask?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let path = request.url?.path ?? ""
        let delay = path.contains("/api/media/") ? 1.0 : path.hasSuffix("/api/recipes") ? 2.0 : 0
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [self] in
            forwarded = URLSession.shared.dataTask(with: request) { [self] data, response, error in
                if let error { client?.urlProtocol(self, didFailWithError: error); return }
                if let response { client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed) }
                if let data { client?.urlProtocol(self, didLoad: data) }
                client?.urlProtocolDidFinishLoading(self)
            }
            forwarded?.resume()
        }
    }
    override func stopLoading() { forwarded?.cancel() }
}
#endif
