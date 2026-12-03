import Foundation
import OSLog

/// Central logging. View output in Xcode's console or Console.app (filter by the bundle id).
enum Log {
    private static let subsystem = Bundle.main.bundleIdentifier ?? "com.maxpolwin.nature"

    static let navigation = Logger(subsystem: subsystem, category: "navigation")
    static let webView = Logger(subsystem: subsystem, category: "webview")
    static let auth = Logger(subsystem: subsystem, category: "auth")

    /// Returns `scheme://host/path` only. Query strings and fragments can carry
    /// sign-in tokens, so they must never reach a log line.
    static func redacted(_ url: URL?) -> String {
        guard let url, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return "<none>"
        }
        components.query = nil
        components.fragment = nil
        components.user = nil
        components.password = nil
        return components.string ?? "<invalid>"
    }
}
