import UIKit
import WebKit

/// Events posted by reader.js via `webkit.messageHandlers.margin`.
enum ReaderEvent {
    case ready
    case rendered(orphaned: [String], words: Int)
    case selection(active: Bool)
    case tapHighlight(id: String)
    case link(URL)
    case image(URL)
    case progress(Double)
    case log(String)

    init?(_ body: Any) {
        guard let dict = body as? [String: Any], let type = dict["type"] as? String else { return nil }
        switch type {
        case "ready": self = .ready
        case "rendered":
            self = .rendered(orphaned: dict["orphaned"] as? [String] ?? [],
                             words: (dict["words"] as? NSNumber)?.intValue ?? 0)
        case "selection": self = .selection(active: dict["active"] as? Bool ?? false)
        case "tapHighlight":
            guard let id = dict["id"] as? String else { return nil }
            self = .tapHighlight(id: id)
        case "link":
            guard let s = dict["href"] as? String, let url = URL(string: s) else { return nil }
            self = .link(url)
        case "image":
            guard let s = dict["src"] as? String, let url = URL(string: s), url.scheme == "https" else { return nil }
            self = .image(url)
        case "progress":
            self = .progress((dict["value"] as? NSNumber)?.doubleValue ?? 0)
        case "log": self = .log(dict["message"] as? String ?? "")
        default: return nil
        }
    }
}

/// WKWebView subclass that adds "Highlight" to the text selection menu.
final class ReaderWKWebView: WKWebView {
    var onHighlightCommand: (() -> Void)?

    override func buildMenu(with builder: any UIMenuBuilder) {
        super.buildMenu(with: builder)
        let highlight = UIAction(title: "Highlight", image: UIImage(systemName: "highlighter")) { [weak self] _ in
            self?.onHighlightCommand?()
        }
        builder.insertChild(UIMenu(title: "", options: .displayInline, children: [highlight]), atStartOfMenu: .standardEdit)
    }
}

/// Owns the reader web view: loads the bundled reader page, relays messages,
/// and keeps the page from navigating anywhere (links are routed natively).
@MainActor
final class ReaderBridge: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    let webView: ReaderWKWebView
    var onEvent: ((ReaderEvent) -> Void)?
    private var readerURL: URL?

    override init() {
        let config = WKWebViewConfiguration()
        // Our own page, no account cookies: images come from the public CDN.
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.dataDetectorTypes = []
        config.allowsInlineMediaPlayback = false
        webView = ReaderWKWebView(frame: .zero, configuration: config)
        super.init()

        config.userContentController.add(WeakMessageHandler(self), name: "margin")
        webView.navigationDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = ReaderTheme.dark.background
        webView.scrollView.backgroundColor = ReaderTheme.dark.background
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsLinkPreview = false
        #if DEBUG
        webView.isInspectable = true
        #endif

        if let dir = Bundle.main.url(forResource: "Reader", withExtension: nil) {
            let page = dir.appendingPathComponent("reader.html")
            readerURL = page
            webView.loadFileURL(page, allowingReadAccessTo: dir)
        } else {
            Log.reader.fault("Reader bundle folder missing")
        }
    }

    func tearDown() {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "margin")
        webView.stopLoading()
    }

    func setBackground(_ theme: ReaderTheme) {
        webView.backgroundColor = theme.background
        webView.scrollView.backgroundColor = theme.background
    }

    /// Calls a function on `window.Margin`. Arguments must be JSON-compatible.
    @discardableResult
    func call(_ body: String, _ arguments: [String: Any] = [:]) async -> Any? {
        do {
            return try await webView.callAsyncJavaScript(body, arguments: arguments, in: nil, contentWorld: .page)
        } catch {
            Log.reader.error("JS call failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    // MARK: WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let event = ReaderEvent(message.body) else { return }
        onEvent?(event)
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        // Only the bundled reader page itself may load. Links are handled by reader.js → .link.
        guard let url = navigationAction.request.url else { return .cancel }
        if url.isFileURL, let readerURL, url.path == readerURL.path { return .allow }
        if navigationAction.navigationType == .linkActivated, url.scheme == "https" {
            onEvent?(.link(url))
        }
        return .cancel
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        Log.reader.error("Reader web content process terminated; reloading")
        if let readerURL { webView.loadFileURL(readerURL, allowingReadAccessTo: readerURL.deletingLastPathComponent()) }
    }
}

/// Breaks the WKUserContentController → handler retain cycle.
private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: (any WKScriptMessageHandler)?
    init(_ target: any WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
