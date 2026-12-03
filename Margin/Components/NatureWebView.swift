import Observation
import SwiftUI
import WebKit

/// Observable state of a nature.com browser view.
@MainActor
@Observable
final class BrowserState {
    var title = ""
    var url: URL?
    var isLoading = false
    var progress = 0.0
    var canGoBack = false
    /// A form was submitted on a non-nature.com page (Springer Nature ID, institution IdP).
    var submittedSignInForm = false
    @ObservationIgnored weak var webView: WKWebView?

    var isArticle: Bool { url.map(NatureLink.isArticle) ?? false }

    func goBack() { webView?.goBack() }
    func reload() { webView?.reload() }
    func load(_ url: URL) { webView?.load(URLRequest(url: url)) }
}

/// Authenticated nature.com web view (shared cookie jar), used for signing in
/// and for browsing/search. Article links can be diverted into the reader.
struct NatureWebView: UIViewRepresentable {
    let start: URL
    let state: BrowserState
    /// When set, taps on article links open the reader instead of the web page.
    var onArticle: ((URL) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView(frame: .zero, configuration: WebConfig.authenticated())
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = true
        #if DEBUG
        view.isInspectable = true
        #endif
        context.coordinator.observe(view)
        state.webView = view
        view.load(URLRequest(url: start))
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.parent = self
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.observations.removeAll()
        uiView.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var parent: NatureWebView
        var observations: [NSKeyValueObservation] = []

        init(_ parent: NatureWebView) { self.parent = parent }

        func observe(_ view: WKWebView) {
            let state = parent.state
            observations = [
                view.observe(\.title) { v, _ in Task { @MainActor in state.title = v.title ?? "" } },
                view.observe(\.url) { v, _ in Task { @MainActor in state.url = v.url } },
                view.observe(\.isLoading) { v, _ in Task { @MainActor in state.isLoading = v.isLoading } },
                view.observe(\.estimatedProgress) { v, _ in Task { @MainActor in state.progress = v.estimatedProgress } },
                view.observe(\.canGoBack) { v, _ in Task { @MainActor in state.canGoBack = v.canGoBack } }
            ]
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = navigationAction.request.url, let scheme = url.scheme?.lowercased() else { return .cancel }
            guard ["https", "http", "about", "blob"].contains(scheme) else {
                Log.web.debug("Blocked scheme \(scheme, privacy: .public)")
                return .cancel
            }
            if navigationAction.navigationType == .formSubmitted,
               let page = webView.url?.host, !NatureLink.host(page, isWithin: ["nature.com"]) || page.hasPrefix("idp.") {
                parent.state.submittedSignInForm = true
            }
            if let onArticle = parent.onArticle,
               navigationAction.navigationType == .linkActivated,
               navigationAction.targetFrame?.isMainFrame != false,
               NatureLink.isArticle(url) {
                onArticle(NatureLink.canonical(url))
                return .cancel
            }
            return .allow
        }

        // Sign-in flows (institutions, SSO) sometimes open a new window: keep it in this view.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
            return nil
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            let ns = error as NSError
            if ns.code != NSURLErrorCancelled {
                Log.web.error("Browser load failed: \(ns.domain, privacy: .public) \(ns.code, privacy: .public)")
            }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            webView.reload()
        }
    }
}

/// Sheet for signing in to nature.com. Cookies are captured automatically;
/// "Done" forces an immediate snapshot and verification.
struct SignInSheet: View {
    @Environment(SessionKeeper.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var state = BrowserState()

    var body: some View {
        NavigationStack {
            NatureWebView(start: NatureLink.signIn, state: state)
                .ignoresSafeArea(edges: .bottom)
                .overlay(alignment: .top) {
                    if state.isLoading {
                        ProgressView(value: state.progress).progressViewStyle(.linear).tint(.accentColor)
                    }
                }
                .navigationTitle(state.url?.host ?? "Sign in")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Back", systemImage: "chevron.backward") { state.goBack() }
                            .disabled(!state.canGoBack)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            Task {
                                await session.snapshot()
                                await session.refreshNow()
                                dismiss()
                            }
                        }
                        .buttonStyle(.glassProminent)
                    }
                }
        }
        .interactiveDismissDisabled(state.isLoading)
        .onChange(of: state.url) { _, url in
            // Back on a regular nature.com page after submitting a sign-in form: signed in.
            guard state.submittedSignInForm, let host = url?.host?.lowercased(),
                  NatureLink.host(host, isWithin: ["nature.com"]), !host.hasPrefix("idp.") else { return }
            session.noteSignedIn()
            Task { await session.snapshot() }
        }
    }
}
