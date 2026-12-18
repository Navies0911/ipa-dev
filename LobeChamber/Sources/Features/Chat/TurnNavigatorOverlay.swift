import SwiftUI

/// Floating quick-jump navigator for long conversations, letting the user jump directly
/// to any user input turn, top, or bottom, with optional keyword filtering.
struct TurnNavigatorOverlay: View {
    let userTurns: [NormalizedTurn]
    let highlightedTurnId: String?
    let onJumpToTurn: (String) -> Void
    let onJumpTop: () -> Void
    let onJumpBottom: () -> Void
    let onDismiss: () -> Void

    @Environment(\.appTheme) private var theme
    @State private var filterText: String = ""

    private var indexedTurns: [(index: Int, navRowId: String, turn: NormalizedTurn)] {
        let enumerated = userTurns.enumerated().map {
            (index: $0.offset + 1, navRowId: "nav-\($0.element.id)", turn: $0.element)
        }
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return enumerated }
        return enumerated.filter { item in
            let text = item.turn.content.lowercased()
            return text.contains(q) || "#\(item.index)".contains(q)
        }
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.black.opacity(theme.isDark ? 0.36 : 0.18)
                .ignoresSafeArea()
                .onTapGesture { onDismiss() }

            VStack(spacing: 0) {
                header
                if userTurns.count > 5 {
                    searchBar
                }
                OCHairline()
                turnsList
            }
            .frame(maxWidth: 340)
            .frame(maxHeight: 420)
            .ocSurfaceFloating(cornerRadius: 20)
            .padding(.trailing, 14)
            .padding(.leading, 14)
            .padding(.bottom, 12)
            .transition(.scale(scale: 0.94, anchor: .bottomTrailing).combined(with: .opacity))
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "list.number")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(theme.accentPrimary)
            Text("提问导航")
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(theme.textPrimary)
            Text("\(userTurns.count)")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(theme.textMuted)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(theme.bgTileInset, in: Capsule())

            Spacer(minLength: 4)

            Button {
                onJumpTop()
            } label: {
                Text("顶部")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(theme.textSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(theme.bgTile, in: Capsule())
            }
            .buttonStyle(.plain)

            Button {
                onJumpBottom()
            } label: {
                Text("底部")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(theme.textSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(theme.bgTile, in: Capsule())
            }
            .buttonStyle(.plain)

            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(theme.textMuted)
                    .frame(width: 26, height: 26)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭提问导航")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(theme.textMuted)
            TextField("筛选历史提问…", text: $filterText)
                .font(.system(size: 13))
                .foregroundStyle(theme.textPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !filterText.isEmpty {
                Button {
                    filterText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12.5))
                        .foregroundStyle(theme.textMuted)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(theme.bgTile, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.bottom, 9)
    }

    private var turnsList: some View {
        let items = indexedTurns
        return Group {
            if items.isEmpty {
                Text("未找到匹配的提问")
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textMuted)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(items, id: \.navRowId) { item in
                            let isActive = highlightedTurnId == item.turn.id
                            Button {
                                onJumpToTurn(item.turn.id)
                            } label: {
                                HStack(alignment: .top, spacing: 8) {
                                    Text("#\(item.index)")
                                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(isActive ? theme.accentPrimary : theme.textMuted)
                                        .frame(minWidth: 26, alignment: .trailing)
                                        .padding(.top, 2)
                                    Text(previewText(for: item.turn))
                                        .font(.system(size: 13))
                                        .lineSpacing(2)
                                        .foregroundStyle(isActive ? theme.accentPrimary : theme.textPrimary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    isActive ? theme.accentSoftBg : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(6)
                }
            }
        }
    }

    private func previewText(for turn: NormalizedTurn) -> String {
        let collapsed = turn.content
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return collapsed.isEmpty ? "（附件消息）" : collapsed
    }
}
