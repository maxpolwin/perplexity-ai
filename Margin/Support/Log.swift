import OSLog

/// Unified logging. Debug messages are compiled in from the start and visible in
/// Console.app (filter by subsystem). Dynamic values default to `.private`, so URLs
/// and titles are redacted in release logs. Cookie *values* are never logged.
enum Log {
    static let subsystem = Bundle.main.bundleIdentifier ?? "Margin"

    static let session = Logger(subsystem: subsystem, category: "session")
    static let reader = Logger(subsystem: subsystem, category: "reader")
    static let loader = Logger(subsystem: subsystem, category: "loader")
    static let feed = Logger(subsystem: subsystem, category: "feed")
    static let store = Logger(subsystem: subsystem, category: "store")
    static let web = Logger(subsystem: subsystem, category: "web")
    static let speech = Logger(subsystem: subsystem, category: "speech")
}
