import SwiftUI

struct LauncherView: View {
    let onSelect: (Destination) -> Void

    var body: some View {
        ZStack {
            AmbientBackground()
            VStack(spacing: 20) {
                Spacer()
                Image(systemName: "sparkle.magnifyingglass")
                    .font(.system(size: 44, weight: .regular))
                    .foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
                Text("Nature")
                    .font(.largeTitle.weight(.semibold))
                Text("Choose where to go")
                    .foregroundStyle(Theme.textSecondary)

                VStack(spacing: 12) {
                    ForEach(Destination.allCases) { destination in
                        Button {
                            onSelect(destination)
                        } label: {
                            GlassCard {
                                HStack(spacing: 14) {
                                    Image(systemName: destination.symbol)
                                        .font(.title3)
                                        .frame(width: 28)
                                        .foregroundStyle(Theme.accent)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(destination.title).font(.headline)
                                        Text(destination.host)
                                            .font(.caption)
                                            .foregroundStyle(Theme.textSecondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .foregroundStyle(Theme.textSecondary)
                                        .accessibilityHidden(true)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(destination.title)
                    }
                }
                .frame(maxWidth: 420)
                Spacer()
            }
            .padding(.horizontal, 16)
        }
    }
}
