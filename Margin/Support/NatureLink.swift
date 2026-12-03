import Foundation

/// URL rules for nature.com: what is first party, what is an article, and how to
/// turn user input (link or DOI) into an article URL.
enum NatureLink {
    static let home = URL(string: "https://www.nature.com/")!
    /// Springer Nature sign-in (the target of nature.com's "Log in" link). After signing in,
    /// the user returns to the nature.com home page. Verified 2026-12: lands on
    /// idp-personal-authenticator.springernature.com ("Springer Nature account - log in or register").
    static let signIn = URL(string: "https://idp.nature.com/auth/personal/springernature?redirect_uri=https%3A%2F%2Fwww.nature.com%2F")!

    /// Domains whose cookies make up the nature.com session (personal account,
    /// Springer Nature ID and the common institutional federation hub).
    static let sessionDomains = ["nature.com", "springernature.com", "springer.com", "openathens.net"]

    static let firstPartyDomains = ["nature.com", "springernature.com", "springer.com"]

    static func host(_ host: String?, isWithin domains: [String]) -> Bool {
        guard let host = host?.lowercased() else { return false }
        return domains.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    static func isFirstParty(_ url: URL) -> Bool {
        url.scheme == "https" && host(url.host, isWithin: firstPartyDomains)
    }

    /// True for full article pages such as `https://www.nature.com/articles/s41586-024-07000-0`.
    static func isArticle(_ url: URL) -> Bool {
        guard url.scheme == "https" || url.scheme == "http",
              host(url.host, isWithin: ["nature.com"]) else { return false }
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count == 2, parts[0] == "articles" else { return false }
        return !parts[1].hasSuffix(".pdf") && !parts[1].isEmpty
    }

    /// Stable library key for an article URL, e.g. `nature.com/articles/s41586-024-07000-0`.
    static func key(for url: URL) -> String {
        let path = url.path.hasSuffix("/") ? String(url.path.dropLast()) : url.path
        return "nature.com" + path.lowercased()
    }

    /// Canonical https article URL without query or fragment.
    static func canonical(_ url: URL) -> URL {
        var c = URLComponents()
        c.scheme = "https"
        c.host = "www.nature.com"
        c.path = url.path
        return c.url ?? url
    }

    private static let doiPattern = try! NSRegularExpression(pattern: #"(10\.\d{4,9}/[^\s"<>]+)"#)

    /// Accepts a nature.com link, a doi.org link or a bare DOI.
    static func articleURL(from input: String) -> URL? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let url = URL(string: trimmed), let host = url.host, url.scheme?.hasPrefix("http") == true {
            if isArticle(url) { return canonical(url) }
            if host.lowercased().hasSuffix("doi.org") {
                return articleURL(forDOI: String(url.path.dropFirst()))
            }
            return nil
        }
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        if let match = doiPattern.firstMatch(in: trimmed, range: range),
           let r = Range(match.range(at: 1), in: trimmed) {
            return articleURL(forDOI: String(trimmed[r]))
        }
        return nil
    }

    /// Springer Nature DOIs (prefix 10.1038) map directly onto `/articles/<suffix>`.
    /// Other publishers' DOIs resolve through doi.org.
    static func articleURL(forDOI doi: String) -> URL? {
        let clean = doi.trimmingCharacters(in: CharacterSet(charactersIn: " .;,"))
        guard clean.hasPrefix("10.") else { return nil }
        if clean.lowercased().hasPrefix("10.1038/") {
            let suffix = clean.dropFirst("10.1038/".count)
            guard let encoded = suffix.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
            return URL(string: "https://www.nature.com/articles/\(encoded)")
        }
        return URL(string: "https://doi.org/\(clean)")
    }

    static func search(_ query: String) -> URL? {
        var c = URLComponents(string: "https://www.nature.com/search")
        c?.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "order", value: "relevance")]
        return c?.url
    }
}
