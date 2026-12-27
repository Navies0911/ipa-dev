import SwiftUI
import UIKit

private struct ChatScrollRequest: Equatable {
    enum Target: Equatable {
        case top
        case bottom(animated: Bool)
        case turn(id: String, updateHighlight: Bool)
    }

    let id = UUID()
    let target: Target
}

struct ChatScreenView: View {
    @ObservedObject var appState: AppState
    let isRegularLayout: Bool

    @Environment(\.appTheme) private var theme

    @State private var isPinnedToBottom: Bool = true
    @State private var isProgrammaticScrolling: Bool = false
    @State private var isNavigatorOpen: Bool = false
    @State private var pendingScrollRequest: ChatScrollRequest?
    @State private var scrollTask: Task<Void, Never>?
    @State private var navigatorScrollTask: Task<Void, Never>?
    @State private var highlightClearTask: Task<Void, Never>?
    @State private var lastAutoScrollAt: Date = .distantPast
    @State private var lastScrolledHighlightId: String?
    @State private var isRenameAlertPresented: Bool = false
    @State private var renameDraft: String = ""
    @State private var isDeleteConfirmPresented: Bool = false
    @State private var pendingDeleteTurn: NormalizedTurn?
    @StateObject private var keyboard = KeyboardObserver()

    private let topSentinelID = "chat-top-sentinel"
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

    private var partitionedTurns: (display: [NormalizedTurn], suppressedLiveTurn: NormalizedTurn?) {
        let all = appState.activeNormalizedTurns
        guard let run = appState.activeLiveRun,
              run.isSettling || run.status == .connecting || run.status == .running || run.status == .waitingForHuman else {
            return (all, nil)
        }

        let liveToolIds = Set(run.activeTools.map(\.id))
        var suppressed: NormalizedTurn?
        var display: [NormalizedTurn] = []
        display.reserveCapacity(all.count)

        for (idx, turn) in all.enumerated() {
            var isLiveMatch = false
            if turn.role == "assistant" {
                if let aid = run.assistantMessageId, !aid.isEmpty,
                   (turn.id == aid || turn.sourceMessageIds.contains(aid)) {
                    isLiveMatch = true
                } else if idx == all.count - 1 {
                    let sharesTool = !liveToolIds.isEmpty && !turn.tools.isEmpty
                        && !Set(turn.tools.map(\.id)).isDisjoint(with: liveToolIds)
                    let isPlaceholder = MessageNormalizer.isLoadingPlaceholder(turn.content)
                    let recentCreated = (turn.createdAt ?? .distantPast) >= run.startedAt.addingTimeInterval(-10)
                    let matchesBranch = run.branchParentId != nil
                        && turn.parentId == run.branchParentId
                        && (turn.createdAt ?? .distantPast) >= run.startedAt.addingTimeInterval(-15)
                    if sharesTool || isPlaceholder || recentCreated || matchesBranch {
                        isLiveMatch = true
                    }
                }
            }
            if isLiveMatch {
                suppressed = turn
            } else {
                display.append(turn)
            }
        }
        return (display, suppressed)
    }

    private var turns: [NormalizedTurn] {
        partitionedTurns.display
    }

    private var userTurns: [NormalizedTurn] {
        turns.filter { $0.role == "user" }
    }

    private var isEmpty: Bool {
        turns.isEmpty && appState.activeLiveRun == nil
    }

