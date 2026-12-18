import SwiftUI
import UIKit

/// Equatable wrapper that isolates unchanged message rows from parent re-evaluations while streaming.
struct MessageTurnRow: View, Equatable {
    let appState: AppState
    let turn: NormalizedTurn
    let isHighlighted: Bool
    let isEditing: Bool
    let isChatRunning: Bool
    let codeFontSize: CGFloat
    let serverBaseURL: String
    let loadingFileIds: Set<String>
    let onRequestDelete: (NormalizedTurn) -> Void

    static func == (lhs: MessageTurnRow, rhs: MessageTurnRow) -> Bool {
        lhs.turn == rhs.turn
            && lhs.isHighlighted == rhs.isHighlighted
            && lhs.isEditing == rhs.isEditing
            && lhs.isChatRunning == rhs.isChatRunning
            && lhs.codeFontSize == rhs.codeFontSize
            && lhs.serverBaseURL == rhs.serverBaseURL
            && lhs.loadingFileIds == rhs.loadingFileIds
    }

    var body: some View {
        MessageTurnView(
            appState: appState,
            turn: turn,
            isHighlighted: isHighlighted,
            onRequestDelete: onRequestDelete
        )
    }
}

struct MessageTurnView: View {
    @Bindable var appState: AppState
    let turn: NormalizedTurn
    let isHighlighted: Bool
    var onRequestDelete: ((NormalizedTurn) -> Void)? = nil

    @Environment(\.appTheme) private var theme
    @ScaledMetric(relativeTo: .body) private var scaledBodySize: CGFloat = 16
    @State private var copiedFeedback: Bool = false
    @State private var showUsagePopover: Bool = false
    @FocusState private var isEditFocused: Bool

    private var isUser: Bool { turn.role == "user" }
    private var isEditingThis: Bool { isUser && appState.editingMessageId == turn.id }
    private var bodyFontSize: CGFloat { min(28, max(13, scaledBodySize)) }
    private var allImages: [MessageImageItem] { turn.images + turn.exportedImages }
    private var allFiles: [MessageFileItem] { turn.files + turn.exportedFiles }

    private var hasVisibleContent: Bool {
        let trimmed = turn.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if !isUser && MessageNormalizer.isLoadingPlaceholder(trimmed) {
            return false
        }
        return true
    }

    var body: some View {
        Group {
            if isUser {
                userSection
            } else {
                assistantTurn
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, isUser ? 12 : 4)
        .padding(.bottom, 4)
        .background(
            isHighlighted
                ? theme.accentSoftBg
                : Color.clear,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .animation(OCMotion.layout, value: isHighlighted)
    }

    // MARK: - User Message
    @ViewBuilder
    private var userSection: some View {
        if isEditingThis {
            inlineEditCard
        } else {
            userBubble
        }
    }

    private var inlineEditCard: some View {
        let canSave = !appState.editingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !appState.isSavingEdit
            && !appState.isCurrentChatRunning

        return VStack(alignment: .leading, spacing: 10) {
            TextField("修改你的消息…", text: $appState.editingText, axis: .vertical)
                .lineLimit(2...10)
                .font(.system(size: bodyFontSize))
                .lineSpacing(5)
                .foregroundStyle(theme.textPrimary)
                .focused($isEditFocused)
                .disabled(appState.isSavingEdit)

            if let editError = appState.editError, !editError.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.statusError)
                    Text(editError)
                        .font(.system(size: 12))
                        .foregroundStyle(theme.statusError)
                        .lineLimit(2)
                }
            }

            OCHairline()

            HStack(spacing: 8) {
                Button("取消") {
                    isEditFocused = false
                    dismissGlobalKeyboard()
                    appState.cancelEditingMessage()
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(theme.textSecondary)
                .padding(.horizontal, 10)
                .frame(minHeight: 34)
                .buttonStyle(OCTactileButtonStyle())
                .disabled(appState.isSavingEdit)

                if isEditFocused {
                    Button {
                        isEditFocused = false
                        dismissGlobalKeyboard()
                    } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(theme.textSecondary)
                            .frame(width: 32, height: 32)
                            .background(theme.bgTile, in: Circle())
                    }
                    .buttonStyle(OCTactileButtonStyle(pressedScale: 0.94))
                    .accessibilityLabel("收起键盘")
                }

                Spacer(minLength: 4)

                Button("仅保存") {
                    isEditFocused = false
                    Task { await appState.saveEditedMessage(onlySave: true) }
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(canSave ? theme.textPrimary : theme.textSeparator)
                .padding(.horizontal, 12)
                .frame(minHeight: 34)
                .background(theme.bgTileInset, in: Capsule())
                .buttonStyle(OCTactileButtonStyle())
                .disabled(!canSave)

                Button {
                    isEditFocused = false
                    Task { await appState.saveEditedMessage(onlySave: false) }
                } label: {
                    HStack(spacing: 5) {
                        if appState.isSavingEdit {
                            ProgressView()
                                .scaleEffect(0.65)
                                .tint(theme.accentPrimaryFg)
                        }
                        Text("保存并重新发送")
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(canSave ? theme.accentPrimaryFg : theme.textMuted)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 34)
                    .background(canSave ? theme.accentPrimary : theme.bgTileInset, in: Capsule())
                }
                .buttonStyle(OCTactileButtonStyle())
                .disabled(!canSave)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .ocSurfaceRaised(cornerRadius: 18, isFocused: true)
        .background(KeyboardKeepOpenRegion())
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                isEditFocused = true
            }
        }
    }

