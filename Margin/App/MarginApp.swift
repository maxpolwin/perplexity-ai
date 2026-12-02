import SwiftData
import SwiftUI

@main
struct MarginApp: App {
    @State private var session = SessionKeeper()
    @State private var feeds = FeedStore()
    @State private var speech = SpeechController()
    @Environment(\.scenePhase) private var phase
    @AppStorage("app.appearance") private var appearance: AppAppearance = .dark

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(session)
                .environment(feeds)
                .environment(speech)
                .preferredColorScheme(appearance.colorScheme)
                .tint(Color(red: 124 / 255, green: 156 / 255, blue: 255 / 255))
                .task {
                    await ContentBlocker.shared.prepare()
                    await session.bootstrap()
                }
        }
        .modelContainer(for: [Article.self, Highlight.self])
        .onChange(of: phase) { _, newPhase in
            switch newPhase {
            case .active:
                if session.isReady { Task { await session.refreshIfStale() } }
            case .background:
                SessionKeeper.scheduleBackgroundRefresh()
                Task { await session.snapshot() }
            default:
                break
            }
        }
        .backgroundTask(.appRefresh(SessionKeeper.refreshTaskID)) {
            await SessionKeeper.performBackgroundRefresh()
        }
    }
}

struct RootView: View {
    @Environment(SessionKeeper.self) private var session
    @State private var tab: AppTab = .latest

    enum AppTab: Hashable { case latest, library, account, search }

    var body: some View {
        if session.isReady {
            TabView(selection: $tab) {
                Tab("Latest", systemImage: "newspaper", value: AppTab.latest) { LatestView() }
                Tab("Library", systemImage: "books.vertical", value: AppTab.library) { LibraryView() }
                Tab("Account", systemImage: "person.crop.circle", value: AppTab.account) { AccountView() }
                Tab(value: AppTab.search, role: .search) { SearchView() }
            }
            .tabBarMinimizeBehavior(.onScrollDown)
        } else {
            // Cookies must be back in WebKit before anything loads from nature.com.
            ProgressView()
        }
    }
}
