import SwiftUI

/// Compact recessed segmented capsule pill that hugs its content and never shifts label widths.
struct SegmentedPill<Option: Hashable & Identifiable>: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var pillNamespace

    let options: [Option]
    @Binding var selection: Option
    var horizontalPadding: CGFloat = OCSpacing.md
    var font: Font = OCTypography.uiCaption
    var fullWidth: Bool = false
    let label: (Option) -> String

    init(
        options: [Option],
        selection: Binding<Option>,
        horizontalPadding: CGFloat = OCSpacing.md,
        font: Font = OCTypography.uiCaption,
        fullWidth: Bool = false,
        label: @escaping (Option) -> String
    ) {
        self.options = options
        self._selection = selection
        self.horizontalPadding = horizontalPadding
        self.font = font
        self.fullWidth = fullWidth
        self.label = label
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                segmentButton(for: option)
            }
        }
        .padding(3)
        .background(theme.bgTileInset, in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(theme.divider, lineWidth: OCMetrics.hairline)
        }
        .frame(maxWidth: fullWidth ? .infinity : nil)
        .fixedSize(horizontal: !fullWidth, vertical: false)
    }

    private func segmentButton(for option: Option) -> some View {
        let isSelected = (option == selection)
        return Button {
            guard option != selection else { return }
            OCHaptics.selection()
            withAnimation(OCMotion.layout(reduceMotion: reduceMotion)) {
                selection = option
            }
        } label: {
            Text(label(option))
                .font(font)
                .foregroundStyle(isSelected ? theme.textPrimary : theme.textMuted)
                .lineLimit(1)
                .padding(.horizontal, horizontalPadding)
                .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: 30)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(theme.bgElevated)
                            .overlay {
                                Capsule()
                                    .strokeBorder(
                                        theme.isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.08),
                                        lineWidth: OCMetrics.hairline
                                    )
                            }
                            .shadow(
                                color: Color.black.opacity(theme.isDark ? 0.34 : 0.06),
                                radius: 2,
                                x: 0,
                                y: 1
                            )
                            .matchedGeometryEffect(id: "oc-segmented-active", in: pillNamespace)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}
