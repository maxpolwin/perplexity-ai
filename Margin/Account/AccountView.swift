import SwiftUI

/// Session status and controls, reader defaults, privacy notes.
struct AccountView: View {
    @Environment(SessionKeeper.self) private var session
    @State private var showSignIn = false
    @State private var confirmSignOut = false
    @AppStorage("app.appearance") private var appearance: AppAppearance = .dark

    var body: some View {
        NavigationStack {
            List {
                Section {
                    statusRow
                    if session.cookieCount > 0 {
                        LabeledContent("Saved session", value: "\(session.cookieCount) cookies")
                    }
                    if let last = session.lastRefresh {
                        LabeledContent("Last renewed") { Text("\(last, style: .relative) ago") }
                    }
                    if let full = session.lastFullText {
                        LabeledContent("Full text confirmed") { Text("\(full, style: .relative) ago") }
                    }
                } header: {
                    Text("nature.com")
                } footer: {
                    Text("Your session is restored at launch and renewed in the background, so you stay signed in. Institutional (IP or campus) access works without signing in.")
                }

                Section {
                    Button(session.cookieCount > 0 ? "Sign in again" : "Sign in to nature.com", systemImage: "person.badge.key") {
                        showSignIn = true
                    }
                    .accessibilityIdentifier("account.signIn")
                    Button("Renew session now", systemImage: "arrow.triangle.2.circlepath") {
                        Task { await session.refreshNow() }
                    }
                    .disabled(session.cookieCount == 0 || session.isRefreshing)
                    Button("Sign out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                        confirmSignOut = true
                    }
                    .disabled(session.cookieCount == 0)
                }

                Section {
                    NavigationLink {
                        ListenSettingsView()
                    } label: {
                        Label("Listening", systemImage: "headphones")
                    }
                } footer: {
                    Text("Read articles aloud with a natural on-device voice, or an optional ElevenLabs cloud voice. English only.")
                }

                Section("Reader") {
                    AppearancePanel()
                        .padding(.vertical, 6)
                }

                Section("App") {
                    Picker("Appearance", selection: $appearance) {
                        ForEach(AppAppearance.allCases) { Text($0.label).tag($0) }
                    }
                }

                Section {
                    Label("Highlights, notes and saved articles stay on this device.", systemImage: "iphone")
                    Label("Session cookies are kept in the iOS Keychain, this device only.", systemImage: "key")
                    Label("Ad and tracking requests on nature.com are blocked.", systemImage: "hand.raised")
                } header: {
                    Text("Privacy")
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            .scrollContentBackground(.hidden)
            .background { AmbientBackdrop() }
            .navigationTitle("Account")
            .sheet(isPresented: $showSignIn) { SignInSheet() }
            .confirmationDialog("Sign out of nature.com on this device?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                Button("Sign out", role: .destructive) { Task { await session.signOut() } }
            } message: {
                Text("Highlights and saved articles are kept.")
            }
        }
    }

    private var status: (label: String, symbol: String, tint: Color) {
        switch session.accountState {
        case .signedIn:
            return ("Signed in", "checkmark.seal.fill", Color(red: 0.29, green: 0.87, blue: 0.5))
        case .signedOut:
            return ("Signed out", "xmark.octagon.fill", Color(red: 0.97, green: 0.44, blue: 0.44))
        case .unknown:
            return session.cookieCount > 0
                ? ("Session saved", "clock.badge.checkmark", Color(red: 0.98, green: 0.8, blue: 0.08))
                : ("Not signed in", "person.crop.circle.badge.questionmark", Color(red: 0.98, green: 0.8, blue: 0.08))
        }
    }

    private var statusRow: some View {
        let status = self.status
        return HStack(spacing: 12) {
            Image(systemName: status.symbol)
                .font(.title2)
                .foregroundStyle(status.tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(status.label).font(.headline)
                if session.isRefreshing {
                    Text("Renewing…").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

enum AppAppearance: String, CaseIterable, Identifiable {
    case dark, light, system
    var id: String { rawValue }
    var label: String {
        switch self {
        case .dark: "Dark"
        case .light: "Light"
        case .system: "System"
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .dark: .dark
        case .light: .light
        case .system: nil
        }
    }
}
