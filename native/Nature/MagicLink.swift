import Foundation

/// Perplexity signs users in with an emailed link. On iOS and macOS that link would open in
/// the default browser, so the app asks the user to paste it instead (same flow as the
/// Electron app's `url-open.html`). The pasted text is untrusted input and is validated
/// strictly before it is loaded.
enum MagicLink {
    static let host = "www.perplexity.ai"
    static let callbackPath = "/api/auth/callback/email"
    static let verifyRequestPath = "/auth/verify-request"
    static let maxLength = 4096

    /// Returns the URL only if it is an HTTPS link to the exact Perplexity email-callback endpoint.
    static func validated(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxLength,
              let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "https",
              components.host?.lowercased() == host,
              components.user == nil,
              components.password == nil,
              components.port == nil,
              components.path == callbackPath,
              components.queryItems?.contains(where: { $0.name == "callbackUrl" }) == true
        else { return nil }
        return components.url
    }

    /// True on the page Perplexity shows after the user submits their email address.
    static func isVerifyRequestPage(_ url: URL?) -> Bool {
        guard let url else { return false }
        return url.host?.lowercased() == host && url.path == verifyRequestPath
    }
}
