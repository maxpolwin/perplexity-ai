import SwiftData
import SwiftUI

/// Saved and highlighted articles, and every highlight across them.
struct LibraryView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case articles = "Articles", highlights = "Highlights"
        var id: String { rawValue }
    }

    @Environment(\.modelContext) private var context
    @Query(sort: \Article.lastOpenedAt, order: .reverse) private var articles: [Article]
    @Query(sort: \Highlight.createdAt, order: .reverse) private var highlights: [Highlight]
    @State private var mode: Mode = .articles
    @State private var path = NavigationPath()
    @State private var filter = ""
    @State private var pendingRemoval: Article?

    private var library: [Article] {
        articles.filter(\.inLibrary).filter { a in
            filter.isEmpty || a.title.localizedCaseInsensitiveContains(filter)
                || (a.journal ?? "").localizedCaseInsensitiveContains(filter)
                || a.authors.contains { $0.localizedCaseInsensitiveContains(filter) }
        }
    }

    private var filteredHighlights: [Highlight] {
        highlights.filter { h in
            filter.isEmpty || h.exact.localizedCaseInsensitiveContains(filter)
                || h.note.localizedCaseInsensitiveContains(filter)
                || (h.article?.title ?? "").localizedCaseInsensitiveContains(filter)
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                switch mode {
                case .articles: articleRows
                case .highlights: highlightRows
                }
            }
            .listStyle(.plain)
            .overlay { emptyState }
            .navigationTitle("Library")
            .searchable(text: $filter, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Filter")
            .safeAreaInset(edge: .top) {
                Picker("Show", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.bottom, 6)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: MarkdownExport.library(articles.filter { !$0.highlights.isEmpty }),
                              preview: SharePreview("Highlights.md")) {
                        Label("Export highlights", systemImage: "square.and.arrow.up")
                    }
                    .disabled(highlights.isEmpty)
                }
            }
            .confirmationDialog(
                "Remove article and its \(pendingRemoval?.highlights.count ?? 0) highlight(s)?",
                isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
                titleVisibility: .visible
            ) {
                Button("Remove", role: .destructive) {
                    if let a = pendingRemoval { context.delete(a); try? context.save() }
                    pendingRemoval = nil
                }
            }
            .readerNavigation(path: $path)
        }
    }

    @ViewBuilder
    private var articleRows: some View {
        ForEach(library) { a in
            NavigationLink(value: Route.reader(a.url ?? NatureLink.home, highlightID: nil)) {
                ArticleRow(journal: a.journal, date: a.publishedDate, dateText: a.publishedText, title: a.title.isEmpty ? a.urlString : a.title,
                           authors: a.authorsLine,
                           badge: a.highlights.isEmpty ? nil : "\(a.highlights.count)")
            }
            .swipeActions(edge: .trailing) {
                Button(role: .destructive) { remove(a) } label: { Label("Remove", systemImage: "trash") }
            }
        }
    }

    @ViewBuilder
    private var highlightRows: some View {
        ForEach(filteredHighlights) { h in
            NavigationLink(value: Route.reader(h.article?.url ?? NatureLink.home, highlightID: h.id)) {
                HighlightRow(highlight: h)
            }
            .swipeActions(edge: .trailing) {
                Button(role: .destructive) {
                    context.delete(h)
                    try? context.save()
                } label: { Label("Delete", systemImage: "trash") }
            }
            .contextMenu {
                Button("Copy quote", systemImage: "doc.on.doc") { UIPasteboard.general.string = h.exact }
                ShareLink(item: MarkdownExport.quote(h))
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if mode == .articles && library.isEmpty {
            ContentUnavailableView(filter.isEmpty ? "Nothing saved yet" : "No matches",
                                   systemImage: "bookmark",
                                   description: Text(filter.isEmpty ? "Tap the bookmark in an article, or highlight a passage." : ""))
        } else if mode == .highlights && filteredHighlights.isEmpty {
            ContentUnavailableView(filter.isEmpty ? "No highlights yet" : "No matches",
                                   systemImage: "highlighter",
                                   description: Text(filter.isEmpty ? "Select text while reading, then pick a colour." : ""))
        }
    }

    /// Unsaving is instant; an article with highlights asks first (highlights cascade).
    private func remove(_ a: Article) {
        if a.highlights.isEmpty {
            a.isSaved = false
            a.savedAt = nil
            try? context.save()
        } else {
            pendingRemoval = a
        }
    }
}
