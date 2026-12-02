import Foundation
import WebKit

/// Loads a nature.com article in an off-screen, authenticated web view (shared
/// cookie jar = your session) and extracts clean content with `extract.js`.
/// Page JavaScript is off for the first attempt: faster, no trackers, stable DOM.
@MainActor
final class ArticleLoader: NSObject, WKNavigationDelegate {
    enum LoadError: LocalizedError {
        case timeout, network(String), signInRequired, nothingReadable, scriptMissing

        var errorDescription: String? {
            switch self {
            case .timeout: "nature.com took too long to respond."
            case .network(let message): message
            case .signInRequired: "nature.com asked you to sign in. Open the Account tab to sign in."
            case .nothingReadable: "No readable article text was found on this page."
            case .scriptMissing: "Reader resources are missing from the app bundle."
            }
        }
    }

    private var webView: WKWebView?
    private var continuation: CheckedContinuation<URL?, Error>?
    private var token = UUID()

    static let extractScript: String? = {
        guard let sanitize = Bundle.main.url(forResource: "sanitize", withExtension: "js", subdirectory: "Reader"),
              let extract = Bundle.main.url(forResource: "extract", withExtension: "js", subdirectory: "Reader"),
              let a = try? String(contentsOf: sanitize, encoding: .utf8),
              let b = try? String(contentsOf: extract, encoding: .utf8)
        else { return nil }
        return a + "\n" + b + "\nreturn JSON.stringify(MarginExtract.run());"
    }()

    func load(_ url: URL) async throws -> ArticleContent {
        guard Self.extractScript != nil else { throw LoadError.scriptMissing }
        await ContentBlocker.shared.prepare()
        if let content = try await attempt(url, javaScript: false), !content.isEmpty {
            return content
        }
        // Some pages (bot checks, client-side redirects) need page scripts once.
        Log.loader.info("Nothing extracted without JavaScript; retrying with it enabled")
        if let content = try await attempt(url, javaScript: true), !content.isEmpty {
            return content
        }
        throw LoadError.nothingReadable
    }

    func cancel() {
        webView?.stopLoading()
        finish(token, .failure(CancellationError()))
    }

    private func attempt(_ url: URL, javaScript: Bool) async throws -> ArticleContent? {
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844),
                             configuration: WebConfig.authenticated(javaScript: javaScript))
        view.navigationDelegate = self
        webView = view
        defer {
            view.stopLoading()
            view.navigationDelegate = nil
            if webView === view { webView = nil }
        }

        let started = Date()
        let finalURL = try await navigate(view, to: url)
        Log.loader.debug("Loaded in \(Date().timeIntervalSince(started), format: .fixed(precision: 2), privacy: .public)s (js: \(javaScript, privacy: .public))")

        if let finalURL, SessionKeeper.accountState(for: finalURL, status: 200) == .signedOut {
            throw LoadError.signInRequired
        }
        if javaScript { try? await Task.sleep(for: .milliseconds(800)) }

        guard let script = Self.extractScript else { throw LoadError.scriptMissing }
        let result = try await view.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .defaultClient)
        guard let json = result as? String else { return nil }
        let content = try JSONDecoder().decode(ArticleContent.self, from: Data(json.utf8))
        Log.loader.debug("Extracted \(content.sections.count, privacy: .public) sections, fullText=\(content.hasFullText, privacy: .public)")
        return content
    }

    private func navigate(_ view: WKWebView, to url: URL) async throws -> URL? {
        let current = UUID()
        token = current
        return try await withCheckedThrowingContinuation { cont in
            continuation = cont
            var request = URLRequest(url: url)
            request.timeoutInterval = 30
            view.load(request)
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(35))
                self?.finish(current, .failure(LoadError.timeout))
            }
        }
    }

    private func finish(_ expected: UUID, _ result: Result<URL?, Error>) {
        guard expected == token, let c = continuation else { return }
        continuation = nil
        c.resume(with: result)
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finish(token, .success(webView.url))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handle(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handle(error)
    }

    private func handle(_ error: Error) {
        let ns = error as NSError
        // A cancelled navigation is usually superseded by a redirect; wait for the next callback.
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
        if ns.domain == "WebKitErrorDomain" && ns.code == 102 { return } // frame load interrupted
        Log.loader.error("Navigation failed: \(ns.domain, privacy: .public) \(ns.code, privacy: .public)")
        finish(token, .failure(LoadError.network(ns.localizedDescription)))
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url, let scheme = url.scheme?.lowercased() else { return .cancel }
        return scheme == "https" || scheme == "http" || scheme == "about" ? .allow : .cancel
    }
}
