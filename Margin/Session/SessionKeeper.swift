import BackgroundTasks
import Foundation
import Observation
import WebKit

/// Keeps the nature.com login alive:
/// 1. Restores the Keychain cookie snapshot into WebKit at launch (incl. session cookies).
/// 2. Snapshots cookies to the Keychain whenever WebKit's cookie jar changes.
/// 3. Pings nature.com on foreground (if stale) and from background app refresh,
///    so sliding sessions are renewed and fresh Set-Cookie values are captured.
@MainActor
@Observable
final class SessionKeeper {
    enum AccountState: String {
        case unknown, signedIn, signedOut
    }

    static let refreshTaskID = (Bundle.main.bundleIdentifier ?? "Margin") + ".keepalive"
    private static let staleAfter: TimeInterval = 6 * 3600

    private(set) var isReady = false
    private(set) var cookieCount = 0
    private(set) var lastSnapshot: Date?
    private(set) var isRefreshing = false
    private(set) var accountState: AccountState = .unknown

    var lastRefresh: Date? {
        get { access(keyPath: \.lastRefresh); return defaults.object(forKey: "session.lastRefresh") as? Date }
        set { withMutation(keyPath: \.lastRefresh) { defaults.set(newValue, forKey: "session.lastRefresh") } }
    }
    var lastFullText: Date? {
        get { access(keyPath: \.lastFullText); return defaults.object(forKey: "session.lastFullText") as? Date }
        set { withMutation(keyPath: \.lastFullText) { defaults.set(newValue, forKey: "session.lastFullText") } }
    }

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var observer: CookieObserver?
    @ObservationIgnored private var snapshotTask: Task<Void, Never>?

    private var cookieStore: WKHTTPCookieStore { WKWebsiteDataStore.default().httpCookieStore }

    init() {
        if let raw = defaults.string(forKey: "session.accountState"), let s = AccountState(rawValue: raw) {
            accountState = s
        }
    }

    // MARK: Launch

    func bootstrap() async {
        guard !isReady else { return }
        let stored = CookieVault.load()
        for cookie in stored {
            if let http = cookie.httpCookie { await cookieStore.setCookie(http) }
        }
        Log.session.info("Restored \(stored.count, privacy: .public) cookies into WebKit")
        // Fold in cookies WebKit kept on disk itself, so the vault holds the full session.
        await snapshot()

        let observer = CookieObserver { [weak self] in self?.scheduleSnapshot() }
        cookieStore.add(observer)
        self.observer = observer
        isReady = true
        await refreshIfStale()
    }

    // MARK: Snapshots

