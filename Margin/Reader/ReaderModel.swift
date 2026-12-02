import Foundation
import Observation
import SwiftData
import SwiftUI

/// State and logic for one open article.
@MainActor
@Observable
final class ReaderModel {
    enum Phase: Equatable {
        case loading
        case ready
        case failed(String)
    }

    struct ImageItem: Identifiable { let url: URL; var id: String { url.absoluteString } }
    struct LinkItem: Identifiable { let url: URL; var id: String { url.absoluteString } }

    let url: URL
    private(set) var phase: Phase = .loading
    private(set) var article: Article?
    private(set) var hasSelection = false
    private(set) var isRendered = false
    private(set) var orphanedCount = 0
    private(set) var minutesToRead: Int?
    var editingHighlight: Highlight?
    var image: ImageItem?
    var externalLink: LinkItem?

    @ObservationIgnored let bridge = ReaderBridge()
    @ObservationIgnored private let loader = ArticleLoader()
    @ObservationIgnored private var pageReady = false
    @ObservationIgnored private var content: ArticleContent?
    @ObservationIgnored private var context: ModelContext?
    @ObservationIgnored private var session: SessionKeeper?
    @ObservationIgnored private(set) var speech: SpeechController?
    @ObservationIgnored private var settings = ReaderSettings()
    @ObservationIgnored private var pendingScrollTo: String?
    @ObservationIgnored var openArticle: ((URL) -> Void)?

    init(url: URL, scrollTo highlightID: String? = nil) {
        self.url = url
        self.pendingScrollTo = highlightID
        bridge.onEvent = { [weak self] event in self?.handle(event) }
        bridge.webView.onHighlightCommand = { [weak self] in
            Task { await self?.highlightSelection(.yellow) }
        }
    }

    // MARK: Lifecycle

    var key: String { NatureLink.key(for: url) }

    func start(context: ModelContext, session: SessionKeeper, speech: SpeechController, settings: ReaderSettings) async {
        guard self.context == nil else { return }
        self.context = context
        self.session = session
        self.speech = speech
        self.settings = settings
        bridge.setBackground(settings.theme)

        let article = fetchOrCreateArticle()
        article.lastOpenedAt = .now
        self.article = article

        if let cached = article.content, cached.hasFullText {
            Log.reader.debug("Rendering cached full text")
            show(cached)
            return
        }
        await reload(fallback: article.content)
    }

    func stop() {
        loader.cancel()
        bridge.tearDown()
        save()
    }

