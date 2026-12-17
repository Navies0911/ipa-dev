import SwiftUI
import UIKit

struct ChatScreenView: View {
    @Bindable var appState: AppState
    let isRegularLayout: Bool

    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isPinnedToBottom: Bool = true
    @State private var isRenameAlertPresented: Bool = false
    @State private var renameDraft: String = ""
    @State private var isDeleteConfirmPresented: Bool = false
    @State private var titlePulse: Bool = false

    private let bottomSentinelID = "chat-bottom-sentinel"

    private var currentTitle: String {
        if let topic = appState.activeTopic {
            return topic.displayTitle
        }
        if let draft = appState.activeLiveRun, let placeholder = draft.placeholderTitle, !placeholder.isEmpty {
            return placeholder
        }
        return "新对话"
    }

    private var isNamingActiveTopic: Bool {
        guard let tid = appState.activeTopicId else { return false }
        return appState.namingTopicIds.contains(tid)
    }

    private var turns: [NormalizedTurn] {
        appState.activeNormalizedTurns
    }

    private var isEmpty: Bool {
        turns.isEmpty && appState.activeLiveRun == nil
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            transcriptArea
            ComposerView(appState: appState)
        }
        .background(theme.bgCanvas.ignoresSafeArea())
        .alert("重命名对话", isPresented: $isRenameAlertPresented) {
            TextField("输入新标题", text: $renameDraft)
            Button("取消", role: .cancel) {}
            Button("保存") {
                if let tid = appState.activeTopicId {
                    Task { await appState.renameTopic(topicId: tid, newTitle: renameDraft, isManual: true) }
                }
            }
        }
        .confirmationDialog("确定删除当前对话？", isPresented: $isDeleteConfirmPresented, titleVisibility: .visible) {
            Button("删除对话", role: .destructive) {
                if let tid = appState.activeTopicId {
                    Task { await appState.deleteTopic(topicId: tid) }
                }
            }
            Button("取消", role: .cancel) {}
        }
        .sheet(item: $appState.pendingTransformResult) { result in
            NavigationStack {
                ScrollView {
                    MarkdownRenderer(
                        content: result.content,
                        isStreaming: false,
                        codeFontSize: appState.settings.codeFontScale.pointSize
                    )
                    .padding(16)
                }
                .background(theme.bgCanvas.ignoresSafeArea())
                .navigationTitle(result.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("关闭") { appState.pendingTransformResult = nil }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        HStack(spacing: 12) {
                            Button {
                                UIPasteboard.general.string = result.content
                                appState.hapticSuccessNonce &+= 1
                                appState.showToast("已复制到剪贴板")
                            } label: {
                                Image(systemName: "doc.on.doc")
                            }
                            ShareLink(item: result.content) {
                                Image(systemName: "square.and.arrow.up")
                            }
                        }
                    }
                }
            }
            .presentationDetents([.medium, .large])
            .presentationCornerRadius(24)
        }
    }

    // MARK: - 56pt Header
    private var headerBar: some View {
        MobileHeaderBar {
            if !isRegularLayout {
                drawerMenuButton
            } else {
                EmptyView()
            }
        } center: {
            headerTitleBlock
        } trailing: {
            HStack(spacing: 2) {
                Button {
                    appState.isContextUsagePresented = true
                } label: {
                    ContextUsageRing(progress: appState.activeContextUsageProgress, size: 18)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("上下文用量")

                Button {
                    appState.openWorkspace()
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "sidebar.right")
                            .font(.system(size: 18))
                            .foregroundStyle(appState.isRightDrawerOpen ? theme.accentPrimary : theme.textSecondary)
                        if appState.workspaceTargetDevice?.online == true {
                            Circle()
                                .fill(theme.statusCompleted)
                                .frame(width: 6, height: 6)
                                .offset(x: 2, y: -1)
                        }
                    }
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("工作区")

                overflowMenu
            }
        }
    }

    private var drawerMenuButton: some View {
        Button {
            withAnimation(OCMotion.layout) {
                appState.isRightDrawerOpen = false
                appState.isLeftDrawerOpen.toggle()
            }
            appState.hapticSelectionNonce &+= 1
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 19, weight: .regular))
                    .foregroundStyle(theme.textPrimary)
                if let badge = appState.highestBackgroundBadgeBucket {
                    Circle()
                        .fill(badgeColor(for: badge))
                        .frame(width: 6.5, height: 6.5)
                        .offset(x: 3, y: -2)
                }
            }
            .frame(width: 40, height: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("打开会话列表")
    }

    private var headerTitleBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(currentTitle)
                    .font(.system(size: 15.5, weight: .medium))
                    .tracking(-0.1)
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
                    .opacity(isNamingActiveTopic && !reduceMotion ? (titlePulse ? 0.45 : 0.95) : 1.0)
                    .onAppear {
                        if isNamingActiveTopic && !reduceMotion {
                            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                                titlePulse = true
                            }
                        }
                    }
                    .onChange(of: isNamingActiveTopic) { _, naming in
                        if naming && !reduceMotion {
                            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                                titlePulse = true
                            }
                        } else {
                            titlePulse = false
                        }
                    }
            }
            capabilityPill
        }
    }

    private var capabilityPill: some View {
        let device = appState.activeTopicDevice
        return Button {
            if let device {
                appState.openWorkspace(for: device.deviceId)
            } else {
                appState.isCapabilitySheetPresented = true
            }
        } label: {
            HStack(spacing: 4) {
                if let device {
                    Circle()
                        .fill(device.online ? theme.statusCompleted : theme.textSeparator)
                        .frame(width: 5.5, height: 5.5)
                    Text(device.online ? device.displayName : "\(device.displayName) · 离线")
                        .lineLimit(1)
                } else {
                    Image(systemName: "cloud")
                        .font(.system(size: 9.5))
                    Text("云端")
                }
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(theme.textMuted)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(theme.bgTile, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var overflowMenu: some View {
        Menu {
            Button {
                appState.startNewChat()
            } label: {
                Label("新建对话", systemImage: "square.and.pencil")
            }
            if let topic = appState.activeTopic {
                Button {
                    Task { await appState.aiRenameTopic(topicId: topic.id) }
                } label: {
                    Label("AI 智能命名", systemImage: "sparkles")
                }
                Button {
                    renameDraft = topic.title ?? ""
                    isRenameAlertPresented = true
                } label: {
                    Label("重命名", systemImage: "pencil")
                }
                if !appState.projects.isEmpty {
                    Menu {
                        ForEach(appState.projects) { project in
                            Button(project.name) {
                                Task { await appState.assignTopic(topic.id, toProject: project.id) }
                            }
                        }
                    } label: {
                        Label("关联到项目", systemImage: "folder")
                    }
                }
                if topic.status == .unread || topic.status == .completed {
                    Button {
                        Task { await appState.markTopicRead(topicId: topic.id) }
                    } label: {
                        Label("标记已读", systemImage: "checkmark.circle")
                    }
                }
                ShareLink(item: appState.exportActiveTopicMarkdown()) {
                    Label("导出 Markdown", systemImage: "square.and.arrow.up")
                }
                Divider()
                Button(role: .destructive) {
                    isDeleteConfirmPresented = true
                } label: {
                    Label("删除对话", systemImage: "trash")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17))
                .foregroundStyle(theme.textSecondary)
                .frame(width: 34, height: 36)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("更多操作")
    }

    // MARK: - Transcript Area
    private var transcriptArea: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                if appState.isLoadingMessages && turns.isEmpty {
                    VStack(spacing: 10) {
                        ProgressView().tint(theme.accentPrimary)
                        Text("加载消息中…")
                            .font(.system(size: 13))
                            .foregroundStyle(theme.textMuted)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if isEmpty {
                    EmptyChatView(appState: appState)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            Color.clear.frame(height: 8)
                            ForEach(turns) { turn in
                                MessageTurnView(
                                    appState: appState,
                                    turn: turn,
                                    isHighlighted: appState.highlightedMessageId == turn.id
                                )
                                .id(turn.id)
                            }
                            if let run = appState.activeLiveRun, shouldRenderLiveRunOverlay(run) {
                                liveRunView(run)
                                    .id("live-run-\(run.runKey)")
                            }
                            ForEach(appState.activeInterventions) { item in
                                InterventionCardView(intervention: item) { approved, text in
                                    await appState.resolveIntervention(item, approved: approved, responseText: text)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 6)
                            }
                            Color.clear
                                .frame(height: 16)
                                .id(bottomSentinelID)
                                .onAppear { isPinnedToBottom = true }
                                .onDisappear { isPinnedToBottom = false }
                        }
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: appState.scrollToBottomNonce) { _, _ in
                        scrollToBottom(proxy: proxy, animated: false)
                    }
                    .onChange(of: appState.activeLiveRun?.streamingText.count ?? 0) { _, _ in
                        if isPinnedToBottom {
                            scrollToBottom(proxy: proxy, animated: false)
                        }
                    }
                    .onChange(of: turns.count) { _, _ in
                        if isPinnedToBottom {
                            scrollToBottom(proxy: proxy, animated: true)
                        }
                    }
                    .onChange(of: appState.highlightedMessageId) { _, targetId in
                        if let targetId {
                            withAnimation(OCMotion.layout) {
                                proxy.scrollTo(targetId, anchor: .center)
                            }
                        }
                    }
                }

                if !isPinnedToBottom && !isEmpty {
                    Button {
                        isPinnedToBottom = true
                        scrollToBottom(proxy: proxy, animated: true)
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(theme.textPrimary)
                            .frame(width: 36, height: 36)
                            .ocSurfaceFloating(cornerRadius: 18)
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 16)
                    .padding(.bottom, 12)
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
                    .accessibilityLabel("回到底部")
                }
            }
            .animation(OCMotion.popup, value: isPinnedToBottom)
        }
    }

    private func shouldRenderLiveRunOverlay(_ run: LiveRunState) -> Bool {
        switch run.status {
        case .connecting, .running, .waitingForHuman, .error:
            return true
        case .completed, .interrupted:
            return false
        }
    }

    @ViewBuilder
    private func liveRunView(_ run: LiveRunState) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if run.runKey.hasPrefix("draft-") && !run.promptPreview.isEmpty {
                // Show draft optimistic prompt while awaiting resolved topicId
                HStack {
                    Spacer(minLength: 44)
                    Text(run.promptPreview)
                        .font(.system(size: 16))
                        .foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(theme.bgUserBubble, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .stroke(theme.borderUserBubble, lineWidth: 0.5)
                        )
                }
            }

            if !run.streamingReasoning.isEmpty || !run.activeTools.isEmpty {
                ToolActivityView(
                    reasoning: run.streamingReasoning.isEmpty ? nil : run.streamingReasoning,
                    reasoningDuration: nil,
                    tools: run.activeTools,
                    isStreaming: run.status == .running || run.status == .connecting,
                    clockTick: appState.clock.fastTick,
                    onOpenWorkspace: { appState.openWorkspace() }
                )
            }

            if !run.streamingText.isEmpty {
                MarkdownRenderer(
                    content: run.streamingText,
                    isStreaming: true,
                    codeFontSize: appState.settings.codeFontScale.pointSize
                )
            } else if run.status == .connecting || run.status == .running {
                HStack(spacing: 8) {
                    StatusIndicator(bucket: .running, tick: appState.clock.fastTick, size: 12)
                    let _ = appState.clock.slowTick
                    let elapsed = max(0, Date().timeIntervalSince(run.startedAt))
                    Text(run.status == .connecting ? "正在连接助手…" : "正在思考 · \(Formatters.elapsed(elapsed))")
                        .font(.system(size: 13.5))
                        .foregroundStyle(theme.textMuted)
                        .monospacedDigit()
                }
                .padding(.vertical, 4)
            }

            if run.status == .error, let msg = run.errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(theme.statusError)
                    Text(msg)
                        .font(.system(size: 13.5))
                        .foregroundStyle(theme.textPrimary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(theme.statusErrorBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func scrollToBottom(proxy: ScrollViewProxy, animated: Bool) {
        if animated {
            withAnimation(OCMotion.layout) {
                proxy.scrollTo(bottomSentinelID, anchor: .bottom)
            }
        } else {
            proxy.scrollTo(bottomSentinelID, anchor: .bottom)
        }
    }

    private func badgeColor(for bucket: TopicStatusBucket) -> Color {
        switch bucket {
        case .attention: return theme.statusAttention
        case .running: return theme.statusRunning
        case .unread: return theme.statusCompleted
        case .failed: return theme.statusError
        default: return theme.textMuted
        }
    }
}
