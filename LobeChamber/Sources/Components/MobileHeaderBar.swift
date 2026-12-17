import SwiftUI

/// Consistent 56pt top bar shared across the chat screen and slide-over drawers.
struct MobileHeaderBar<Leading: View, Center: View, Trailing: View>: View {
    @Environment(\.appTheme) private var theme

    private let leading: Leading
    private let center: Center
    private let trailing: Trailing

    init(
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder center: () -> Center,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.leading = leading()
        self.center = center()
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: OCSpacing.xs) {
            leading
                .fixedSize(horizontal: true, vertical: false)

            center
                .frame(maxWidth: .infinity, alignment: .leading)

            trailing
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, OCSpacing.sm)
        .frame(height: OCMetrics.headerHeight)
        .frame(maxWidth: .infinity)
        .background(theme.bgCanvas)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(theme.divider.opacity(0.65))
                .frame(height: OCMetrics.hairline)
        }
        .contentShape(Rectangle())
    }
}