    private var userBubble: some View {
        let isLocal = turn.id.hasPrefix("local-")
        let canEdit = !isLocal && !appState.isCurrentChatRunning && !appState.isActiveTopicBoundToOfflineDevice
        let bubbleShape = UnevenRoundedRectangle(
            topLeadingRadius: 18,
            bottomLeadingRadius: 18,
            bottomTrailingRadius: 6,
            topTrailingRadius: 18,
            style: .continuous
        )

        return HStack {
            Spacer(minLength: 44)
            VStack(alignment: .trailing, spacing: 6) {
                if !allImages.isEmpty {
                    imagesStrip(images: allImages, alignTrailing: true)
                }
                if !allFiles.isEmpty {
                    filesList(files: allFiles)
                }
                if !turn.content.isEmpty {
                    Text(turn.content)
                        .font(.system(size: bodyFontSize))
                        .lineSpacing(5)
                        .foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(theme.bgUserBubble, in: bubbleShape)
                        .overlay(bubbleShape.strokeBorder(theme.borderUserBubble, lineWidth: OCMetrics.hairline))
                        .contextMenu {
                            Button {
                                copyText(turn.content)
                            } label: {
                                Label("复制", systemImage: "doc.on.doc")
                            }
                            if canEdit {
                                Button {
                                    appState.beginEditingMessage(id: turn.id, content: turn.content)
                                } label: {
                                    Label("编辑消息", systemImage: "pencil")
                                }
                            }
                            if !isLocal {
                                Divider()
                                Button(role: .destructive) {
                                    requestDelete()
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                }

                // Visible quiet action bar below every sent user message (no hidden gesture trap)
                HStack(spacing: 2) {
                    if turn.branchCount > 1 {
                        BranchPagerView(currentIndex: turn.branchIndex, totalCount: turn.branchCount) { idx in
                            Task { await appState.switchBranch(for: turn, toIndex: idx) }
                        }
                        .padding(.trailing, 4)
                    }
                    if !turn.content.isEmpty {
                        footerIconButton(copiedFeedback ? "checkmark" : "doc.on.doc", label: "复制") {
                            copyText(turn.content)
                        }
                    }
                    if canEdit {
                        footerIconButton("pencil", label: "编辑消息") {
                            appState.beginEditingMessage(id: turn.id, content: turn.content)
                        }
                    }
                    if !isLocal {
                        footerIconButton("trash", label: "删除消息") {
                            requestDelete()
                        }
                    }
                }
                .padding(.top, -2)
            }
        }
    }

    // MARK: - Assistant Message (Flat editorial flow)
    private var assistantTurn: some View {
        let fileService = appState.files
        let hasActivity = (turn.reasoning?.isEmpty == false) || !turn.tools.isEmpty

        return VStack(alignment: .leading, spacing: 10) {
            if hasActivity {
                ToolActivityView(
                    reasoning: turn.reasoning,
                    reasoningDuration: turn.reasoningDuration,
                    tools: turn.tools,
                    isStreaming: false,
                    clockTick: 0,
                    onOpenWorkspace: {
                        appState.openWorkspace()
                    }
                )
            }

            if hasVisibleContent {
                MarkdownRenderer(
                    content: turn.content,
                    isStreaming: false,
                    codeFontSize: appState.settings.codeFontScale.pointSize,
                    onExpandWidget: { kind, code, title in
                        appState.expandedWidget = ExpandedWidgetPayload(kind: kind, code: code, title: title)
                    },
                    onSendPrompt: { prompt in
                        appState.handleWidgetPrompt(prompt)
                    },
                    onPreviewImage: { url, title in
                        appState.previewImage = PreviewImagePayload(url: url, fileId: nil, title: title)
                    },
                    imageLoader: { try await fileService.downloadAuthenticatedData(urlString: $0) },
                    serverBaseURL: appState.currentServerURL
                )
                .equatable()
            }

            if !allImages.isEmpty {
                imagesStrip(images: allImages, alignTrailing: false)
            }

            if !allFiles.isEmpty {
                filesList(files: allFiles)
            }

            if !turn.citations.isEmpty {
                citationsStrip
            }

            if let errorMessage = turn.errorMessage, !errorMessage.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(theme.statusError)
                        .padding(.top, 1)
                    Text(SignInErrorFormatter.describe(message: errorMessage))
                        .font(.system(size: 13.5))
                        .foregroundStyle(theme.textPrimary)
                        .textSelection(.enabled)
                    Spacer(minLength: 4)
                    if !appState.isCurrentChatRunning {
                        Button("重试") {
                            Task { await appState.regenerateTurn(turn) }
                        }
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(theme.statusError)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(theme.bgElevated.opacity(0.85), in: Capsule())
                        .buttonStyle(OCTactileButtonStyle())
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.statusErrorBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            if hasVisibleContent || hasActivity || !allImages.isEmpty || !allFiles.isEmpty || turn.errorMessage != nil {
                assistantFooter
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func imagesStrip(images: [MessageImageItem], alignTrailing: Bool) -> some View {
        let fileService = appState.files
        if alignTrailing && images.count == 1, let single = images.first {
            imageTile(single, fileService: fileService)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(images) { image in
                        imageTile(image, fileService: fileService)
                    }
                }
            }
        }
    }

    private func imageTile(_ image: MessageImageItem, fileService: FileTransferService) -> some View {
        let candidateFileId: String? = (image.id.isEmpty || image.id == image.url || image.id.hasPrefix("http")) ? nil : image.id
        return AuthenticatedImageView(
            urlString: image.url,
            loader: { try await fileService.downloadAuthenticatedData(urlString: $0) },
            maxHeight: 240,
            fileId: candidateFileId,
            serverBaseURL: appState.currentServerURL,
            title: image.alt,
            onTapImage: { url, tappedTitle in
                appState.previewImage = PreviewImagePayload(url: url, fileId: candidateFileId, title: tappedTitle ?? image.alt)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func filesList(files: [MessageFileItem]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(files) { file in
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
                            HStack(spacing: 5) {
                                Text("\(idx + 1)")
                                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(theme.textMuted)
                                    .frame(width: 16, height: 16)
                                    .background(theme.bgTileInset, in: Circle())
                                Text(citation.title ?? url.host ?? "来源")
                                    .font(.system(size: 12))
                                    .foregroundStyle(theme.link)
                                    .lineLimit(1)
                                    .frame(maxWidth: 180, alignment: .leading)
                            }
                            .padding(.leading, 5)
                            .padding(.trailing, 9)
                            .padding(.vertical, 4)
                            .background(theme.bgTile, in: Capsule())
                        }
                    }
                }
            }
        }
    }

    private var hasUsageMetadata: Bool {
        (turn.model?.isEmpty == false) || turn.usage != nil || turn.createdAt != nil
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
                    if let cached = turn.usage?.inputCachedTokens, cached > 0,
                       let input = turn.usage?.totalInputTokens, input > 0 {
                        let pct = min(100, Int((Double(cached) / Double(input) * 100).rounded()))
                        Text("·")
                            .foregroundStyle(theme.textSeparator)
                        Text("⚡\(pct)%")
                            .monospacedDigit()
                            .foregroundStyle(theme.statusCompleted)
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
            .disabled(!hasUsageMetadata)
            .popover(isPresented: $showUsagePopover) {
                usageDetailPopover
            }

            if turn.branchCount > 1 {
                BranchPagerView(currentIndex: turn.branchIndex, totalCount: turn.branchCount) { idx in
                    Task { await appState.switchBranch(for: turn, toIndex: idx) }
                }
            }

            Spacer(minLength: 4)

            HStack(spacing: 2) {
                if hasVisibleContent {
                    footerIconButton(copiedFeedback ? "checkmark" : "doc.on.doc", label: "复制") {
                        copyText(turn.content)
                    }
                }
                if !appState.isCurrentChatRunning {
                    footerIconButton("arrow.clockwise", label: "重新生成") {
                        Task { await appState.regenerateTurn(turn) }
                    }
                }
                Menu {
                    if hasVisibleContent {
                        ShareLink(item: turn.content) {
                            Label("分享内容", systemImage: "square.and.arrow.up")
                        }
                        Divider()
                    }
                    Button(role: .destructive) {
                        requestDelete()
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
            if let cached = turn.usage?.inputCachedTokens, cached > 0 {
                let rate = (turn.usage?.totalInputTokens ?? 0) > 0
                    ? String(format: " (%.0f%%)", min(100, Double(cached) / Double(turn.usage!.totalInputTokens!) * 100))
                    : ""
                Text("缓存命中：\(Formatters.compactTokens(cached))\(rate)")
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(theme.statusCompleted)
            }
            if let writeCache = turn.usage?.inputWriteCacheTokens, writeCache > 0 {
                Text("缓存写入：\(Formatters.compactTokens(writeCache))").font(.system(size: 12).monospacedDigit())
            }
            if let output = turn.usage?.totalOutputTokens {
                Text("输出：\(Formatters.compactTokens(output))").font(.system(size: 12).monospacedDigit())
            }
            if let reasoningTok = turn.usage?.outputReasoningTokens, reasoningTok > 0 {
                Text("思考 token：\(Formatters.compactTokens(reasoningTok))").font(.system(size: 12).monospacedDigit())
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
                .font(.system(size: 12.5))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(copiedFeedback && icon == "checkmark" ? theme.statusCompleted : theme.textMuted)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func requestDelete() {
        if let onRequestDelete {
            onRequestDelete(turn)
        } else {
            Task { await appState.deleteTurn(turn) }
        }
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

    private func shortModelName(_ raw: String) -> String {
        raw.split(separator: "/").last.map(String.init) ?? raw
    }
}
