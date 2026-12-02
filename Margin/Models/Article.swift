import Foundation
import SwiftData

/// An article the user has opened. It appears in the Library once saved or highlighted.
@Model
final class Article {
    @Attribute(.unique) var key: String
    var urlString: String
    var doi: String?
    var title: String
    var journal: String?
    var authors: [String]
    var publishedText: String?
    var isSaved: Bool
    var savedAt: Date?
    var lastOpenedAt: Date
    var progress: Double
    var hasFullText: Bool
    var contentUpdatedAt: Date?
    @Attribute(.externalStorage) var contentData: Data?

    @Relationship(deleteRule: .cascade, inverse: \Highlight.article)
    var highlights: [Highlight] = []

    init(url: URL, title: String = "") {
        self.key = NatureLink.key(for: url)
        self.urlString = url.absoluteString
        self.title = title
        self.authors = []
        self.isSaved = false
        self.lastOpenedAt = .now
        self.progress = 0
        self.hasFullText = false
    }

    var url: URL? { URL(string: urlString) }

    var inLibrary: Bool { isSaved || !highlights.isEmpty }

    var content: ArticleContent? {
        get { contentData.flatMap { try? JSONDecoder().decode(ArticleContent.self, from: $0) } }
        set {
            contentData = newValue.flatMap { try? JSONEncoder().encode($0) }
            contentUpdatedAt = newValue == nil ? nil : .now
        }
    }

    /// `publishedText` comes from page metadata, e.g. "2021/07/15" or "2021-07-15".
    var publishedDate: Date? {
        guard let t = publishedText?.replacingOccurrences(of: "/", with: "-"), t.count >= 10 else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: String(t.prefix(10)))
    }

    var authorsLine: String {
        switch authors.count {
        case 0: ""
        case 1...3: authors.joined(separator: ", ")
        default: "\(authors[0]) et al."
        }
    }

    func apply(_ c: ArticleContent) {
        content = c
        if !c.title.isEmpty { title = c.title }
        doi = c.doi ?? doi
        journal = c.journal ?? journal
        authors = c.authors.isEmpty ? authors : c.authors
        publishedText = c.published ?? publishedText
        hasFullText = c.hasFullText
    }
}
