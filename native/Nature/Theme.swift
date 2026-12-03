import SwiftUI

/// Dark-first palette with glass surfaces and slow ambient motion.
enum Theme {
    static let canvas = Color(red: 0.039, green: 0.055, blue: 0.078)          // #0A0E14
    static let accent = Color(red: 0.486, green: 0.612, blue: 1.0)            // #7C9CFF
    static let textSecondary = Color(red: 0.631, green: 0.659, blue: 0.706)   // #A1A8B4
    static let warning = Color(red: 0.980, green: 0.800, blue: 0.082)         // #FACC15
}

struct GlassCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(16)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(.white.opacity(0.12), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.25), radius: 16, y: 8)
    }
}

/// Canvas with two slowly rotating gradient blobs (one revolution per 40 s and 55 s).
/// Static when Reduce Motion is on.
struct AmbientBackground: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Theme.canvas
            TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: reduceMotion)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                ZStack {
                    blob(colors: [Theme.accent, .purple], period: 40, time: t)
                        .offset(x: -120, y: -200)
                    blob(colors: [.teal, Theme.accent], period: 55, time: t)
                        .offset(x: 140, y: 220)
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func blob(colors: [Color], period: Double, time: Double) -> some View {
        let angle = reduceMotion ? 0 : (time.truncatingRemainder(dividingBy: period) / period) * 360
        return Ellipse()
            .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: 420, height: 300)
            .blur(radius: 70)
            .opacity(0.45)
            .rotationEffect(.degrees(angle))
    }
}
