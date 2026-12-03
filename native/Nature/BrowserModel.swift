import Foundation
import WebKit
#if os(iOS)
import UIKit
typealias PlatformColor = UIColor
#else
import AppKit
typealias PlatformColor = NSColor
#endif

/// Owns the single WKWebView and mirrors its state for SwiftUI.
/// Uses the default (persistent) data store, so the Perplexity session survives app restarts.
@MainActor
final class BrowserModel: NSObject, ObservableObject {
    let webView: WKWebView

    @Published private(set) var destination: Destination?
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var isLoading = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var lastError: String?
    @Published var isSignInPresented = false

    private var loadedDestination: Destination?
    private var observations: [NSKeyValueObservation] = []

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        #if os(iOS)
        configuration.allowsInlineMediaPlayback = true
        #endif

        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()

        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.underPageBackgroundColor = PlatformColor(red: 0.039, green: 0.055, blue: 0.078, alpha: 1)
        #if DEBUG
        webView.isInspectable = true // Safari > Develop menu
        #endif

        observeWebView()
        Log.webView.debug("BrowserModel ready")
    }

    // MARK: Actions

    func open(_ destination: Destination) {
        self.destination = destination
        guard loadedDestination != destination else { return }
        loadedDestination = destination
        Log.navigation.info("Open \(destination.rawValue, privacy: .public)")
        webView.load(URLRequest(url: destination.url))
    }

    /// Back to the chooser. The web view keeps its page and session.
    func showLauncher() {
        destination = nil
    }

    func goHome() {
        guard let destination else { return }
        webView.load(URLRequest(url: destination.url))
    }

    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }
    func reload() { webView.reload() }
    func stopLoading() { webView.stopLoading() }
    func dismissError() { lastError = nil }

    /// Loads a link that already passed `MagicLink.validated`.
    func load(_ url: URL) {
        Log.auth.info("Loading validated sign-in link")
        webView.load(URLRequest(url: url))
    }

    // MARK: Observation

    private func observeWebView() {
        observations = [
            webView.observe(\.canGoBack, options: [.initial, .new]) { [weak self] webView, _ in
                let value = webView.canGoBack
                Task { @MainActor in self?.canGoBack = value }
            },
            webView.observe(\.canGoForward, options: [.initial, .new]) { [weak self] webView, _ in
                let value = webView.canGoForward
                Task { @MainActor in self?.canGoForward = value }
            },
            webView.observe(\.isLoading, options: [.initial, .new]) { [weak self] webView, _ in
                let value = webView.isLoading
                Task { @MainActor in self?.isLoading = value }
            },
            webView.observe(\.estimatedProgress, options: [.initial, .new]) { [weak self] webView, _ in
                let value = webView.estimatedProgress
                Task { @MainActor in self?.progress = value }
            },
        ]
    }

    fileprivate func openExternally(_ url: URL) {
        Log.navigation.info("Open externally \(Log.redacted(url), privacy: .public)")
        #if os(iOS)
        UIApplication.shared.open(url)
        #else
        NSWorkspace.shared.open(url)
        #endif
    }

    fileprivate func report(_ error: Error) {
        let nsError = error as NSError
        // Cancelled loads and policy-interrupted frames are expected, not failures.
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled { return }
        if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 { return }
        Log.webView.error("Navigation failed: \(nsError.domain, privacy: .public) \(nsError.code)")
        lastError = "The page could not be loaded. Check your connection and try again."
    }
}

// MARK: - WKNavigationDelegate

extension BrowserModel: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        // Sub-frames (captcha, payment widgets) are left to the page; only the top level is policed.
        guard navigationAction.targetFrame?.isMainFrame ?? true else {
            decisionHandler(.allow)
            return
        }
        switch NavigationPolicy.decide(for: url) {
        case .allow:
            decisionHandler(.allow)
        case .openExternally:
            openExternally(url)
            decisionHandler(.cancel)
        case .block:
            Log.navigation.notice("Blocked \(Log.redacted(url), privacy: .public)")
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Log.navigation.debug("Finished \(Log.redacted(webView.url), privacy: .public)")
        lastError = nil
        if MagicLink.isVerifyRequestPage(webView.url) {
            isSignInPresented = true
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        report(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        report(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        Log.webView.error("Web content process terminated; reloading")
        webView.reload()
    }
}

// MARK: - WKUIDelegate

extension BrowserModel: WKUIDelegate {
    /// `target="_blank"` links and `window.open`: reuse the same web view or hand off to the system.
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard let url = navigationAction.request.url else { return nil }
        switch NavigationPolicy.decide(for: url) {
        case .allow: webView.load(navigationAction.request)
        case .openExternally: openExternally(url)
        case .block: Log.navigation.notice("Blocked new window \(Log.redacted(url), privacy: .public)")
        }
        return nil
    }

    /// Microphone for voice input, and only for Perplexity origins. The system still asks the user.
    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping (WKPermissionDecision) -> Void
    ) {
        let trusted = origin.protocol == "https" && NavigationPolicy.isTrustedHost(origin.host)
        Log.webView.info("Media capture request, trusted origin: \(trusted, privacy: .public)")
        decisionHandler(trusted ? .prompt : .deny)
    }

    #if os(macOS)
    /// macOS does not show a file picker for `<input type="file">` unless the app provides one.
    func webView(
        _ webView: WKWebView,
        runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping ([URL]?) -> Void
    ) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.begin { response in
            completionHandler(response == .OK ? panel.urls : nil)
        }
    }
    #endif
}
