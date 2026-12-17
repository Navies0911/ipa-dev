import SwiftUI

struct BranchPagerView: View {
    let currentIndex: Int
    let totalCount: Int
    let onSelect: (Int) -> Void

    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: 2) {
            Button {
                onSelect(currentIndex - 1)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 10.5, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(currentIndex <= 0)
            .foregroundStyle(currentIndex <= 0 ? theme.textSeparator : theme.textMuted)

            Text("\(currentIndex + 1)/\(totalCount)")
                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                .foregroundStyle(theme.textMuted)
                .frame(minWidth: 26)

            Button {
                onSelect(currentIndex + 1)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10.5, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(currentIndex >= totalCount - 1)
            .foregroundStyle(currentIndex >= totalCount - 1 ? theme.textSeparator : theme.textMuted)
        }
        .padding(.horizontal, 4)
        .background(theme.bgTile, in: Capsule())
    }
}
