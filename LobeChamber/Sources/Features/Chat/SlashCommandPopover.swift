import SwiftUI

struct SlashCommandPopover: View {
    let query: String
    let onSelect: (SlashCommand) -> Void

    @Environment(\.appTheme) private var theme

    private var filtered: [SlashCommand] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard q.hasPrefix("/") else { return [] }
        if q == "/" { return AutoToolRouter.slashCommands }
        let term = String(q.dropFirst())
        return AutoToolRouter.slashCommands.filter { cmd in
            cmd.cmd.lowercased().contains(term)
                || cmd.label.lowercased().contains(term)
                || cmd.description.lowercased().contains(term)
        }
    }

    var body: some View {
        if !filtered.isEmpty {
            VStack(spacing: 2) {
                ForEach(filtered.prefix(6)) { item in
                    Button {
                        onSelect(item)
                    } label: {
                        HStack(spacing: 10) {
                            Text(item.cmd)
                                .font(.system(size: 13.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(theme.accentPrimary)
                                .frame(minWidth: 72, alignment: .leading)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.label)
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundStyle(theme.textPrimary)
                                Text(item.description)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(theme.textMuted)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if let hint = item.toolHint {
                                Text(hint)
                                    .font(.system(size: 11))
                                    .foregroundStyle(theme.textMuted)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(theme.bgTileInset, in: Capsule())
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
            .ocSurfaceFloating(cornerRadius: 16)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
