import SwiftUI

/// Consistent 56pt top bar shared across the chat screen and slide-over drawers.
struct MobileHeaderBar<Leading: View, Center: View, Trailing: View>: View {
    @Environment(\.appTheme) private var theme

    private let backgroundColor: Color?
    private let centerAlignment: Alignment
    private let showDivider: Bool
    private let leading: Leading
    private let center: Center
    private let trailing: Trailing

    init(
        backgroundColor: Color? = nil,
        centerAlignment: Alignment = .leading,
        showDivider: Bool = true,
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder center: () -> Center,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.backgroundColor = backgroundColor
        self.centerAlignment = centerAlignment
        self.showDivider = showDivider
        self.leading = leading()
        self.center = center()
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: OCSpacing.xs) {
            leading
                .fixedSize(horizontal: true, vertical: false)

            center
                .frame(maxWidth: .infinity, alignment: centerAlignment)

            trailing
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, OCSpacing.sm)
        .frame(height: OCMetrics.headerHeight)
        .frame(maxWidth: .infinity)
        .background(backgroundColor ?? theme.bgCanvas)
        .overlay(alignment: .bottom) {
            if showDivider {
                OCHairline(opacity: 0.65)
            }
        }
        .contentShape(Rectangle())
    }
}