    func scheduleSnapshot() {
        snapshotTask?.cancel()
        snapshotTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            await self?.snapshot()
        }
    }

    func snapshot() async {
        let cookies = await cookieStore.allCookies().map(StoredCookie.init)
        cookieCount = CookieVault.save(cookies)
        lastSnapshot = Date()
    }

    // MARK: Keep-alive

    func refreshIfStale() async {
        guard cookieCount > 0 else { return }
        if let last = lastRefresh, Date().timeIntervalSince(last) < Self.staleAfter { return }
        await refreshNow()
    }

    func refreshNow() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let current = await cookieStore.allCookies().map(StoredCookie.init)
        guard let result = await Self.ping(with: current) else { return }
        for cookie in result.cookies {
            if let http = cookie.httpCookie { await cookieStore.setCookie(http) }
        }
        cookieCount = CookieVault.save(CookieVault.merge(current, with: result.cookies))
        lastRefresh = Date()
        if result.state != .unknown { setAccountState(result.state) }
    }

    func noteFullTextAccess() {
        lastFullText = Date()
        if accountState == .signedOut { setAccountState(.unknown) }
    }

    /// Called when a sign-in form was submitted and the flow returned to nature.com.
    func noteSignedIn() {
        Log.session.info("Sign-in flow completed")
        setAccountState(.signedIn)
    }

    private func setAccountState(_ s: AccountState) {
        accountState = s
        defaults.set(s.rawValue, forKey: "session.accountState")
    }

    // MARK: Sign out

    func signOut() async {
        let store = WKWebsiteDataStore.default()
        let records = await store.dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes())
        let targets = records.filter { CookieVault.isSessionCookie(domain: $0.displayName) }
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: targets)
        for cookie in await cookieStore.allCookies() where CookieVault.isSessionCookie(domain: cookie.domain) {
            await cookieStore.deleteCookie(cookie)
        }
        CookieVault.clear()
        cookieCount = 0
        lastRefresh = nil
        lastFullText = nil
        setAccountState(.signedOut)
        Log.session.info("Signed out; removed \(targets.count, privacy: .public) website data records")
    }

    // MARK: Background refresh (no WebKit; Keychain + URLSession only)

    static func scheduleBackgroundRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: refreshTaskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 8 * 3600)
        do {
            try BGTaskScheduler.shared.submit(request)
            Log.session.debug("Scheduled background keep-alive")
        } catch {
            Log.session.error("Could not schedule keep-alive: \(error.localizedDescription, privacy: .public)")
        }
    }

    nonisolated static func performBackgroundRefresh() async {
        await MainActor.run { scheduleBackgroundRefresh() }
        let current = CookieVault.load()
        guard !current.isEmpty, let result = await ping(with: current) else { return }
        CookieVault.save(CookieVault.merge(current, with: result.cookies))
        await MainActor.run {
            UserDefaults.standard.set(Date(), forKey: "session.lastRefresh")
            if result.state != .unknown {
                UserDefaults.standard.set(result.state.rawValue, forKey: "session.accountState")
            }
        }
        Log.session.info("Background keep-alive done (\(result.state.rawValue, privacy: .public))")
    }

    struct PingResult: Sendable {
        var cookies: [StoredCookie]
        var state: AccountState
    }

    /// Requests the nature.com home page with the given cookies in a private, in-memory
    /// cookie jar and returns the jar afterwards. Every nature.com page passes through
    /// idp.nature.com/authorize (cookie flow), which renews the session cookies.
    nonisolated static func ping(with cookies: [StoredCookie]) async -> PingResult? {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .always
        config.timeoutIntervalForRequest = 20
        guard let jar = config.httpCookieStorage else { return nil }
        for c in cookies where CookieVault.isSessionCookie(domain: c.domain) {
            if let http = c.httpCookie { jar.setCookie(http) }
        }
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: NatureLink.home)
        request.setValue(WebConfig.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        do {
            let (_, response) = try await session.data(for: request)
            let finalURL = response.url
            let state = accountState(for: finalURL, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
            let refreshed = (jar.cookies ?? []).map(StoredCookie.init)
            Log.session.debug("Keep-alive: \(refreshed.count, privacy: .public) cookies, state \(state.rawValue, privacy: .public)")
            return PingResult(cookies: refreshed, state: state)
        } catch {
            Log.session.error("Keep-alive failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Heuristic: a request that ends on a sign-in page means the session is gone.
    /// Ending on an ordinary nature.com page proves nothing (it is public), so that is
    /// `.unknown`; "signed in" comes from a completed sign-in flow instead.
    nonisolated static func accountState(for url: URL?, status: Int) -> AccountState {
        guard let url, (200..<400).contains(status) else { return .unknown }
        let host = url.host?.lowercased() ?? ""
        let path = url.path.lowercased()
        let looksLikeLogin = host.hasPrefix("idp.") || host.hasPrefix("idp-") || path.contains("login")
            || path.contains("signin") || path.contains("authorize") || path.contains("/auth/")
            || path.contains("/gateway")
        return looksLikeLogin ? .signedOut : .unknown
    }
}

/// Bridges WebKit's cookie-change callback to a closure.
private final class CookieObserver: NSObject, WKHTTPCookieStoreObserver {
    let onChange: @MainActor () -> Void
    init(onChange: @escaping @MainActor () -> Void) { self.onChange = onChange }

    func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        Task { @MainActor in onChange() }
    }
}
