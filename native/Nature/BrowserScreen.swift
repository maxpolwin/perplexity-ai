import SwiftUI

struct BrowserScreen: View {
    @ObservedObject var model: BrowserModel

    var body: some View {
        VStack(spacing: 0) {
            ProgressView(value: model.progress)
                .tint(Theme.accent)
                .opacity(model.isLoading ? 1 : 0)
                .frame(height: 2)
                .accessibilityHidden(true)

            ZStack(alignment: .top) {
                WebView(webView: model.webView)
                if let message = model.lastError {
                    errorBanner(message)
                }
            }

            controlBar
        }
        .background(Theme.canvas)
        .sheet(isPresented: $model.isSignInPresented) {
            SignInView(model: model)
        }
    }

    private var controlBar: some View {
        HStack {
            barButton("Back", systemImage: "chevron.backward", enabled: model.canGoBack, shortcut: "[") {
                model.goBack()
            }
            barButton("Forward", systemImage: "chevron.forward", enabled: model.canGoForward, shortcut: "]") {
                model.goForward()
            }
            if model.isLoading {
                barButton("Stop", systemImage: "xmark", enabled: true, shortcut: ".") {
                    model.stopLoading()
                }
            } else {
                barButton("Reload", systemImage: "arrow.clockwise", enabled: true, shortcut: "r") {
                    model.reload()
                }
            }
            barButton("Home", systemImage: "house", enabled: true, shortcut: "h", modifiers: [.command, .shift]) {
                model.goHome()
            }
            barButton("Switch site", systemImage: "square.grid.2x2", enabled: true, shortcut: "l") {
                model.showLauncher()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial)
    }

    private func barButton(
        _ title: String,
        systemImage: String,
        enabled: Bool,
        shortcut: KeyEquivalent,
        modifiers: EventModifiers = .command,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .labelStyle(.iconOnly)
                .font(.title3)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? Theme.accent : Theme.textSecondary.opacity(0.5))
        .disabled(!enabled)
        .keyboardShortcut(shortcut, modifiers: modifiers)
        .help(title)
        .accessibilityLabel(title)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.warning)
                .accessibilityHidden(true)
            Text(message)
                .font(.footnote)
            Spacer()
            Button("Dismiss", systemImage: "xmark") { model.dismissError() }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .frame(minWidth: 44, minHeight: 44)
        }
        .padding(.horizontal, 14)
        .background(.regularMaterial)
        .padding(8)
    }
}
