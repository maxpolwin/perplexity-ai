import SwiftUI

/// Feed or library row: kicker, serif title, authors. No cards, no chrome.
struct ArticleRow: View {
    var journal: String?
    var date: Date?
    var dateText: String?
    var title: String
    var authors: String
    var summary: String?
    var badge: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(kicker)
                    .font(.caption.weight(.medium))
                    .textCase(.uppercase)
                    .kerning(0.4)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let badge {
                    Label(badge, systemImage: "highlighter")
                        .labelStyle(.titleAndIcon)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            Text(title)
                .font(.system(.title3, design: .serif).weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(4)
            if !authors.isEmpty {
                Text(authors)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if let summary, !summary.isEmpty {
                Text(summary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    private var kicker: String {
        var parts: [String] = []
        if let journal, !journal.isEmpty { parts.append(journal) }
        if let date { parts.append(date.formatted(date: .abbreviated, time: .omitted)) }
        else if let dateText, !dateText.isEmpty { parts.append(dateText) }
        return parts.joined(separator: " · ")
    }
}

/// A highlight quote with its colour shape, note and (optionally) source article.
struct HighlightRow: View {
    let highlight: Highlight
    var showArticle = true

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: highlight.color.symbol)
                .font(.caption)
                .foregroundStyle(highlight.color.color)
                .padding(.top, 5)
                .accessibilityLabel(highlight.color.name)
            VStack(alignment: .leading, spacing: 6) {
                Text(highlight.exact)
                    .font(.system(.body, design: .serif))
                    .lineLimit(6)
                if highlight.hasNote {
                    Text(highlight.note)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(4)
                }
                HStack(spacing: 6) {
                    if showArticle, let title = highlight.article?.title, !title.isEmpty {
                        Text(title).lineLimit(1)
                    } else if !highlight.section.isEmpty {
                        Text(highlight.section)
                    }
                    if highlight.isOrphaned {
                        Label("Text changed", systemImage: "exclamationmark.triangle")
                            .labelStyle(.titleAndIcon)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

/// Slow, ambient gradient blobs for non-reading surfaces. Static under Reduce Motion.
struct AmbientBackdrop: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var rotate = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(red: 10 / 255, green: 14 / 255, blue: 20 / 255)
                blob(colors: [Color(red: 0.49, green: 0.61, blue: 1.0), Color(red: 0.34, green: 0.71, blue: 0.91)])
                    .frame(width: geo.size.width * 0.9, height: geo.size.width * 0.9)
                    .offset(x: -geo.size.width * 0.35, y: -geo.size.height * 0.32)
                    .rotationEffect(.degrees(rotate ? 360 : 0))
                    .opacity(0.32)
                blob(colors: [Color(red: 0.8, green: 0.47, blue: 0.65), Color(red: 0.9, green: 0.62, blue: 0.0)])
                    .frame(width: geo.size.width * 0.8, height: geo.size.width * 0.8)
                    .offset(x: geo.size.width * 0.4, y: geo.size.height * 0.3)
                    .rotationEffect(.degrees(rotate ? -360 : 0))
                    .opacity(0.22)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            // Static under Reduce Motion, and during UI tests (endless animations slow XCUITest snapshots).
            guard !reduceMotion, !ProcessInfo.processInfo.arguments.contains("-MarginUITesting") else { return }
            withAnimation(.linear(duration: 50).repeatForever(autoreverses: false)) { rotate = true }
        }
    }

    private func blob(colors: [Color]) -> some View {
        Ellipse()
            .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            .blur(radius: 70)
    }
}
