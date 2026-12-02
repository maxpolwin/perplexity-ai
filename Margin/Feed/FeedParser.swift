import Foundation

struct FeedItem: Identifiable, Hashable, Sendable {
    var id: String { link.absoluteString }
    var title: String
    var link: URL
    var authors: [String]
    var date: Date?
    var summary: String?
    var journal: String
    var doi: String?

    var authorsLine: String {
        switch authors.count {
        case 0: ""
        case 1...2: authors.joined(separator: ", ")
        default: "\(authors[0]) et al."
        }
    }
}

/// Tolerant RSS 1.0 (RDF, used by nature.com), RSS 2.0 and Atom parser.
final class FeedParser: NSObject, XMLParserDelegate {
    private var items: [FeedItem] = []
    private var fields: [String: [String]]?
    private var buffer = ""
    private let journal: String

    private init(journal: String) { self.journal = journal }

    static func parse(_ data: Data, journal: String) -> [FeedItem] {
        let delegate = FeedParser(journal: journal)
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.shouldResolveExternalEntities = false   // no XXE
        parser.delegate = delegate
        if !parser.parse() {
            Log.feed.error("Feed parse error for \(journal, privacy: .public): \(parser.parserError?.localizedDescription ?? "?", privacy: .public)")
        }
        return delegate.items
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let name = elementName.lowercased()
        if name == "item" || name == "entry" {
            fields = [:]
            if let about = attributeDict["rdf:about"] { fields?["rdf:about"] = [about] }
        } else if fields != nil, name == "link", let href = attributeDict["href"] {
            fields?["link", default: []].append(href)
        }
        buffer = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if buffer.count < 20_000 { buffer += string }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if buffer.count < 20_000 { buffer += String(decoding: CDATABlock, as: UTF8.self) }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        let name = elementName.lowercased()
        if name == "item" || name == "entry" {
            if let f = fields, let item = makeItem(f) { items.append(item) }
            fields = nil
        } else if fields != nil {
            let value = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { fields?[name, default: []].append(value) }
        }
        buffer = ""
    }

    private func makeItem(_ f: [String: [String]]) -> FeedItem? {
        let linkString = f["link"]?.first ?? f["prism:url"]?.first ?? f["rdf:about"]?.first ?? f["id"]?.first
        guard let linkString, let link = URL(string: linkString), link.scheme == "https" || link.scheme == "http"
        else { return nil }
        let rawTitle = f["title"]?.first ?? f["dc:title"]?.first ?? ""
        let title = Self.plainText(rawTitle)
        guard !title.isEmpty else { return nil }

        let dateString = f["dc:date"]?.first ?? f["prism:publicationdate"]?.first
            ?? f["pubdate"]?.first ?? f["updated"]?.first ?? f["published"]?.first
        let authors = (f["dc:creator"] ?? f["author"] ?? f["name"] ?? []).map(Self.plainText).filter { !$0.isEmpty }
        let summaryRaw = f["content:encoded"]?.first ?? f["description"]?.first ?? f["summary"]?.first
        var doi = f["prism:doi"]?.first
        if doi == nil, let ident = f["dc:identifier"]?.first, ident.lowercased().hasPrefix("doi:") {
            doi = String(ident.dropFirst(4))
        }

        return FeedItem(
            title: title,
            link: NatureLink.isArticle(link) ? NatureLink.canonical(link) : link,
            authors: authors,
            date: dateString.flatMap(Self.date(from:)),
            summary: summaryRaw.map(Self.cleanSummary).flatMap { $0.isEmpty ? nil : $0 },
            journal: f["prism:publicationname"]?.first ?? journal,
            doi: doi
        )
    }

    // MARK: Text helpers

    static func plainText(_ html: String) -> String {
        // Block-level tags become spaces ("</p>We" must not glue words); inline tags vanish ("H<sub>2</sub>O").
        var s = html.replacingOccurrences(of: "(?i)</?(p|div|br|li|ul|ol|h[1-6]|tr|td|blockquote)\\b[^>]*>",
                                          with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let entities = ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'", "&nbsp;": " "]
        for (k, v) in entities { s = s.replacingOccurrences(of: k, with: v) }
        s = s.replacingOccurrences(of: "&#(\\d+);", with: "", options: .regularExpression)
        return s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// nature.com descriptions start with "Nature, Published online: …; doi:…". Drop that.
    static func cleanSummary(_ html: String) -> String {
        var s = plainText(html)
        s = s.replacingOccurrences(of: "^.{0,120}?doi:\\s*\\S+\\s*", with: "", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let isoFull: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let isoDay: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withFullDate]
        return f
    }()

    private static let rfc822: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return f
    }()

    static func date(from s: String) -> Date? {
        isoFull.date(from: s) ?? isoDay.date(from: String(s.prefix(10))) ?? rfc822.date(from: s)
    }
}
