import SwiftUI

/// Latest articles from the chosen journals' RSS feeds.
struct LatestView: View {
    @Environment(FeedStore.self) private var feeds
    @State private var path = NavigationPath()
    @State private var showJournals = false

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if let error = feeds.lastError, feeds.items.isEmpty {
                    ContentUnavailableView {
                        Label("No articles", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(error)
                    } actions: {
                        Button("Retry") { Task { await feeds.refresh() } }
                    }
                    .listRowSeparator(.hidden)
                }
                ForEach(feeds.items) { item in
                    NavigationLink(value: Route.reader(item.link, highlightID: nil)) {
                        ArticleRow(journal: feeds.selectedCodes.count > 1 ? item.journal : nil,
                                   date: item.date, title: item.title,
                                   authors: item.authorsLine, summary: item.summary)
                    }
                    .disabled(!NatureLink.isArticle(item.link))
                }
            }
            .listStyle(.plain)
            .overlay {
                if feeds.items.isEmpty && feeds.isLoading { ProgressView() }
            }
            .refreshable { await feeds.refresh() }
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Journals", systemImage: "line.3.horizontal.decrease") { showJournals = true }
                }
            }
            .sheet(isPresented: $showJournals) {
                JournalPicker()
                    .presentationDetents([.medium, .large])
                    .onDisappear { Task { await feeds.refresh() } }
            }
            .task { await feeds.refreshIfNeeded() }
            .readerNavigation(path: $path)
        }
    }

    private var title: String {
        feeds.selectedJournals.count == 1 ? feeds.selectedJournals[0].name : "Latest"
    }
}

struct JournalPicker: View {
    @Environment(FeedStore.self) private var feeds
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(Journal.all) { journal in
                Button { feeds.toggle(journal) } label: {
                    HStack {
                        Text(journal.name).foregroundStyle(.primary)
                        Spacer()
                        if feeds.selectedCodes.contains(journal.code) {
                            Image(systemName: "checkmark").foregroundStyle(.tint)
                                .accessibilityLabel("Selected")
                        }
                    }
                    .frame(minHeight: 44)
                }
            }
            .navigationTitle("Journals")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}
