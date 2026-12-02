import SwiftUI

/// Search tab: paste a link or DOI to open it directly, or search nature.com.
/// Results and browsing use the signed-in web view; article taps open the reader.
struct SearchView: View {
    @State private var path = NavigationPath()
    @State private var query = ""
    @State private var browser = BrowserState()
    @State private var browseURL: URL?
    @State private var showBrowser = false

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if showBrowser, let browseURL {
                    browserView(browseURL)
                } else {
                    suggestions
                }
            }
            .navigationTitle(showBrowser ? "" : "Search")
            .navigationBarTitleDisplayMode(showBrowser ? .inline : .large)
            .searchable(text: $query, prompt: "Search nature.com, or paste a link or DOI")
            .onSubmit(of: .search, submit)
            .readerNavigation(path: $path)
        }
    }

    private var suggestions: some View {
        List {
            if let url = NatureLink.articleURL(from: query) {
                Section {
                    NavigationLink(value: Route.reader(url, highlightID: nil)) {
                        Label("Open \(url.lastPathComponent)", systemImage: "doc.text")
                    }
                }
            }
            Section {
                Button { open(NatureLink.home) } label: {
                    Label("Browse nature.com", systemImage: "globe")
                }
            } footer: {
                Text("Article links you tap while browsing open in the reader.")
            }
        }
    }

    private func browserView(_ url: URL) -> some View {
        NatureWebViewWrapper(url: url, state: browser, path: $path)
            .ignoresSafeArea(edges: .bottom)
            .overlay(alignment: .top) {
                if browser.isLoading {
                    ProgressView(value: browser.progress).progressViewStyle(.linear)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close", systemImage: "xmark") { showBrowser = false }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Back", systemImage: "chevron.backward") { browser.goBack() }
                        .disabled(!browser.canGoBack)
                    if browser.isArticle, let current = browser.url {
                        Button("Read") { path.append(Route.reader(NatureLink.canonical(current), highlightID: nil)) }
                            .buttonStyle(.glassProminent)
                    }
                }
            }
    }

    private func submit() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        if let url = NatureLink.articleURL(from: q) {
            path.append(Route.reader(url, highlightID: nil))
        } else if let url = NatureLink.search(q) {
            open(url)
        }
    }

    private func open(_ url: URL) {
        if showBrowser, browseURL != nil {
            browser.load(url)
        } else {
            browseURL = url
            showBrowser = true
        }
    }
}

/// Binds article interception to this tab's navigation path.
private struct NatureWebViewWrapper: View {
    let url: URL
    let state: BrowserState
    @Binding var path: NavigationPath

    var body: some View {
        NatureWebView(start: url, state: state) { article in
            path.append(Route.reader(article, highlightID: nil))
        }
    }
}
