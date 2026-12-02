import Foundation

/// Codable snapshot of an HTTPCookie. Session cookies (no expiry) are kept too:
/// WebKit drops them when the app process ends, which is the usual reason a
/// web view "forgets" a login. Restoring them at launch keeps the session alive.
struct StoredCookie: Codable, Hashable, Sendable {
    var name: String
    var value: String
    var domain: String
    var path: String
    var expires: Date?
    var secure: Bool
    var httpOnly: Bool
    var sameSite: String?

    init(name: String, value: String, domain: String, path: String = "/",
         expires: Date? = nil, secure: Bool = true, httpOnly: Bool = false, sameSite: String? = nil) {
        self.name = name
        self.value = value
        self.domain = domain
        self.path = path
        self.expires = expires
        self.secure = secure
        self.httpOnly = httpOnly
        self.sameSite = sameSite
    }

    init(_ cookie: HTTPCookie) {
        self.init(
            name: cookie.name,
            value: cookie.value,
            domain: cookie.domain,
            path: cookie.path,
            expires: cookie.expiresDate,
            secure: cookie.isSecure,
            httpOnly: cookie.isHTTPOnly,
            sameSite: cookie.sameSitePolicy?.rawValue
        )
    }

    var isExpired: Bool {
        guard let expires else { return false }
        return expires <= Date()
    }

    var httpCookie: HTTPCookie? {
        var props: [HTTPCookiePropertyKey: Any] = [
            .name: name,
            .value: value,
            .domain: domain,
            .path: path
        ]
        if let expires { props[.expires] = expires }
        if secure { props[.secure] = "TRUE" }
        if httpOnly { props[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
        if let sameSite { props[.sameSitePolicy] = sameSite }
        return HTTPCookie(properties: props)
    }

    /// Identity used for merging: a newer cookie with the same identity replaces the old one.
    var identity: String { "\(domain.lowercased())|\(path)|\(name)" }
}

/// Persists the nature.com session cookies in the Keychain (this device only).
enum CookieVault {
    private static let account = "cookies.v1"

    static func isSessionCookie(domain: String) -> Bool {
        let host = domain.hasPrefix(".") ? String(domain.dropFirst()) : domain
        return NatureLink.host(host, isWithin: NatureLink.sessionDomains)
    }

    static func load() -> [StoredCookie] {
        guard let data = Keychain.data(for: account) else { return [] }
        do {
            return try JSONDecoder().decode([StoredCookie].self, from: data).filter { !$0.isExpired }
        } catch {
            Log.session.error("Cookie vault unreadable, discarding: \(error.localizedDescription, privacy: .public)")
            Keychain.delete(account)
            return []
        }
    }

    /// Replaces the vault with the relevant, unexpired subset of `cookies`.
    /// Returns the number of cookies actually stored (0 if the Keychain refused the write).
    @discardableResult
    static func save(_ cookies: [StoredCookie]) -> Int {
        let relevant = cookies.filter { isSessionCookie(domain: $0.domain) && !$0.isExpired }
        var unique: [String: StoredCookie] = [:]
        for c in relevant { unique[c.identity] = c }
        let list = Array(unique.values).sorted { $0.identity < $1.identity }
        do {
            let data = try JSONEncoder().encode(list)
            try Keychain.set(data, for: account)
            Log.session.debug("Vault saved \(list.count, privacy: .public) cookies")
        } catch {
            Log.session.error("Vault save failed: \(String(describing: error), privacy: .public)")
            return 0
        }
        return list.count
    }

    /// Merges `newer` over `base` by cookie identity; expired entries in `newer` delete.
    static func merge(_ base: [StoredCookie], with newer: [StoredCookie]) -> [StoredCookie] {
        var map = Dictionary(base.map { ($0.identity, $0) }, uniquingKeysWith: { $1 })
        for c in newer {
            if c.isExpired { map[c.identity] = nil } else { map[c.identity] = c }
        }
        return Array(map.values)
    }

    static func clear() {
        Keychain.delete(account)
    }
}
