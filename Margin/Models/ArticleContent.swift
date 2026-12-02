import Foundation

/// Article as extracted by `extract.js`. Stored as JSON on `Article.contentData`
/// for offline reading, and handed back to `reader.js` for rendering.
struct ArticleContent: Codable, Sendable, Equatable {
    struct Section: Codable, Sendable, Equatable {
        var id: String?
        var title: String
        var html: String
        var back: Bool
    }

    struct Reference: Codable, Sendable, Equatable {
        var id: String
        var text: String
        var url: String?
        var scholar: String?
    }

    var url: String
    var doi: String?
    var title: String
    var journal: String?
    var published: String?
    var articleType: String?
    var authors: [String]
    var standfirst: String?
    var abstractHTML: String?
    var sections: [Section]
    var references: [Reference]
    var pdfURL: String?
    var paywalled: Bool
    var hasFullText: Bool
    var extractedAt: String?

    var isEmpty: Bool { title.isEmpty && sections.isEmpty && abstractHTML == nil }

    /// JSON-compatible object for `callAsyncJavaScript` arguments.
    func jsonObject() throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(self))
    }
}
