import Foundation
import SwiftData
import SwiftUI

/// A highlighted passage, anchored like a W3C Web Annotation: the exact quote plus
/// surrounding context (TextQuoteSelector) and character offsets (TextPositionSelector)
/// as a hint. Survives small edits to the article.
@Model
final class Highlight {
    @Attribute(.unique) var id: String
    var exact: String
    var prefix: String
    var suffix: String
    var start: Int
    var end: Int
    var colorRaw: String
    var note: String
    var section: String
    var createdAt: Date
    var isOrphaned: Bool
    var article: Article?

    init(id: String, exact: String, prefix: String, suffix: String, start: Int, end: Int,
         color: HighlightColor, section: String) {
        self.id = id
        self.exact = exact
        self.prefix = prefix
        self.suffix = suffix
        self.start = start
        self.end = end
        self.colorRaw = color.rawValue
        self.note = ""
        self.section = section
        self.createdAt = .now
        self.isOrphaned = false
    }

    var color: HighlightColor {
        get { HighlightColor(rawValue: colorRaw) ?? .yellow }
        set { colorRaw = newValue.rawValue }
    }

    var hasNote: Bool { !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Payload for `reader.js` (`Margin.render({highlights})`).
    var jsObject: [String: Any] {
        ["id": id, "exact": exact, "prefix": prefix, "suffix": suffix,
         "start": start, "end": end, "color": colorRaw, "hasNote": hasNote]
    }
}

/// Okabe-Ito based colours, each paired with a distinct shape (UI) and underline
/// style (reader) so they stay distinguishable with any colour-vision deficiency.
enum HighlightColor: String, CaseIterable, Identifiable, Codable {
    case yellow, blue, orange, pink

    var id: String { rawValue }

    var name: String {
        switch self {
        case .yellow: "Yellow"
        case .blue: "Blue"
        case .orange: "Orange"
        case .pink: "Pink"
        }
    }

    var color: Color {
        switch self {
        case .yellow: Color(red: 240 / 255, green: 228 / 255, blue: 66 / 255)
        case .blue: Color(red: 86 / 255, green: 180 / 255, blue: 233 / 255)
        case .orange: Color(red: 230 / 255, green: 159 / 255, blue: 0)
        case .pink: Color(red: 204 / 255, green: 121 / 255, blue: 167 / 255)
        }
    }

    /// Shape cue shown wherever the colour appears in native UI.
    var symbol: String {
        switch self {
        case .yellow: "circle.fill"
        case .blue: "square.fill"
        case .orange: "triangle.fill"
        case .pink: "diamond.fill"
        }
    }

    /// Underline style used in the reader, for VoiceOver hints and the legend.
    var underline: String {
        switch self {
        case .yellow: "solid underline"
        case .blue: "dashed underline"
        case .orange: "dotted underline"
        case .pink: "double underline"
        }
    }
}
