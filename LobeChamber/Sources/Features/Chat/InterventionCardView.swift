import SwiftUI

struct InterventionCardView: View {
    let intervention: PendingIntervention
    let onResolve: (Bool, String?) async -> Void

    @Environment(\.appTheme) private var theme
    @State private var replyText: String = ""
    @State private var isSubmitting: Bool = false

    private var hasTextPrompt: Bool {
        let kind = intervention.kind?.lowercased() ?? ""
        return kind.contains("prompt") || kind.contains("input") || intervention.prompt != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(theme.statusAttention)
                Text(intervention.title ?? "需要你的确认")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                Spacer()
                if let apiName = intervention.apiName, !apiName.isEmpty {
                    Text(apiName)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(theme.textMuted)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(theme.bgTileInset, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
            }

            if let message = intervention.message ?? intervention.prompt, !message.isEmpty {
                Text(message)
                    .font(.system(size: 14))
                    .foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let command = intervention.command ?? intervention.arguments, !command.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(command)
                        .font(.system(size: 12.5, design: .monospaced))
                        .foregroundStyle(theme.textPrimary)
                        .textSelection(.enabled)
                        .padding(10)
                }
                .background(theme.codeBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(theme.divider, lineWidth: 0.5)
                )
            }

            if !intervention.options.isEmpty {
                FlowLayout(spacing: 8) {
                    ForEach(intervention.options, id: \.self) { option in
                        Button {
                            submit(approved: true, text: option)
                        } label: {
                            Text(option)
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(theme.textPrimary)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 36)
                                .ocSurfaceButton(cornerRadius: 18)
                        }
                        .buttonStyle(.plain)
                        .disabled(isSubmitting)
                    }
                }
            } else {
                if hasTextPrompt {
                    TextField("输入回复内容（可选）", text: $replyText, axis: .vertical)
                        .lineLimit(1...4)
                        .font(.system(size: 14))
                        .padding(10)
                        .background(theme.bgElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(theme.divider, lineWidth: OCMetrics.hairline)
                        )
                }
                HStack(spacing: 10) {
                    Button {
                        submit(approved: false, text: nil)
                    } label: {
                        Text("拒绝")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(theme.textPrimary)
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .background(theme.bgElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(isSubmitting)

                    Button {
                        let trimmed = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
                        submit(approved: true, text: trimmed.isEmpty ? nil : trimmed)
                    } label: {
                        HStack(spacing: 6) {
                            if isSubmitting {
                                ProgressView().scaleEffect(0.75).tint(theme.accentPrimaryFg)
                            }
                            Text(hasTextPrompt ? "提交" : "允许一次")
                                .font(.system(size: 14, weight: .semibold))
                        }
                        .foregroundStyle(theme.accentPrimaryFg)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(theme.accentPrimary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(isSubmitting)
                }
            }
        }
        .padding(14)
        .background(theme.statusAttentionBg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func submit(approved: Bool, text: String?) {
        guard !isSubmitting else { return }
        isSubmitting = true
        Task {
            await onResolve(approved, text)
            isSubmitting = false
        }
    }
}
