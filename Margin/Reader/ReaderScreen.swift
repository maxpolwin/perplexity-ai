import SwiftData
import SwiftUI
import WebKit

/// Content layer: the reader web view. Functional layer: system toolbar plus a
/// floating glass highlight bar that appears while text is selected.
struct ReaderScreen: View {
    @Environment(\.modelContext) private var context
    @Environment(SessionKeeper.self) private var session
    @Environment(SpeechController.self) private var speech
    @Environment(\.openArticle) private var openArticle
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var model: ReaderModel
    @State private var showAppearance = false
    @State private var showHighlights = false
    private var settings = ReaderSettingsStorage()

    init(url: URL, scrollTo highlightID: String? = nil) {
        _model = State(initialValue: ReaderModel(url: url, scrollTo: highlightID))
    }

    var body: some View {
        ZStack {
            Color(uiColor: settings.theme.background).ignoresSafeArea()
            ReaderWebContainer(webView: model.bridge.webView)
                .ignoresSafeArea(edges: .bottom)
                .opacity(model.isRendered && model.phase == .ready ? 1 : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: model.isRendered)
            overlay
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .preferredColorScheme(settings.theme.colorScheme)
        .safeAreaBar(edge: .bottom) {
            if model.hasSelection {
                HighlightBar(
                    onColor: { color in Task { await model.highlightSelection(color) } },
                    onNote: { Task { await model.highlightAndAnnotate() } }
                )
                .padding(.bottom, 8)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            } else if speech.articleKey == model.key, speech.status != .idle {
                ListenBar(onReadFromHere: { Task { await model.listenFromHere() } })
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            } else if case .failed(let message) = speech.status, speech.articleKey == nil {
                SpeechNotice(message: message) { speech.stop() }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
        }
        .sheet(item: $model.editingHighlight) { h in
            HighlightEditor(highlight: h, onChange: { model.update(h) }, onDelete: { model.delete(h) })
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $model.image) { item in
            ImageViewer(url: item.url)
        }
        .sheet(item: $model.externalLink) { item in
            SafariView(url: item.url).ignoresSafeArea()
        }
        .sheet(isPresented: $showHighlights) {
            ArticleHighlightsSheet(article: model.article) { h in
                showHighlights = false
                model.scroll(to: h)
            }
            .presentationDetents([.medium, .large])
        }
        .task {
            model.openArticle = { openArticle($0) }
            await model.start(context: context, session: session, speech: speech, settings: settings.value)
        }
        .onDisappear { model.save() }
        .onChange(of: settings.value) { _, new in model.apply(new) }
    }

    @ViewBuilder
    private var overlay: some View {
        switch model.phase {
        case .loading:
            VStack(spacing: 14) {
                ProgressView()
                Text(model.article?.title.isEmpty == false ? model.article!.title : "Opening article")
                    .font(.system(.headline, design: .serif))
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .padding(.horizontal, 32)
                Text("Loading from nature.com with your session")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        case .failed(let message):
            ContentUnavailableView {
                Label("Couldn't open article", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try again") { Task { await model.reload() } }
                    .buttonStyle(.glassProminent)
                Button("Open on nature.com") { model.externalLink = .init(url: model.url) }
            }
        case .ready:
            if !model.isRendered { ProgressView() }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button(speech.isPlaying(articleKey: model.key) && speech.isPlaying ? "Pause listening" : "Listen",
                   systemImage: speech.isPlaying(articleKey: model.key) && speech.isPlaying ? "pause.fill" : "headphones") {
                Task { await model.listen() }
            }
            .disabled(model.phase != .ready)
            Button("Appearance", systemImage: "textformat.size") { showAppearance = true }
                .popover(isPresented: $showAppearance) {
                    AppearancePanel()
                        .padding(20)
                        .frame(minWidth: 300)
                        .presentationCompactAdaptation(.popover)
                }
            Button(model.article?.isSaved == true ? "Remove from Library" : "Save to Library",
                   systemImage: model.article?.isSaved == true ? "bookmark.fill" : "bookmark") {
                model.toggleSaved()
            }
            Menu("More", systemImage: "ellipsis") {
                if let count = model.article?.highlights.count, count > 0 {
                    Button("Highlights (\(count))", systemImage: "highlighter") { showHighlights = true }
                }
                ShareLink(item: model.url) { Label("Share link", systemImage: "square.and.arrow.up") }
                Button("Open on nature.com", systemImage: "safari") { model.externalLink = .init(url: model.url) }
                if let pdf = model.pdfURL {
                    Button("Open PDF", systemImage: "doc.richtext") { model.externalLink = .init(url: pdf) }
                }
                Divider()
                Button("Reload from nature.com", systemImage: "arrow.clockwise") {
                    Task { await model.reload(fallback: model.article?.content) }
                }
                if let minutes = model.minutesToRead {
                    Text("About \(minutes) min read")
                }
                if model.orphanedCount > 0 {
                    Text("\(model.orphanedCount) highlight(s) no longer match the text")
                }
            }
        }
    }
}

/// Hosts the long-lived reader web view owned by the model.
struct ReaderWebContainer: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

/// Floating glass control shown while text is selected.
struct HighlightBar: View {
    var onColor: (HighlightColor) -> Void
    var onNote: () -> Void

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                ForEach(HighlightColor.allCases) { c in
                    Button { onColor(c) } label: {
                        Image(systemName: c.symbol)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(c.color)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .accessibilityLabel("Highlight \(c.name)")
                    .accessibilityHint("Shown with a \(c.underline)")
                }
                Button(action: onNote) {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.circle)
                .accessibilityLabel("Highlight and add note")
            }
        }
    }
}

/// Typography controls. Used in the reader popover and in Account settings.
struct AppearancePanel: View {
    private var s = ReaderSettingsStorage()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Picker("Theme", selection: s.$theme) {
                ForEach(ReaderTheme.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)

            Picker("Font", selection: s.$font) {
                ForEach(ReaderFont.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)

            HStack {
                Button { s.fontSize = max(14, s.fontSize - 1) } label: {
                    Image(systemName: "textformat.size.smaller").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Smaller text")
                Spacer()
                Text("\(Int(s.fontSize)) pt").monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                Button { s.fontSize = min(30, s.fontSize + 1) } label: {
                    Image(systemName: "textformat.size.larger").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Larger text")
            }

            LabeledContent("Line spacing") {
                Slider(value: s.$lineHeight, in: 1.3...2.0, step: 0.05)
                    .frame(maxWidth: 160)
            }
            LabeledContent("Line width") {
                Slider(value: s.$measure, in: 26...44, step: 1)
                    .frame(maxWidth: 160)
            }
        }
    }
}

/// Edit colour and note of a highlight; copy, share or delete it.
struct HighlightEditor: View {
    @Bindable var highlight: Highlight
    var onChange: () -> Void
    var onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(highlight.exact)
                        .font(.system(.body, design: .serif))
                        .textSelection(.enabled)
                        .padding(.vertical, 4)
                        .overlay(alignment: .leading) {
                            Rectangle().fill(highlight.color.color).frame(width: 3).offset(x: -12)
                        }
                } footer: {
                    if !highlight.section.isEmpty { Text(highlight.section) }
                }

                Section("Colour") {
                    HStack(spacing: 12) {
                        ForEach(HighlightColor.allCases) { c in
                            Button {
                                highlight.color = c
                                onChange()
                            } label: {
                                VStack(spacing: 4) {
                                    Image(systemName: c.symbol)
                                        .font(.title3)
                                        .foregroundStyle(c.color)
                                    Text(c.name).font(.caption2)
                                        .foregroundStyle(highlight.color == c ? HierarchicalShapeStyle.primary : HierarchicalShapeStyle.secondary)
                                }
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .overlay(alignment: .bottom) {
                                    if highlight.color == c {
                                        Capsule().frame(width: 18, height: 2).offset(y: 4)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(c.name)
                            .accessibilityAddTraits(highlight.color == c ? .isSelected : [])
                        }
                    }
                }

                Section("Note") {
                    TextField("Add a note", text: $highlight.note, axis: .vertical)
                        .lineLimit(3...12)
                        .onSubmit(onChange)
                }

                Section {
                    Button("Copy quote", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = highlight.exact
                    }
                    ShareLink(item: MarkdownExport.quote(highlight)) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    Button("Delete highlight", systemImage: "trash", role: .destructive) {
                        confirmDelete = true
                    }
                    .confirmationDialog("Delete this highlight?", isPresented: $confirmDelete, titleVisibility: .visible) {
                        Button("Delete", role: .destructive) {
                            onDelete()
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("Highlight")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onChange()
                        dismiss()
                    }
                }
            }
        }
    }
}

/// Highlights of the open article; tap to jump.
struct ArticleHighlightsSheet: View {
    let article: Article?
    var onSelect: (Highlight) -> Void

    var body: some View {
        NavigationStack {
            List {
                ForEach(article?.highlights.sorted { $0.start < $1.start } ?? []) { h in
                    Button { onSelect(h) } label: { HighlightRow(highlight: h, showArticle: false) }
                        .buttonStyle(.plain)
                }
            }
            .navigationTitle("Highlights")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// Full-resolution figure viewer with pinch zoom (a bare web view does this well).
struct ImageViewer: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZoomableImageView(url: url)
                .ignoresSafeArea(edges: .bottom)
                .background(Color.black)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close", systemImage: "xmark") { dismiss() }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        ShareLink(item: url)
                    }
                }
        }
    }
}

struct ZoomableImageView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .zero, configuration: config)
        view.isOpaque = false
        view.backgroundColor = .black
        let src = url.absoluteString
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
        let html = """
        <!doctype html><meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src https:; style-src 'unsafe-inline'">
        <style>html,body{margin:0;height:100%;background:#000;display:flex;align-items:center;justify-content:center}
        img{max-width:100%;max-height:100%;background:#fff}</style><img src="\(src)" alt="">
        """
        view.loadHTMLString(html, baseURL: nil)
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
