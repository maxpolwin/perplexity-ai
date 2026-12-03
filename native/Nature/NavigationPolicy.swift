import Foundation

/// Decides what happens when the web view is asked to navigate the main frame.
/// Only HTTPS pages on perplexity.ai (and its subdomains) load inside the app.
enum NavigationPolicy {
    enum Decision: Equatable {
        case allow
        case openExternally
        case block
    }

    static let trustedRootDomain = "perplexity.ai"

    /// Exact match or a true subdomain. `evilperplexity.ai` and
    /// `perplexity.ai.evil.com` are not trusted.
    static func isTrustedHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased() else { return false }
        return host == trustedRootDomain || host.hasSuffix("." + trustedRootDomain)
    }

    static func decide(for url: URL) -> Decision {
        guard let scheme = url.scheme?.lowercased() else { return .block }
        switch scheme {
        case "https":
            return isTrustedHost(url.host) ? .allow : .openExternally
        case "about":
            return url.absoluteString == "about:blank" ? .allow : .block
        case "mailto", "tel":
            return .openExternally
        default:
            // http, javascript, file, data, custom schemes
            return .block
        }
    }
}
