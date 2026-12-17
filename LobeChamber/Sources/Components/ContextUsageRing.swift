import SwiftUI

/// Minimal circular context-window meter: muted at rest, amber >= 75%, red >= 90%.
struct ContextUsageRing: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let progress: Double
    var size: CGFloat = 18

    init(progress: Double, size: CGFloat = 18) {
        self.progress = progress
        self.size = size
    }

    private var clamped: Double {
        if progress.isNaN || progress.isInfinite { return 0 }
        return min(max(progress, 0), 1)
    }

    private var activeColor: Color {
        if clamped >= 0.90 { return theme.statusError }
        if clamped >= 0.75 { return theme.statusAttention }
        return theme.textMuted
    }

    var body: some View {
        let lineWidth = max(1.8, size * 0.13)
        ZStack {
            Circle()
                .stroke(theme.divider, lineWidth: lineWidth)

            Circle()
                .trim(from: 0, to: clamped)
                .stroke(
                    activeColor,
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(OCMotion.layout(reduceMotion: reduceMotion), value: clamped)
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Context usage")
        .accessibilityValue("\(Int((clamped * 100).rounded())) percent")
    }
}