    private var activeMessagesError: String? {
        guard let tid = appState.activeTopicId else { return nil }
        return appState.messagesErrorByTopic[tid] ?? appState.messagesError
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            if let syncErr = appState.lastSyncError, !syncErr.isEmpty {
                syncErrorBanner(syncErr)
            }
            transcriptArea
            ComposerView(appState: appState, keyboardHeight: keyboard.height)
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .background(theme.bgCanvas.ignoresSafeArea())
        .ocOnChange(of: keyboard.isVisible) { wasVisible, isVisible in
            if !wasVisible && isVisible && isPinnedToBottom {
                appState.scrollToBottomNonce &+= 1
            }
        }
        .confirmationDialog(
            "确定删除这条消息？",
            isPresented: Binding(
                get: { pendingDeleteTurn != nil },
                set: { if !$0 { pendingDeleteTurn = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除消息", role: .destructive) {
                if let target = pendingDeleteTurn {
                    pendingDeleteTurn = nil
                    Task { await appState.deleteTurn(target) }
                }
            }
            Button("取消", role: .cancel) { pendingDeleteTurn = nil }
        }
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
    }

    private func syncErrorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(theme.statusAttention)
            Text(SignInErrorFormatter.describe(message: message))
                .font(.system(size: 12))
                .foregroundStyle(theme.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button("重试") {
                Task { await appState.refreshWorkspaceData(silent: false) }
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(theme.statusAttention)
            Button {
                appState.lastSyncError = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(theme.textMuted)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭提示")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(theme.statusAttentionBg)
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
                        .opacity(appState.activeContextUsageProgress > 0 ? 1.0 : 0.55)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("上下文用量")

                Button {
                    dismissGlobalKeyboard()
                    appState.startNewChat()
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 17.5, weight: .regular))
                        .foregroundStyle(theme.textSecondary)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("新建对话")

                if let topic = appState.activeTopic {
                    overflowMenu(for: topic)
                }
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
        let modelAccent = ModelAccent.resolve(modelId: appState.activeModel?.id, theme: theme)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                if appState.activeModel != nil {
                    ModelAccentDot(accent: modelAccent, size: 6.5, glowing: appState.isCurrentChatRunning)
                }
                Text(currentTitle)
                    .font(.system(size: 15.5, weight: .semibold))
                    .tracking(-0.15)
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
                    .ocPulse(isNamingActiveTopic)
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
            .frame(maxWidth: 168, alignment: .leading)
        }
        .buttonStyle(.plain)
    }

    private func overflowMenu(for topic: TopicItem) -> some View {
        Menu {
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
                    Label("标记为已读", systemImage: "checkmark.circle")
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
        let partitioned = partitionedTurns
        let displayTurns = partitioned.display
        let suppressedLiveTurn = partitioned.suppressedLiveTurn
        let navUserTurns = displayTurns.filter { $0.role == "user" }
        let chatEmpty = displayTurns.isEmpty && appState.activeLiveRun == nil

        return ZStack(alignment: .bottomTrailing) {
            ScrollViewReader { proxy in
                Group {
                    if appState.isLoadingMessages && displayTurns.isEmpty {
                        VStack(spacing: 10) {
                            ProgressView().tint(theme.accentPrimary)
                            Text("加载消息中…")
                                .font(.system(size: 13))
                                .foregroundStyle(theme.textMuted)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if chatEmpty, let tid = appState.activeTopicId, let err = activeMessagesError {
                        VStack(spacing: 14) {
                            OCContentUnavailableView {
                                Label("加载消息失败", systemImage: "exclamationmark.triangle")
                            } description: {
                                Text(SignInErrorFormatter.describe(message: err))
                            } actions: {
                                Button {
                                    Task { await appState.loadMessages(forTopicId: tid, forceRemote: true) }
                                } label: {
                                    Text("重新加载")
                                        .font(.system(size: 14.5, weight: .semibold))
                                        .foregroundStyle(theme.accentPrimaryFg)
                                        .padding(.horizontal, 20)
                                        .frame(minHeight: 40)
                                        .background(theme.accentPrimary, in: Capsule())
                                }
                                .buttonStyle(OCTactileButtonStyle())
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if chatEmpty {
                        EmptyChatView(appState: appState)
                    } else {
                        let editingId = appState.editingMessageId
                        let isRunning = appState.isCurrentChatRunning
                        let codeSize = appState.settings.codeFontScale.pointSize
                        let baseURL = appState.currentServerURL
                        let loadingFiles = appState.loadingPreviewFileIds
                        let highlightedId = appState.highlightedMessageId

                        ScrollView {
                            VStack(spacing: 0) {
                                Color.clear
                                    .frame(height: 8)
                                    .id(topSentinelID)

                                LazyVStack(alignment: .leading, spacing: 6) {
                                    ForEach(displayTurns) { turn in
                                        let rowFileIds = Set(
                                            (turn.files + turn.exportedFiles)
                                                .map(\.id)
                                                .filter { loadingFiles.contains($0) }
                                        )
                                        MessageTurnRow(
                                            appState: appState,
                                            turn: turn,
                                            isHighlighted: highlightedId == turn.id,
                                            isEditing: editingId == turn.id,
                                            isChatRunning: isRunning,
                                            codeFontSize: codeSize,
                                            serverBaseURL: baseURL,
                                            loadingFileIds: rowFileIds,
                                            onRequestDelete: { target in
                                                pendingDeleteTurn = target
                                            }
                                        )
                                        .equatable()
                                        .id(turn.id)
                                    }
                                }

                                LiveRunSlotView(
                                    appState: appState,
                                    suppressedTurn: suppressedLiveTurn,
                                    onStreamProgress: {
                                        if isPinnedToBottom {
                                            scheduleThrottledAutoScroll(proxy: proxy)
                                        }
                                    }
                                )

                                ForEach(appState.activeInterventions) { item in
                                    InterventionCardView(intervention: item) { approved, text in
                                        await appState.resolveIntervention(item, approved: approved, responseText: text)
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 6)
                                }

                                // Keep sentinel OUTSIDE LazyVStack so ScrollViewProxy.scrollTo always locates it
                                Color.clear
                                    .frame(height: 20)
                                    .id(bottomSentinelID)
                                    .onAppear {
                                        isPinnedToBottom = true
                                    }
                                    .onDisappear {
                                        if !isProgrammaticScrolling {
                                            isPinnedToBottom = false
                                        }
                                    }
                            }
                        }
                        .scrollDismissesKeyboard(.immediately)
                        .ocOnChange(of: appState.scrollToBottomNonce) { _ in
                            scrollToBottom(proxy: proxy, animated: false)
                        }
                        .ocOnChange(of: appState.activeTopicId) { _ in
                            isNavigatorOpen = false
                            navigatorScrollTask?.cancel()
                            lastScrolledHighlightId = nil
                        }
                        .ocOnChange(of: displayTurns.count) { _ in
                            if isPinnedToBottom {
                                scrollToBottom(proxy: proxy, animated: true)
                            }
                        }
                        .ocOnChange(of: appState.highlightedMessageId) { targetId in
                            if let targetId, targetId != lastScrolledHighlightId {
                                scrollToTurn(id: targetId, proxy: proxy, updateHighlight: false)
                            } else if targetId == nil {
                                lastScrolledHighlightId = nil
                            }
                        }
                        .ocOnChange(of: pendingScrollRequest) { req in
                            guard let req else { return }
                            pendingScrollRequest = nil
                            switch req.target {
                            case .top:
                                scrollToTop(proxy: proxy)
                            case .bottom(let animated):
                                scrollToBottom(proxy: proxy, animated: animated)
                            case .turn(let id, let updateHighlight):
                                scrollToTurn(id: id, proxy: proxy, updateHighlight: updateHighlight)
                            }
                        }
                        .onDisappear {
                            scrollTask?.cancel()
                            navigatorScrollTask?.cancel()
                            highlightClearTask?.cancel()
                        }
                        .overlay(alignment: .top) {
                            LinearGradient(
                                colors: [theme.bgCanvas, theme.bgCanvas.opacity(0)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .frame(height: 10)
                            .allowsHitTesting(false)
                        }
                        .overlay(alignment: .bottom) {
                            LinearGradient(
                                colors: [theme.bgCanvas.opacity(0), theme.bgCanvas],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .frame(height: 12)
                            .allowsHitTesting(false)
                        }
                    }
                }
            }

            if !chatEmpty && !isNavigatorOpen {
                VStack(spacing: 8) {
                    if navUserTurns.count >= 2 {
                        Button {
                            withAnimation(OCMotion.popup) {
                                isNavigatorOpen = true
                            }
                            appState.hapticSelectionNonce &+= 1
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "list.number")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text("\(navUserTurns.count)")
                                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                            }
                            .foregroundStyle(theme.textPrimary)
                            .padding(.horizontal, 10)
                            .frame(minWidth: 36, minHeight: 34)
                            .contentShape(Capsule())
                            .ocSurfaceFloating(cornerRadius: 17, interactive: true)
                        }
                        .buttonStyle(OCTactileButtonStyle(pressedScale: 0.94))
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                        .accessibilityLabel("打开提问导航（共 \(navUserTurns.count) 轮）")
                    }

                    if !isPinnedToBottom {
                        Button {
                            pendingScrollRequest = ChatScrollRequest(target: .bottom(animated: true))
                        } label: {
                            Image(systemName: "arrow.down")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(theme.textPrimary)
                                .frame(width: 36, height: 36)
                                .contentShape(Circle())
                                .ocSurfaceFloating(cornerRadius: 18, interactive: true)
                        }
                        .buttonStyle(OCTactileButtonStyle(pressedScale: 0.94))
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                        .accessibilityLabel("回到底部")
                    }
                }
                .padding(.trailing, 16)
                .padding(.bottom, 12)
                .zIndex(10)
            }

            if isNavigatorOpen && !chatEmpty {
                TurnNavigatorOverlay(
                    userTurns: navUserTurns,
                    highlightedTurnId: appState.highlightedMessageId,
                    onJumpToTurn: { turnId in
                        isNavigatorOpen = false
                        navigatorScrollTask?.cancel()
                        navigatorScrollTask = Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(40))
                            guard !Task.isCancelled else { return }
                            pendingScrollRequest = ChatScrollRequest(target: .turn(id: turnId, updateHighlight: true))
                        }
                    },
                    onJumpTop: {
                        isNavigatorOpen = false
                        pendingScrollRequest = ChatScrollRequest(target: .top)
                    },
                    onJumpBottom: {
                        isNavigatorOpen = false
                        pendingScrollRequest = ChatScrollRequest(target: .bottom(animated: true))
                    },
                    onDismiss: {
                        withAnimation(OCMotion.popup) {
                            isNavigatorOpen = false
                        }
                    }
                )
                .zIndex(20)
            }
        }
        .animation(OCMotion.popup, value: isPinnedToBottom)
        .animation(OCMotion.popup, value: isNavigatorOpen)
    }

    private func scheduleThrottledAutoScroll(proxy: ScrollViewProxy) {
        let now = Date()
        guard now.timeIntervalSince(lastAutoScrollAt) >= 0.16 else { return }
        lastAutoScrollAt = now
        proxy.scrollTo(bottomSentinelID, anchor: .bottom)
    }

    private func scrollToTop(proxy: ScrollViewProxy) {
        scrollTask?.cancel()
        isProgrammaticScrolling = true
        isPinnedToBottom = false
        let firstId = turns.first?.id
        withAnimation(OCMotion.layout) {
            proxy.scrollTo(topSentinelID, anchor: .top)
        }
        scrollTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            if let firstId {
                proxy.scrollTo(firstId, anchor: .top)
            }
            proxy.scrollTo(topSentinelID, anchor: .top)
            isProgrammaticScrolling = false
        }
    }

    private func scrollToTurn(id: String, proxy: ScrollViewProxy, updateHighlight: Bool) {
        scrollTask?.cancel()
        isProgrammaticScrolling = true
        isPinnedToBottom = false
        lastScrolledHighlightId = id
        if updateHighlight {
            appState.highlightedMessageId = id
            highlightClearTask?.cancel()
            highlightClearTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                if appState.highlightedMessageId == id {
                    appState.highlightedMessageId = nil
                }
            }
        }
        withAnimation(OCMotion.layout) {
            proxy.scrollTo(id, anchor: .top)
        }
        scrollTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            proxy.scrollTo(id, anchor: .top)
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled else { return }
            proxy.scrollTo(id, anchor: .top)
            isProgrammaticScrolling = false
        }
    }

    private func scrollToBottom(proxy: ScrollViewProxy, animated: Bool) {
        scrollTask?.cancel()
        isProgrammaticScrolling = true
        let lastTurnId = turns.last?.id
        let hasLive = appState.activeLiveRun != nil
        if animated {
            withAnimation(OCMotion.layout) {
                proxy.scrollTo(bottomSentinelID, anchor: .bottom)
            }
        } else {
            proxy.scrollTo(bottomSentinelID, anchor: .bottom)
        }
        // Two-pass settle accounts for LazyVStack height estimation as tall rows materialize
        scrollTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled else { return }
            if !hasLive, let lastTurnId {
                proxy.scrollTo(lastTurnId, anchor: .bottom)
            }
            proxy.scrollTo(bottomSentinelID, anchor: .bottom)
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }
            proxy.scrollTo(bottomSentinelID, anchor: .bottom)
            isProgrammaticScrolling = false
            isPinnedToBottom = true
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

/// Isolates streaming text/reasoning/clock reads so `ChatScreenView.body` stays cold during 4 Hz ticks.
private struct LiveRunSlotView: View {
    @ObservedObject var appState: AppState
    let suppressedTurn: NormalizedTurn?
    let onStreamProgress: () -> Void
    @Environment(\.appTheme) private var theme

    private func shouldRender(_ run: LiveRunState) -> Bool {
        if run.isSettling { return true }
        switch run.status {
        case .connecting, .running, .waitingForHuman, .error:
            return true
        case .completed, .interrupted:
            return false
        }
    }

    private func mergedTools(for run: LiveRunState) -> [ToolExecution] {
        guard let suppressed = suppressedTurn, !suppressed.tools.isEmpty else {
            return run.activeTools
        }
        var result = suppressed.tools
        var indexById: [String: Int] = [:]
        for (idx, item) in result.enumerated() {
            indexById[item.id] = idx
        }
        for liveTool in run.activeTools {
            if let existingIdx = indexById[liveTool.id] {
                var merged = liveTool
                if (merged.result?.isEmpty ?? true), let prevRes = result[existingIdx].result, !prevRes.isEmpty {
                    merged.result = prevRes
                }
                result[existingIdx] = merged
            } else {
                indexById[liveTool.id] = result.count
                result.append(liveTool)
            }
        }
        return result
    }

    var body: some View {
        if let run = appState.activeLiveRun, shouldRender(run) {
            let tools = mergedTools(for: run)
            let progressKey = "\(run.runKey)|\(run.streamingText.count)|\(run.streamingReasoning.count)|\(tools.count)|\(suppressedTurn?.content.count ?? 0)|\(run.status.rawValue)|\(run.isSettling)"
            liveRunContent(run, mergedTools: tools)
                .id("live-run-\(run.runKey)")
                .ocOnChange(of: progressKey) { _ in
                    onStreamProgress()
                }
        }
    }

    @ViewBuilder
    private func liveRunContent(_ run: LiveRunState, mergedTools: [ToolExecution]) -> some View {
        let fileService = appState.files
        let effectiveText: String = {
            let streamTrimmed = run.streamingText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !streamTrimmed.isEmpty && !MessageNormalizer.isLoadingPlaceholder(streamTrimmed) {
                return run.streamingText
            }
            if let supContent = suppressedTurn?.content {
                let supTrimmed = supContent.trimmingCharacters(in: .whitespacesAndNewlines)
                if !supTrimmed.isEmpty && !MessageNormalizer.isLoadingPlaceholder(supTrimmed) {
                    return supContent
                }
            }
            return run.streamingText
        }()
        let effectiveReasoning: String? = {
            if !run.streamingReasoning.isEmpty { return run.streamingReasoning }
            if let r = suppressedTurn?.reasoning, !r.isEmpty { return r }
            return nil
        }()
        let trimmedStream = effectiveText.trimmingCharacters(in: .whitespacesAndNewlines)
        let showStreamMarkdown = !trimmedStream.isEmpty && !MessageNormalizer.isLoadingPlaceholder(trimmedStream)
        let isActive = !run.isSettling && (run.status == .running || run.status == .connecting)
        let draftShape = UnevenRoundedRectangle(
            topLeadingRadius: 18,
            bottomLeadingRadius: 18,
            bottomTrailingRadius: 6,
            topTrailingRadius: 18,
            style: .continuous
        )
        let hasDraftBubble = run.runKey.hasPrefix("draft-")
            && (!run.promptPreview.isEmpty || !run.optimisticImages.isEmpty || !run.optimisticFiles.isEmpty)

        VStack(alignment: .leading, spacing: 10) {
            if hasDraftBubble {
                HStack {
                    Spacer(minLength: 44)
                    VStack(alignment: .trailing, spacing: 6) {
                        if !run.optimisticImages.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(run.optimisticImages) { img in
                                        AuthenticatedImageView(
                                            urlString: img.url,
                                            loader: { try await fileService.downloadAuthenticatedData(urlString: $0) },
                                            maxHeight: 200,
                                            fileId: img.id,
                                            serverBaseURL: appState.currentServerURL,
                                            title: img.alt
                                        )
                                    }
                                }
                            }
                        }
                        if !run.optimisticFiles.isEmpty {
                            VStack(alignment: .trailing, spacing: 6) {
                                ForEach(run.optimisticFiles) { file in
                                    FileAttachmentCard(
                                        file: file,
                                        isLoading: appState.loadingPreviewFileIds.contains(file.id)
                                    ) {
                                        Task { await appState.previewAttachment(file) }
                                    }
                                }
                            }
                        }
                        if !run.promptPreview.isEmpty {
                            Text(run.promptPreview)
                                .font(.system(size: 16))
                                .lineSpacing(5)
                                .foregroundStyle(theme.textPrimary)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(theme.bgUserBubble, in: draftShape)
                                .overlay(draftShape.strokeBorder(theme.borderUserBubble, lineWidth: OCMetrics.hairline))
                        }
                    }
                }
            }

            if effectiveReasoning != nil || !mergedTools.isEmpty {
                LiveToolActivityClockView(
                    clock: appState.clock,
                    reasoning: effectiveReasoning,
                    tools: mergedTools,
                    isStreaming: isActive,
                    onOpenWorkspace: { appState.openWorkspace() }
                )
            }

            if showStreamMarkdown {
                MarkdownRenderer(
                    content: effectiveText,
                    isStreaming: isActive,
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
            } else if isActive {
                HStack(spacing: 8) {
                    StatusIndicator(bucket: .running, clock: appState.clock, size: 12)
                    LiveElapsedStatusText(
                        clock: appState.clock,
                        startedAt: run.startedAt,
                        isConnecting: run.status == .connecting
                    )
                }
                .padding(.vertical, 4)
            }

            if run.status == .error, let msg = run.errorMessage {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(theme.statusError)
                        .padding(.top, 1)
                    Text(SignInErrorFormatter.describe(message: msg))
                        .font(.system(size: 13.5))
                        .foregroundStyle(theme.textPrimary)
                    Spacer(minLength: 4)
                    if !run.promptPreview.isEmpty {
                        Button("重试") {
                            let retryPrompt = run.promptPreview
                            let retryParent = run.branchParentId
                            let retryTopicId: String? = run.runKey.hasPrefix("draft-") ? nil : run.topicId
                            appState.liveRuns.removeValue(forKey: run.runKey)
                            if appState.activeDraftKey == run.runKey {
                                appState.activeDraftKey = nil
                            }
                            Task {
                                await appState.startAgentRun(
                                    prompt: retryPrompt,
                                    topicId: retryTopicId,
                                    fileIds: [],
                                    toolHints: [],
                                    parentMessageId: retryParent,
                                    steer: false
                                )
                            }
                        }
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(theme.statusError)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(theme.bgElevated.opacity(0.85), in: Capsule())
                        .buttonStyle(OCTactileButtonStyle())
                    }
                    Button {
                        appState.liveRuns.removeValue(forKey: run.runKey)
                        if appState.activeDraftKey == run.runKey {
                            appState.activeDraftKey = nil
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(theme.textMuted)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭错误提示")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.statusErrorBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

private struct LiveToolActivityClockView: View {
    @ObservedObject var clock: StatusClock
    let reasoning: String?
    let tools: [ToolExecution]
    let isStreaming: Bool
    let onOpenWorkspace: () -> Void

    var body: some View {
        ToolActivityView(
            reasoning: reasoning,
            reasoningDuration: nil,
            tools: tools,
            isStreaming: isStreaming,
            clockTick: isStreaming ? clock.fastTick : 0,
            onOpenWorkspace: onOpenWorkspace
        )
    }
}

private struct LiveElapsedStatusText: View {
    @ObservedObject var clock: StatusClock
    let startedAt: Date
    let isConnecting: Bool
    @Environment(\.appTheme) private var theme

    var body: some View {
        let _ = clock.slowTick
        let elapsed = max(0, Date().timeIntervalSince(startedAt))
        Text(isConnecting ? "正在连接…" : "正在思考 · \(Formatters.elapsed(elapsed))")
            .font(.system(size: 13.5))
            .foregroundStyle(theme.textMuted)
            .monospacedDigit()
    }
}
