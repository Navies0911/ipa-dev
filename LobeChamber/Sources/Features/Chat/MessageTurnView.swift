import SwiftUI
import UIKit

struct MessageTurnView: View {
    @Bindable var appState: AppState
    let turn: NormalizedTurn
    let isHighlighted: Bool

    @Environment(\.appTheme) private var theme
    @State private var copiedFeedback: Bool = false
    @State private var showUsagePopover: Bool = false
    @State private var isTransforming: Bool = false

    private var isUser: Bool { turn.role == "user" }

    var body: some View {
        Group {
            if isUser {
                userBubble
            } else {
                assistantTurn
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(
            isHighlighted
                ? theme.accentPrimary.opacity(0.10)
                : Color.clear,
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .animation(OCMotion.layout, value: isHighlighted)
    }

    // MARK: - User Message
    private var userBubble: some View {
        HStack {
            Spacer(minLength: 44)
            VStack(alignment: .trailing, spacing: 8) {
                if !turn.images.isEmpty {
                    imagesStrip
                }
                if !turn.files.isEmpty {
                    filesList
                }
                if !turn.content.isEmpty {
                    Text(turn.content)
                        .font(.system(size: 16))
                        .lineSpacing(5)
                        .foregroundStyle(theme.textPrimary)
                        .textSelection(.enabled)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(
                            theme.bgUserBubble,
                            in: UnevenRoundedRectangle(
                                topLeadingRadius: 18,
                                bottomLeadingRadius: 18,
                                bottomTrailingRadius: 6,
                                topTrailingRadius: 18,
                                style: .continuous
                            )
                        )
                        .overlay(
                            UnevenRoundedRectangle(
                                topLeadingRadius: 18,
                                bottomLeadingRadius: 18,
                                bottomTrailingRadius: 6,
                                topTrailingRadius: 18,
                                style: .continuous
                            )
                            .stroke(theme.borderUserBubble, lineWidth: 0.5)
                        )
                        .contextMenu {
                            Button {
                                copyText(turn.content)
                            } label: {
                                Label("复制", systemImage: "doc.on.doc")
                            }
                            if !turn.id.hasPrefix("local-") {
                                Button {
                                    appState.startEditingTurn(turn)
                                } label: {
                                    Label("编辑并重发", systemImage: "pencil")
                                }
                                Divider()
                                Button(role: .destructive) {
                                    Task { await appState.deleteTurn(turn) }
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                }
                if turn.branchCount > 1 {
                    BranchPagerView(currentIndex: turn.branchIndex, totalCount: turn.branchCount) { idx in
                        Task { await appState.switchBranch(for: turn, toIndex: idx) }
                    }
                }
            }
        }
    }

    // MARK: - Assistant Message (Flat editorial flow)
    private var assistantTurn: some View {
        VStack(alignment: .leading, spacing: 10) {
            if (turn.reasoning?.isEmpty == false) || !turn.tools.isEmpty {
                ToolActivityView(
                    reasoning: turn.reasoning,
                    reasoningDuration: turn.reasoningDuration,
                    tools: turn.tools,
                    isStreaming: false,
                    clockTick: appState.clock.fastTick,
                    onOpenWorkspace: {
                        appState.openWorkspace()
                    }
                )
            }

            if !turn.content.isEmpty {
                MarkdownRenderer(
                    content: turn.content,
                    isStreaming: false,
                    codeFontSize: appState.settings.codeFontScale.pointSize,
                    onExpandWidget: { kind, code, title in
                        appState.expandedWidget = ExpandedWidgetPayload(kind: kind, code: code, title: title)
                    }
                )
            }

            if !turn.images.isEmpty {
                imagesStrip
            }

            if !turn.files.isEmpty {
                filesList
            }

            if !turn.citations.isEmpty {
                citationsStrip
            }

            if let errorMessage = turn.errorMessage, !errorMessage.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(theme.statusError)
                    Text(errorMessage)
                        .font(.system(size: 13.5))
                        .foregroundStyle(theme.textPrimary)
                        .textSelection(.enabled)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.statusErrorBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            assistantFooter
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var imagesStrip: some View {
        let fileService = appState.files
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(turn.images) { image in
                    AuthenticatedImageView(
                        urlString: image.url,
                        loader: { try await fileService.downloadAuthenticatedData(urlString: $0) },
                        maxHeight: 240
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        }
    }

    private var filesList: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(turn.files) { file in
                FileAttachmentCard(
                    file: file,
                    isLoading: appState.loadingPreviewFileIds.contains(file.id)
                ) {
                    Task { await appState.previewAttachment(file) }
                }
            }
        }
    }

    private var citationsStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(turn.citations.enumerated()), id: \.offset) { idx, citation in
                    if let urlString = citation.url, let url = URL(string: urlString) {
                        Link(destination: url) {
                            HStack(spacing: 4) {
                                Text("\(idx + 1)")
                                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(theme.textMuted)
                                Text(citation.title ?? url.host ?? "来源")
                                    .font(.system(size: 12))
                                    .foregroundStyle(theme.link)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(theme.bgTile, in: Capsule())
                        }
                    }
                }
            }
        }
    }

    private var assistantFooter: some View {
        HStack(spacing: 8) {
            Button {
                showUsagePopover.toggle()
            } label: {
                HStack(spacing: 4) {
                    if let model = turn.model, !model.isEmpty {
                        Text(shortModelName(model))
                            .lineLimit(1)
                    }
                    if let tokens = turn.usage?.totalTokens, tokens > 0 {
                        Text("·")
                            .foregroundStyle(theme.textSeparator)
                        Text("\(Formatters.compactTokens(tokens)) tok")
                            .monospacedDigit()
                    }
                    if let ttft = turn.usage?.ttft, ttft > 0 {
                        Text("·")
                            .foregroundStyle(theme.textSeparator)
                        Text(Formatters.duration(ms: ttft))
                            .monospacedDigit()
                    }
                }
                .font(.system(size: 12))
                .foregroundStyle(theme.textMuted)
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showUsagePopover) {
                usageDetailPopover
            }

            if turn.branchCount > 1 {
                BranchPagerView(currentIndex: turn.branchIndex, totalCount: turn.branchCount) { idx in
                    Task { await appState.switchBranch(for: turn, toIndex: idx) }
                }
            }

            Spacer(minLength: 4)

            if isTransforming {
                ProgressView().scaleEffect(0.65)
            }

            HStack(spacing: 2) {
                footerIconButton(copiedFeedback ? "checkmark" : "doc.on.doc", label: "复制") {
                    copyText(turn.content)
                }
                footerIconButton("arrow.clockwise", label: "重新生成") {
                    Task { await appState.regenerateTurn(turn) }
                }
                Menu {
                    Menu {
                        ForEach(QuickTransformMode.allCases, id: \.self) { mode in
                            Button(mode.label) {
                                runTransform(mode)
                            }
                        }
                    } label: {
                        Label("快速转换", systemImage: "sparkles")
                    }
                    ShareLink(item: turn.content) {
                        Label("分享内容", systemImage: "square.and.arrow.up")
                    }
                    Divider()
                    Button(role: .destructive) {
                        Task { await appState.deleteTurn(turn) }
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13))
                        .foregroundStyle(theme.textMuted)
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
            }
        }
        .padding(.top, 2)
    }

    private var usageDetailPopover: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("响应详情")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(theme.textPrimary)
            if let model = turn.model {
                Text("模型：\(model)").font(.system(size: 12))
            }
            if let input = turn.usage?.totalInputTokens {
                Text("输入：\(Formatters.compactTokens(input))").font(.system(size: 12).monospacedDigit())
            }
            if let output = turn.usage?.totalOutputTokens {
                Text("输出：\(Formatters.compactTokens(output))").font(.system(size: 12).monospacedDigit())
            }
            if let tps = turn.usage?.tps, tps > 0 {
                Text(String(format: "速度：%.1f tok/s", tps)).font(.system(size: 12).monospacedDigit())
            }
            if let date = turn.createdAt {
                Text("时间：\(date.formatted(date: .abbreviated, time: .shortened))").font(.system(size: 12))
            }
        }
        .foregroundStyle(theme.textSecondary)
        .padding(14)
        .presentationCompactAdaptation(.popover)
    }

    private func footerIconButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(copiedFeedback && icon == "checkmark" ? theme.statusCompleted : theme.textMuted)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func copyText(_ text: String) {
        UIPasteboard.general.string = text
        appState.hapticSuccessNonce &+= 1
        copiedFeedback = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            copiedFeedback = false
        }
    }

    private func runTransform(_ mode: QuickTransformMode) {
        guard !isTransforming else { return }
        isTransforming = true
        Task {
            await appState.runQuickTransform(mode: mode, content: turn.content)
            isTransforming = false
        }
    }

    private func shortModelName(_ raw: String) -> String {
        raw.split(separator: "/").last.map(String.init) ?? raw
    }
}
