import Foundation
import Observation

struct Journal: Identifiable, Hashable, Sendable {
    var id: String { code }
    let code: String
    let name: String
    var feedURL: URL { URL(string: "https://www.nature.com/\(code).rss")! }

    static let all: [Journal] = [
        Journal(code: "nature", name: "Nature"),
        Journal(code: "ncomms", name: "Nature Communications"),
        Journal(code: "natmachintell", name: "Nature Machine Intelligence"),
        Journal(code: "nclimate", name: "Nature Climate Change"),
        Journal(code: "nenergy", name: "Nature Energy"),
        Journal(code: "natsustain", name: "Nature Sustainability"),
        Journal(code: "nathumbehav", name: "Nature Human Behaviour"),
        Journal(code: "nphys", name: "Nature Physics"),
        Journal(code: "nmat", name: "Nature Materials"),
        Journal(code: "natelectron", name: "Nature Electronics"),
        Journal(code: "nbt", name: "Nature Biotechnology"),
        Journal(code: "nm", name: "Nature Medicine"),
        Journal(code: "nmeth", name: "Nature Methods"),
        Journal(code: "neuro", name: "Nature Neuroscience"),
        Journal(code: "srep", name: "Scientific Reports")
    ]
}

/// Latest articles from the selected journals' public RSS feeds.
/// Feeds are fetched without cookies (ephemeral session): no account data involved.
@MainActor
@Observable
final class FeedStore {
    private(set) var items: [FeedItem] = []
    private(set) var isLoading = false
    private(set) var lastError: String?
    private(set) var lastLoaded: Date?

    private(set) var selectedCodes: [String]

    func toggle(_ journal: Journal) {
        if let i = selectedCodes.firstIndex(of: journal.code) {
            guard selectedCodes.count > 1 else { return }   // keep at least one feed
            selectedCodes.remove(at: i)
        } else {
            selectedCodes.append(journal.code)
        }
        UserDefaults.standard.set(selectedCodes, forKey: "feed.journals")
        lastLoaded = nil
    }

    var selectedJournals: [Journal] { Journal.all.filter { selectedCodes.contains($0.code) } }

    @ObservationIgnored private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieAcceptPolicy = .never
        c.httpShouldSetCookies = false
        c.timeoutIntervalForRequest = 20
        return URLSession(configuration: c)
    }()

    init() {
        selectedCodes = UserDefaults.standard.stringArray(forKey: "feed.journals") ?? ["nature"]
    }

    func refreshIfNeeded() async {
        if let lastLoaded, Date().timeIntervalSince(lastLoaded) < 15 * 60, !items.isEmpty { return }
        await refresh()
    }

    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        let journals = selectedJournals
        let session = self.session
        var failures = 0

        let results = await withTaskGroup(of: [FeedItem]?.self) { group in
            for j in journals {
                group.addTask {
                    do {
                        var req = URLRequest(url: j.feedURL)
                        req.setValue("application/rss+xml, application/xml;q=0.9", forHTTPHeaderField: "Accept")
                        let (data, response) = try await session.data(for: req)
                        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 5_000_000 else { return nil }
                        return FeedParser.parse(data, journal: j.name)
                    } catch {
                        Log.feed.error("Feed \(j.code, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
                        return nil
                    }
                }
            }
            var all: [[FeedItem]?] = []
            for await r in group { all.append(r) }
            return all
        }
        failures = results.filter { $0 == nil }.count
        var seen = Set<String>()
        let merged = results.compactMap { $0 }.flatMap { $0 }.filter { seen.insert($0.id).inserted }
        items = merged.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        lastLoaded = Date()
        lastError = failures == journals.count && !journals.isEmpty
            ? "Couldn't load feeds. Check your connection."
            : nil
        Log.feed.debug("Loaded \(self.items.count, privacy: .public) items from \(journals.count, privacy: .public) feeds")
    }
}
