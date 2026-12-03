import SwiftUI

struct ContentView: View {
    @StateObject private var browser = BrowserModel()

    var body: some View {
        Group {
            if browser.destination == nil {
                LauncherView { browser.open($0) }
            } else {
                BrowserScreen(model: browser)
            }
        }
        .background(Theme.canvas.ignoresSafeArea())
        .animation(.easeOut(duration: 0.22), value: browser.destination)
    }
}
