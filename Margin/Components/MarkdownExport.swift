import Foundation

/// Plain-text exports of highlights (Markdown, works in Notes, Obsidian, Bear).
enum MarkdownExport {
    static func quote(_ h: Highlight) -> String {
        var out = "> " + h.exact.replacingOccurrences(of: "\n", with: "\n> ")
        if h.hasNote { out += "\n\n" + h.note }
        if let a = h.article { out += "\n\n" + citation(a) }
        return out
    }

    static func citation(_ a: Article) -> String {
        var parts: [String] = []
        if !a.authorsLine.isEmpty { parts.append(a.authorsLine) }
        parts.append("*\(a.title)*")
        if let j = a.journal { parts.append(j) }
        if let d = a.publishedText { parts.append(d) }
        var line = "Source: " + parts.joined(separator: ", ")
        if let doi = a.doi { line += ". https://doi.org/\(doi)" } else { line += ". \(a.urlString)" }
        return line
    }

    static func library(_ articles: [Article]) -> String {
        var out = "# Highlights\n"
        for a in articles where !a.highlights.isEmpty {
            out += "\n## \(a.title)\n\n" + citation(a) + "\n"
            for h in a.highlights.sorted(by: { $0.start < $1.start }) {
                out += "\n- [\(h.color.name)] " + h.exact.replacingOccurrences(of: "\n", with: " ")
                if h.hasNote { out += "\n  - Note: " + h.note.replacingOccurrences(of: "\n", with: " ") }
            }
            out += "\n"
        }
        return out
    }
}
