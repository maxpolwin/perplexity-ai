import SafariServices
import SwiftUI

/// Destinations pushed onto each tab's NavigationStack.
enum Route: Hashable {
    case reader(URL, highlightID: String?)
}

/// Lets any view (including the reader, for in-article links) push an article.
struct OpenArticleAction {
    var handler: (URL, String?) -> Void = { _, _ in }
    func callAsFunction(_ url: URL, highlightID: String? = nil) { handler(url, highlightID) }
}

extension EnvironmentValues {
    @Entry var openArticle = OpenArticleAction()
}

extension View {
    /// Installs the reader destination and an `openArticle` action bound to `path`.
    func readerNavigation(path: Binding<NavigationPath>) -> some View {
        let open = OpenArticleAction { url, id in
            path.wrappedValue.append(Route.reader(url, highlightID: id))
        }
        return self
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .reader(let url, let id):
                    // Set on the destination too: pushed views don't reliably inherit root-content environment.
                    ReaderScreen(url: url, scrollTo: id).environment(\.openArticle, open)
                }
            }
            .environment(\.openArticle, open)
    }
}

/// In-app Safari for non-article links (separate cookie jar, reader mode available).
struct SafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        let config = SFSafariViewController.Configuration()
        config.entersReaderIfAvailable = false
        let vc = SFSafariViewController(url: url, configuration: config)
        vc.dismissButtonStyle = .close
        return vc
    }
    func updateUIViewController(_ vc: SFSafariViewController, context: Context) {}
}
