import MealieKit
import SwiftUI
import WebKit

/// Sheet that runs the server's own login page and hands back the `mealie.access_token` cookie it sets.
/// Works for OIDC, reverse proxies and anything else Mealie can be configured with.
struct WebLoginSheet: View {
    let server: URL
    let headers: [HTTPHeader]
    let onToken: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            WebLoginView(server: server, headers: headers, isLoading: $isLoading, onToken: onToken)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(server.host(percentEncoded: false) ?? String(localized: "Sign In"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                    ToolbarItem(placement: .topBarTrailing) { if isLoading { ProgressView() } }
                }
        }
    }
}

private struct WebLoginView: UIViewRepresentable {
    let server: URL
    let headers: [HTTPHeader]
    @Binding var isLoading: Bool
    let onToken: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(server: server, headers: headers, isLoading: $isLoading, onToken: onToken) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // Nothing from this session may outlive it; the app keeps its own API token.
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.customUserAgent = Self.safariUserAgent
        webView.navigationDelegate = context.coordinator
        context.coordinator.watch(webView)
        webView.load(context.coordinator.authorized(URLRequest(url: server.appending(path: "login"))))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    /// Google and some other providers refuse sign-in inside embedded web views that don't look like Safari.
    private static var safariUserAgent: String {
        let version = UIDevice.current.systemVersion.split(separator: ".").prefix(2).joined(separator: "_")
        let major = UIDevice.current.systemVersion.split(separator: ".").first.map(String.init) ?? "26"
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad; CPU OS" : "iPhone; CPU iPhone OS"
        return "Mozilla/5.0 (\(device) \(version) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(major).0 Mobile/15E148 Safari/604.1"
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKHTTPCookieStoreObserver {
        private let server: URL
        private let headers: [HTTPHeader]
        private let isLoading: Binding<Bool>
        private let onToken: (String) -> Void
        private weak var webView: WKWebView?
        private var delivered = false

        init(server: URL, headers: [HTTPHeader], isLoading: Binding<Bool>, onToken: @escaping (String) -> Void) {
            self.server = server; self.headers = headers; self.isLoading = isLoading; self.onToken = onToken
        }

        func watch(_ webView: WKWebView) {
            self.webView = webView
            webView.configuration.websiteDataStore.httpCookieStore.add(self)
            // Mealie sets the cookie from a background request without loading a new page, and WebKit doesn't
            // reliably report that change, so look regularly for as long as the page is open.
            Task { [weak self] in
                while let self, self.webView != nil, !self.delivered {
                    self.checkCookies()
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
        }

        func authorized(_ request: URLRequest) -> URLRequest {
            guard isServerOrigin(request.url) else { return request }
            var request = request
            for header in headers where request.value(forHTTPHeaderField: header.name) != header.value {
                request.setValue(header.value, forHTTPHeaderField: header.name)
            }
            return request
        }

        private func isServerOrigin(_ url: URL?) -> Bool {
            url?.host() == server.host() && url?.port == server.port
        }

        // WebKit can't add headers to every subresource, so top-level requests to the server are re-issued with them.
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            let request = navigationAction.request
            guard navigationAction.targetFrame?.isMainFrame ?? true, !headers.isEmpty, isServerOrigin(request.url),
                  headers.contains(where: { request.value(forHTTPHeaderField: $0.name) != $0.value }) else { return .allow }
            webView.load(authorized(request))
            return .cancel
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { isLoading.wrappedValue = true }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isLoading.wrappedValue = false
            checkCookies()
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { isLoading.wrappedValue = false }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { isLoading.wrappedValue = false }

        nonisolated func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
            Task { @MainActor in self.checkCookies() }
        }

        private func checkCookies() {
            guard !delivered, let webView, let host = server.host() else { return }
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                // Called on the main thread by WebKit.
                MainActor.assumeIsolated {
                    guard let self, !self.delivered else { return }
                    let match = cookies.first { cookie in
                        let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
                        return cookie.name == "mealie.access_token" && (domain == host || host.hasSuffix("." + domain))
                    }
                    guard let match else { return }
                    // The value may be percent-encoded and may carry the "Bearer " scheme.
                    var token = match.value.removingPercentEncoding ?? match.value
                    if token.hasPrefix("Bearer ") { token.removeFirst("Bearer ".count) }
                    guard !token.isEmpty else { return }
                    self.delivered = true
                    self.onToken(token)
                }
            }
        }
    }
}