    /// Fetches fresh content from nature.com (e.g. after signing in).
    func reload(fallback: ArticleContent? = nil) async {
        phase = .loading
        do {
            let fresh = try await loader.load(url)
            article?.apply(fresh)
            if fresh.hasFullText { session?.noteFullTextAccess() }
            save()
            show(fresh)
        } catch is CancellationError {
            return
        } catch {
            Log.reader.error("Load failed: \(error.localizedDescription, privacy: .public)")
            if let fallback {
                show(fallback)
            } else {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    private func fetchOrCreateArticle() -> Article {
        let key = NatureLink.key(for: url)
        let descriptor = FetchDescriptor<Article>(predicate: #Predicate { $0.key == key })
        if let existing = try? context?.fetch(descriptor).first { return existing }
        let article = Article(url: url)
        context?.insert(article)
        return article
    }

    private func show(_ content: ArticleContent) {
        self.content = content
        phase = .ready
        let words = content.sections.filter { !$0.back }.reduce(0) { $0 + $1.html.split(separator: " ").count }
        minutesToRead = words > 200 ? max(1, words / 230) : nil
        Task { await render() }
    }

    private func render() async {
        guard pageReady, let content, let article else { return }
        do {
            let payload: [String: Any] = [
                "article": try content.jsonObject(),
                "highlights": article.highlights.map(\.jsObject),
                "settings": settings.jsObject,
                "progress": pendingScrollTo == nil ? article.progress : 0
            ]
            await bridge.call("Margin.render(payload); return true;", ["payload": payload])
            await reattachSpeechIfPlaying()
            if let id = pendingScrollTo {
                pendingScrollTo = nil
                try? await Task.sleep(for: .milliseconds(250))
                await bridge.call("return Margin.scrollToHighlight(id);", ["id": id])
            }
        } catch {
            Log.reader.error("Render payload failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Events from reader.js

    private func handle(_ event: ReaderEvent) {
        switch event {
        case .ready:
            pageReady = true
            Task { await render() }
        case .rendered(let orphaned, _):
            isRendered = true
            orphanedCount = orphaned.count
            for h in article?.highlights ?? [] { h.isOrphaned = orphaned.contains(h.id) }
        case .selection(let active):
            withAnimation(.snappy(duration: 0.2)) { hasSelection = active }
        case .tapHighlight(let id):
            editingHighlight = article?.highlights.first { $0.id == id }
        case .link(let target):
            route(target)
        case .image(let src):
            image = ImageItem(url: src)
        case .progress(let value):
            article?.progress = value
        case .log(let message):
            Log.reader.debug("js: \(message, privacy: .public)")
        }
    }

    private func route(_ target: URL) {
        if NatureLink.isArticle(target) {
            let canonical = NatureLink.canonical(target)
            if NatureLink.key(for: canonical) != NatureLink.key(for: url) {
                openArticle?(canonical)
            }
        } else if target.scheme == "https" || target.scheme == "http" || target.scheme == "mailto" {
            externalLink = LinkItem(url: target)
        }
    }

    // MARK: Highlights

    func highlightSelection(_ color: HighlightColor) async {
        guard let article,
              let raw = await bridge.call("return Margin.highlightSelection(color);", ["color": color.rawValue]) as? [String: Any],
              let id = raw["id"] as? String, let exact = raw["exact"] as? String
        else { return }
        let h = Highlight(
            id: id,
            exact: exact,
            prefix: raw["prefix"] as? String ?? "",
            suffix: raw["suffix"] as? String ?? "",
            start: (raw["start"] as? NSNumber)?.intValue ?? 0,
            end: (raw["end"] as? NSNumber)?.intValue ?? 0,
            color: color,
            section: raw["section"] as? String ?? ""
        )
        context?.insert(h)
        h.article = article
        hasSelection = false
        save()
        Log.reader.debug("Highlight created (\(exact.count, privacy: .public) chars)")
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    func highlightAndAnnotate() async {
        await highlightSelection(.yellow)
        if let latest = article?.highlights.max(by: { $0.createdAt < $1.createdAt }) {
            editingHighlight = latest
        }
    }

    func update(_ highlight: Highlight) {
        save()
        Task {
            await bridge.call("Margin.updateHighlight(id, color, hasNote); return true;",
                              ["id": highlight.id, "color": highlight.colorRaw, "hasNote": highlight.hasNote])
        }
    }

    func delete(_ highlight: Highlight) {
        let id = highlight.id
        context?.delete(highlight)
        save()
        Task { await bridge.call("Margin.removeHighlight(id); return true;", ["id": id]) }
    }

    func scroll(to highlight: Highlight) {
        Task { await bridge.call("return Margin.scrollToHighlight(id);", ["id": highlight.id]) }
    }

    // MARK: Listening (text to speech)

    /// Starts reading aloud from the first paragraph on screen (or toggles if already playing).
    func listen() async {
        guard let speech, phase == .ready else { return }
        if speech.isPlaying(articleKey: key) {
            speech.togglePlayPause()
            return
        }
        let paragraphs = await speechParagraphs()
        var start = 0
        if (article?.progress ?? 0) > 0.02,
           let visible = await bridge.call("return Margin.firstVisibleParagraph();") as? NSNumber {
            start = visible.intValue
        }
        speech.onParagraph = { [weak self] i in self?.markSpeaking(i) }
        speech.start(articleKey: key, title: article?.title ?? "Article",
                     subtitle: [article?.journal, article?.authorsLine].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                     paragraphs: paragraphs, from: start)
    }

    /// Reads from the paragraph currently at the top of the screen.
    func listenFromHere() async {
        guard let speech, speech.isPlaying(articleKey: key),
              let visible = await bridge.call("return Margin.firstVisibleParagraph();") as? NSNumber else { return }
        speech.jump(toParagraph: visible.intValue)
    }

    private func speechParagraphs() async -> [(index: Int, text: String, isHeading: Bool)] {
        let raw = await bridge.call("return Margin.speechParagraphs();") as? [[String: Any]] ?? []
        return raw.compactMap { p in
            guard let i = (p["index"] as? NSNumber)?.intValue, let text = p["text"] as? String else { return nil }
            return (index: i, text: text, isHeading: (p["kind"] as? String) == "heading")
        }
    }

    private func markSpeaking(_ paragraph: Int?) {
        Task {
            if let paragraph {
                await bridge.call("return Margin.markSpeaking(i, true);", ["i": paragraph])
            } else {
                await bridge.call("Margin.clearSpeaking(); return true;")
            }
        }
    }

    /// After a re-render (or reopening the article) keep follow-along in sync.
    private func reattachSpeechIfPlaying() async {
        guard let speech, speech.isPlaying(articleKey: key) else { return }
        _ = await speechParagraphs()          // assigns paragraph anchors in the new DOM
        speech.onParagraph = { [weak self] i in self?.markSpeaking(i) }
        markSpeaking(speech.currentParagraph)
    }

    // MARK: Library + settings

    func toggleSaved() {
        guard let article else { return }
        article.isSaved.toggle()
        article.savedAt = article.isSaved ? .now : nil
        save()
    }

    func apply(_ newSettings: ReaderSettings) {
        settings = newSettings
        bridge.setBackground(newSettings.theme)
        Task { await bridge.call("Margin.applySettings(s); return true;", ["s": newSettings.jsObject]) }
    }

    var pdfURL: URL? { content?.pdfURL.flatMap(URL.init(string:)) }
    var isAbstractOnly: Bool { content.map { !$0.hasFullText } ?? false }

    func save() {
        guard let context, context.hasChanges else { return }
        do { try context.save() } catch {
            Log.store.error("Save failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
