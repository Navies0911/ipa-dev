import Combine
import Foundation
import SwiftUI
import UserNotifications

enum AuthPhase: Equatable {
    case checking
    case signedOut
    case signedIn(AuthUser)
    case connectionError(String)
}

enum WorkspaceTab: String, Hashable, Identifiable, CaseIterable {
    case status, changes, files, terminal
    var id: String { rawValue }
    var title: String {
        switch self {
        case .status: return "状态"
        case .changes: return "变更"
        case .files: return "文件"
        case .terminal: return "终端"
        }
    }
}

struct AppToast: Identifiable, Equatable {
    let id = UUID()
    let message: String
    let isError: Bool
    let topicId: String?
}

struct ExpandedWidgetPayload: Identifiable, Equatable {
    let id = UUID()
    let kind: VisualWidgetKind
    let code: String
    let title: String?
}

struct PreviewFilePayload: Identifiable, Equatable {
    let id = UUID()
    let url: URL
}

struct PreviewImagePayload: Identifiable, Equatable {
    let id = UUID()
    let url: URL
    let fileId: String?
    let title: String?
}

struct EditingMessageState: Equatable {
    let messageId: String
    let originalContent: String
    let parentId: String?
}

struct ModelRef: Equatable, Hashable, Sendable {
    let model: String
    let provider: String
}

@MainActor
final class AppState: ObservableObject {
    // MARK: - Auth & Lifecycle
    @Published var authPhase: AuthPhase = .checking
    @Published var currentServerURL: String = ""
    @Published var isOffline: Bool = false
    @Published var hasCachedSession: Bool = false
    @Published var isSceneActive: Bool = true
    @Published var isRefreshing: Bool = false
    @Published var isLoadingModels: Bool = false
    @Published var modelsError: String?
    @Published var isLoadingMessages: Bool = false
    @Published var messagesError: String?
    @Published var messagesErrorByTopic: [String: String] = [:]
    @Published var lastSyncError: String?

    var authPhaseKey: String {
        switch authPhase {
        case .checking: return "checking"
        case .signedOut: return "signedOut"
        case .signedIn(let u): return "signedIn-\(u.id)"
        case .connectionError: return "error"
        }
    }

    var currentUser: AuthUser? {
        if case .signedIn(let user) = authPhase { return user }
        return cachedUser
    }
    @Published private var cachedUser: AuthUser?

    // MARK: - Services
    let sessionStore: SessionStore
    let trpc: TRPCClient
    let authService: AuthService
    let api: LobeAPIClient
    let gatewayHub: GatewayConnectionHub
    let files: FileTransferService
    let database: LocalDatabase?
    let clock: StatusClock

    // MARK: - Domain State
    @Published var serverConfig: ServerConfig = ServerConfig()
    @Published var userState: UserState = UserState()
    @Published var settings: AppSettings
    @Published var models: [ModelItem] = []
    @Published var defaultProviderId: String = ""
    @Published var agents: [AgentItem] = []
    @Published var activeAgentId: String = ""
    @Published var topics: [TopicItem] = []
    @Published var projects: [ProjectItem] = []
    @Published var projectTopicsMap: [String: [String]] = [:]
    @Published var workingDirsByProject: [String: [ProjectWorkingDirectory]] = [:]
    @Published var devices: [DeviceItem] = []
    @Published var deviceRunningCounts: [String: Int] = [:]
    @Published var connectors: [ConnectorItem] = []
    @Published var activeTopicId: String?
    @Published var messagesByTopic: [String: [ChatMessage]] = [:]
    @Published var rootBranchIndexByTopic: [String: Int] = [:]
    @Published var pendingBranchParentIds: [String: String] = [:]
    @Published var liveRuns: [String: LiveRunState] = [:]
    @Published var pendingInterventions: [String: [PendingIntervention]] = [:]
    @Published var selectedDeviceId: String?
    @Published var selectedProjectId: String?
    @Published var selectedWorkingDirPath: String?

    // MARK: - Composer & Navigation State
    @Published var composerText: String = ""
    @Published var pendingAttachments: [PendingAttachment] = []
    @Published var oneShotToolHints: [String] = []
    @Published var editingMessage: EditingMessageState?
    @Published var editingMessageId: String?
    @Published var editingText: String = ""
    @Published var isSavingEdit: Bool = false
    @Published var editError: String?
    @Published var isVisualModeEnabled: Bool = false
    @Published var highlightedMessageId: String?
    @Published var scrollToBottomNonce: Int = 0
    @Published var activeDraftKey: String?
    @Published var namingTopicIds: Set<String> = []
    @Published var loadingPreviewFileIds: Set<String> = []

    // MARK: - Shell Navigation & Sheets
    @Published var groupMode: SidebarGroupMode
    @Published var isLeftDrawerOpen: Bool = false
    @Published var isRightDrawerOpen: Bool = false
    @Published var activeWorkspaceTab: WorkspaceTab = .status
    @Published var isSearchPresented: Bool = false
    @Published var isSettingsPresented: Bool = false
    @Published var isToolsHubPresented: Bool = false
    @Published var isContextSheetPresented: Bool = false
    @Published var isContextUsagePresented: Bool = false
    @Published var isCapabilitySheetPresented: Bool = false
    @Published var isModelPickerPresented: Bool = false
    @Published var isReasoningSliderPresented: Bool = false
    var isSuppressingEdgeSwipe: Bool = false
    @Published var isDevicesSheetPresented: Bool = false
    @Published var isDiagnosticsSheetPresented: Bool = false
    @Published var editingProject: ProjectItem?
    @Published var isNewProjectSheetPresented: Bool = false
    @Published var expandedWidget: ExpandedWidgetPayload?
    @Published var previewFile: PreviewFilePayload?
    @Published var previewImage: PreviewImagePayload?
    @Published var toast: AppToast?
    @Published var hapticSendNonce: Int = 0
    @Published var hapticSuccessNonce: Int = 0
    @Published var hapticErrorNonce: Int = 0
    @Published var hapticSelectionNonce: Int = 0
    @Published var hapticCompleteNonce: Int = 0

    // MARK: - Internal Run Pool & Guards
    var streamClients: [String: GatewayStreamClient] = [:]
    var streamTasks: [String: Task<Void, Never>] = [:]
    var execTasks: [String: Task<Void, Never>] = [:]
    var cancelledDraftKeys: Set<String> = []
    var titleVersions: [String: Int] = [:]
    var protectedTitleUntil: [String: (title: String, until: Date)] = [:]
    @Published var selectedModelOverrideByTopic: [String: ModelRef] = [:]
    var confirmedTopicModels: [String: ModelRef] = [:]
    var confirmedAgentModels: [String: ModelRef] = [:]
    var confirmedModelEfforts: [String: ReasoningEffort] = [:]
    var protectedTopicModelUntil: [String: (ref: ModelRef, until: Date)] = [:]
    var modelSyncTask: Task<Void, Never>?
    var modelSyncVersion: Int = 0
    var uploadTasks: [UUID: Task<Void, Never>] = [:]
    var streamGenerations: [String: UInt64] = [:]
    var nextStreamGeneration: UInt64 = 0
    var settledOperationIds: Set<String> = []
    var lastSyncNeededAt: [String: Date] = [:]
    var messagesLoadSeq: [String: UInt64] = [:]
    var completionTasks: [String: Task<Void, Never>] = [:]
    private static let lastSignedInUserIdKey = "io.github.navies0911.lobechamber.lastUserId.v1"

    struct PendingStreamChunk {
        var text: String
        var replace: Bool
    }

    private struct NormalizedTurnsCacheEntry {
        let topicId: String
        let revision: Int
        let rootBranchIndex: Int?
        let pendingBranchParentId: String?
        let turns: [NormalizedTurn]
    }

    @Published var messagesRevisionByTopic: [String: Int] = [:]
    private var normalizedTurnsCache: NormalizedTurnsCacheEntry?
    var pendingStreamText: [String: PendingStreamChunk] = [:]
    var pendingStreamReasoning: [String: PendingStreamChunk] = [:]
    var streamFlushTasks: [String: Task<Void, Never>] = [:]
    private var messageLRUOrder: [String] = []
    private let maxCachedTopics = 50
    private var devicePollTask: Task<Void, Never>?
    private var keepaliveTask: Task<Void, Never>?
    private var foregroundRefreshTask: Task<Void, Never>?
    private var lastForegroundRefreshAt: Date = .distantPast
    private var isRefreshingTopics: Bool = false
    private var toastDismissTask: Task<Void, Never>?
    private var isUnauthorizedHalted: Bool = false
    @Published var isConnectionWarmed: Bool = false

    // MARK: - Init
    init() {
        let store = SessionStore()
        let client = TRPCClient(sessionStore: store)
        let apiClient = LobeAPIClient(trpc: client)
        self.sessionStore = store
        self.trpc = client
        self.authService = AuthService(sessionStore: store, urlSession: client.urlSession)
        self.api = apiClient
        self.gatewayHub = GatewayConnectionHub(api: apiClient, urlSession: client.wsSession)
        self.files = FileTransferService(api: apiClient, urlSession: client.urlSession)
        self.database = try? LocalDatabase.makeDefault()
        self.clock = StatusClock()
        let loadedSettings = AppSettings.load()
        self.settings = loadedSettings
        self.groupMode = loadedSettings.defaultGroupMode
        OCHaptics.isEnabled = loadedSettings.hapticsEnabled
    }

    // MARK: - Computed Helpers
    var activeTopic: TopicItem? {
        guard let id = activeTopicId else { return nil }
        return topics.first(where: { $0.id == id })
    }

    var activeAgent: AgentItem? {
        if let topicAgentId = activeTopic?.agentId,
           let match = agents.first(where: { $0.id == topicAgentId }) {
            return match
        }
        return agents.first(where: { $0.id == activeAgentId }) ?? agents.first
    }

    var activeLiveRun: LiveRunState? {
        if let tid = activeTopicId, let run = liveRuns[tid] {
            return run
        }
        if let draftKey = activeDraftKey, let run = liveRuns[draftKey] {
            return run
        }
        return nil
    }

    var isCurrentChatRunning: Bool {
        guard let run = activeLiveRun else { return false }
        return !run.isSettling && (run.status == .connecting || run.status == .running)
    }

    var hasAnyRunningOrAttention: Bool {
        if liveRuns.values.contains(where: { $0.status == .waitingForHuman || (!$0.isSettling && ($0.status == .connecting || $0.status == .running)) }) {
            return true
        }
        return topics.contains(where: { isTopicVisible($0) && ($0.status == .running || $0.status == .waitingForHuman) })
    }

    var highestBackgroundBadgeBucket: TopicStatusBucket? {
        var best: TopicStatusBucket?
        for topic in topics where topic.id != activeTopicId && isTopicVisible(topic) {
            let bucket = TopicGrouping.bucket(for: topic, liveRun: liveRuns[topic.id])
            switch bucket {
            case .attention:
                return .attention
            case .running:
                best = .running
            case .unread:
                if best == nil { best = .unread }
            case .failed:
                if best == nil || best == .unread { best = .failed }
            default:
                break
            }
        }
        for (key, run) in liveRuns where key != activeTopicId && key != activeDraftKey && key.hasPrefix("draft-") {
            if run.status == .waitingForHuman { return .attention }
            if !run.isSettling && (run.status == .running || run.status == .connecting) { best = .running }
        }
        return best
    }

    var activeModel: ModelItem? {
        let overrideKey = activeTopicId ?? activeDraftKey
        let overrideRef = overrideKey.flatMap { selectedModelOverrideByTopic[$0] }
        let modelId = overrideRef?.model ?? activeTopic?.model ?? settings.preferredModelId ?? activeAgent?.model
        let providerId = overrideRef?.provider ?? activeTopic?.provider ?? settings.preferredProviderId ?? activeAgent?.provider
        let chatModels = models.filter {
            $0.enabled && $0.type == "chat" && !$0.id.lowercased().contains("embedding")
        }
        if let mid = modelId {
            if let pid = providerId, let exact = chatModels.first(where: { $0.id == mid && $0.providerId == pid }) {
                return exact
            }
            if let match = chatModels.first(where: { $0.id == mid }) {
                return match
            }
        }
        return chatModels.first ?? models.first
    }

    var activeReasoningEffort: ReasoningEffort {
        guard let model = activeModel else { return .auto }
        return model.normalizedReasoningEffort(settings.reasoningEffortByModel[model.id])
    }

    var activeMessages: [ChatMessage] {
        guard let tid = activeTopicId else { return [] }
        return messagesByTopic[tid] ?? []
    }

    var activeNormalizedTurns: [NormalizedTurn] {
        guard let tid = activeTopicId else { return [] }
        let rev = messagesRevisionByTopic[tid] ?? 0
        let rootIdx = rootBranchIndexByTopic[tid]
        let pendingParent = pendingBranchParentIds[tid]
        if let cached = normalizedTurnsCache,
           cached.topicId == tid,
           cached.revision == rev,
           cached.rootBranchIndex == rootIdx,
           cached.pendingBranchParentId == pendingParent {
            return cached.turns
        }
        let raw = messagesByTopic[tid] ?? []
        let turns = MessageNormalizer.normalize(
            raw,
            rootBranchIndex: rootIdx,
            allowPendingBranch: pendingParent != nil
        )
        normalizedTurnsCache = NormalizedTurnsCacheEntry(
            topicId: tid,
            revision: rev,
            rootBranchIndex: rootIdx,
            pendingBranchParentId: pendingParent,
            turns: turns
        )
        return turns
    }

    func boundDeviceId(for topic: TopicItem) -> String? {
        if let runDid = liveRuns[topic.id]?.deviceId?.trimmingCharacters(in: .whitespacesAndNewlines), !runDid.isEmpty {
            return runDid
        }
        if let metaDid = topic.metadata?.effectiveDeviceId {
            return metaDid
        }
        if let wdId = topic.projectWorkingDirectoryId {
            for dirs in workingDirsByProject.values {
                if let match = dirs.first(where: { $0.id == wdId }),
                   let wdDid = match.deviceId?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !wdDid.isEmpty {
                    return wdDid
                }
            }
        }
        return nil
    }

    /// Only show cloud topics or topics bound to an owned, currently ONLINE device.
    /// Offline and non-owned device conversations are strictly hidden.
    func isTopicVisible(_ topic: TopicItem) -> Bool {
        guard let did = boundDeviceId(for: topic) else { return true }
        return devices.contains(where: { $0.deviceId == did && $0.online })
    }

    func isTopicIdVisible(_ topicId: String) -> Bool {
        if let topic = topics.first(where: { $0.id == topicId }) {
            return isTopicVisible(topic)
        }
        if let runDid = liveRuns[topicId]?.deviceId, !runDid.isEmpty {
            return devices.contains(where: { $0.deviceId == runDid && $0.online })
        }
        return true
    }

    var visibleTopics: [TopicItem] {
        topics.filter { isTopicVisible($0) }
    }

    var activeTopicDevice: DeviceItem? {
        if let topic = activeTopic, let did = boundDeviceId(for: topic) {
            return devices.first(where: { $0.deviceId == did && $0.online })
        }
        if let did = activeLiveRun?.deviceId, !did.isEmpty {
            return devices.first(where: { $0.deviceId == did && $0.online })
        }
        if activeTopicId == nil, let did = selectedDeviceId {
            return devices.first(where: { $0.deviceId == did && $0.online })
        }
        return nil
    }

    var workspaceTargetDevice: DeviceItem? {
        if let did = selectedDeviceId, let d = devices.first(where: { $0.deviceId == did && $0.online }) {
            return d
        }
        if let topicDevice = activeTopicDevice, topicDevice.online {
            return topicDevice
        }
        return devices.first(where: { $0.online })
    }

    var isActiveTopicBoundToOfflineDevice: Bool {
        guard let topic = activeTopic, let did = boundDeviceId(for: topic), !did.isEmpty else { return false }
        guard let device = devices.first(where: { $0.deviceId == did }) else { return true }
        return !device.online
    }

    var activeInterventions: [PendingIntervention] {
        guard let opId = activeLiveRun?.operationId ?? activeTopic?.metadata?.runningOperation?.operationId,
              !opId.isEmpty else { return [] }
        return pendingInterventions[opId] ?? []
    }

    var activeCurrentContextTokens: Int {
        if let latest = activeNormalizedTurns.reversed().compactMap({ $0.lastStepUsage ?? $0.usage }).first {
            let io = (latest.totalInputTokens ?? 0) + (latest.totalOutputTokens ?? 0)
            if io > 0 { return io }
            if let total = latest.totalTokens, total > 0 { return total }
        }
        return activeTotalTokens
    }

    var activeContextUsageProgress: Double {
        let total = activeCurrentContextTokens
        let window = activeModel?.contextWindowTokens ?? 128_000
        guard window > 0, total > 0 else { return 0 }
        return min(1.0, Double(total) / Double(window))
    }

    var activeTotalTokens: Int {
        let summed = activeNormalizedTurns.compactMap(\.usage?.totalTokens).reduce(0, +)
        if summed > 0 { return summed }
        return activeTopic?.totalTokens
            ?? MessageNormalizer.flattenRaw(activeMessages).compactMap(\.usage?.totalTokens).reduce(0, +)
    }

    var activeSessionCacheStats: (latestInput: Int, latestCached: Int, latestWrite: Int, totalInput: Int, totalCached: Int, totalWrite: Int) {
        let usages = activeNormalizedTurns.compactMap(\.usage)
        let latest = usages.last
        let totalIn = usages.compactMap(\.totalInputTokens).reduce(0, +)
        let totalCached = usages.compactMap(\.inputCachedTokens).reduce(0, +)
        let totalWrite = usages.compactMap(\.inputWriteCacheTokens).reduce(0, +)
        return (
            latestInput: latest?.totalInputTokens ?? 0,
            latestCached: latest?.inputCachedTokens ?? 0,
            latestWrite: latest?.inputWriteCacheTokens ?? 0,
            totalInput: totalIn,
            totalCached: totalCached,
            totalWrite: totalWrite
        )
    }

    var totalConnectorToolCount: Int {
        connectors.filter(\.isEnabled).reduce(0) { $0 + $1.toolCount }
    }

    var enabledToolBadgeCount: Int {
        let pinned = Set(settings.pinnedToolIds)
        return pinned.count + oneShotToolHints.count
    }

    func project(for topic: TopicItem) -> ProjectItem? {
        if let pid = topic.projectId, let match = projects.first(where: { $0.id == pid }) {
            return match
        }
        for (pid, topicIds) in projectTopicsMap where topicIds.contains(topic.id) {
            if let match = projects.first(where: { $0.id == pid }) {
                return match
            }
        }
        return nil
    }

    func effectiveTopicsForGrouping() -> [TopicItem] {
        var result = topics
        let existingIds = Set(result.map(\.id))
        // Inject pending draft runs that haven't resolved to a real topicId yet
        for (key, run) in liveRuns where key.hasPrefix("draft-") && !existingIds.contains(key) {
            let syntheticStatus: ChatTopicStatus
            switch run.status {
            case .connecting, .running: syntheticStatus = .running
            case .waitingForHuman: syntheticStatus = .waitingForHuman
            case .completed: syntheticStatus = .unread
            case .error: syntheticStatus = .failed
            case .interrupted: syntheticStatus = .active
            }
            let title = run.placeholderTitle?.isEmpty == false
                ? run.placeholderTitle
                : TopicNaming.placeholderTitle(from: run.promptPreview)
            result.insert(
                TopicItem(
                    id: key,
                    title: title,
                    agentId: run.agentId,
                    projectId: run.projectId,
                    status: syntheticStatus,
                    model: run.model,
                    createdAt: run.startedAt,
                    updatedAt: run.startedAt,
                    metadata: TopicMetadata(deviceId: run.deviceId, boundDeviceId: run.deviceId)
                ),
                at: 0
            )
        }
        return result.filter { isTopicVisible($0) }
    }

    func resolveFastModel() -> (provider: String, model: String)? {
        if let pid = settings.fastProviderOverrideId, !pid.isEmpty,
           let mid = settings.fastModelOverrideId, !mid.isEmpty {
            return (pid, mid)
        }
        if let pid = userState.topicSystemProvider, !pid.isEmpty,
           let mid = userState.topicSystemModel, !mid.isEmpty {
            return (pid, mid)
        }
        let chatModels = models.filter { $0.enabled && $0.type == "chat" }
        let keywords = ["flash-lite", "flash", "mini", "haiku", "nano", "fast"]
        for kw in keywords {
            if let m = chatModels.first(where: { $0.id.lowercased().contains(kw) || $0.displayName.lowercased().contains(kw) }) {
                return (m.providerId, m.id)
            }
        }
        if let m = activeModel {
            return (m.providerId, m.id)
        }
        if let m = chatModels.first {
            return (m.providerId, m.id)
        }
        return nil
    }

    // MARK: - Settings & Clock & Toast
    func updateSettings(_ mutate: (inout AppSettings) -> Void) {
        mutate(&settings)
        settings.save()
        OCHaptics.isEnabled = settings.hapticsEnabled
    }

    func updateClockState() {
        if isSceneActive && hasAnyRunningOrAttention {
            clock.start()
        } else {
            clock.pause()
        }
    }

    func showToast(_ message: String, isError: Bool = false, topicId: String? = nil) {
        toastDismissTask?.cancel()
        toast = AppToast(message: message, isError: isError, topicId: topicId)
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    func dismissToast() {
        toastDismissTask?.cancel()
        toast = nil
    }

    // MARK: - Bootstrap & Auth
    private func wipeUserScopedLocalCachesAndMemory() async {
        if let db = database {
            try? await db.clearAll()
        }
        for (_, task) in uploadTasks { task.cancel() }
        uploadTasks.removeAll()
        FileTransferService.clearAllStagedFiles()
        modelSyncTask?.cancel()
        modelSyncTask = nil
        modelSyncVersion = 0
        confirmedTopicModels = [:]
        confirmedAgentModels = [:]
        confirmedModelEfforts = [:]
        await gatewayHub.disconnectAll()
        protectedTopicModelUntil = [:]
        selectedModelOverrideByTopic = [:]
        settledOperationIds = []
        lastSyncNeededAt = [:]
        messagesLoadSeq = [:]
        streamGenerations = [:]
        for (_, task) in completionTasks { task.cancel() }
        completionTasks.removeAll()
        try? files.clearPreviewCache()
        MarkdownRenderCache.shared.removeAll()
        normalizedTurnsCache = nil
        messagesRevisionByTopic = [:]
        messagesByTopic = [:]
        rootBranchIndexByTopic = [:]
        pendingBranchParentIds = [:]
        messageLRUOrder = []
        topics = []
        projects = []
        projectTopicsMap = [:]
        workingDirsByProject = [:]
        devices = []
        deviceRunningCounts = [:]
        connectors = []
        agents = []
        models = []
        activeAgentId = ""
        activeTopicId = nil
        activeDraftKey = nil
        selectedDeviceId = nil
        selectedProjectId = nil
        liveRuns = [:]
        pendingInterventions = [:]
        cancelledDraftKeys = []
        namingTopicIds = []
        updateSettings { s in
            s.manuallyRenamedTopicIds = []
            s.pinnedToolIds = []
            s.reasoningEffortByModel = [:]
            s.autoToolsEnabled = true
        }
    }

    func bootstrap() async {
        authPhase = .checking
        isUnauthorizedHalted = false
        Task.detached(priority: .utility) {
            FileTransferService.cleanupStaleStagedFiles(olderThan: 86_400)
        }
        guard let saved = await sessionStore.load(), !saved.serverURL.isEmpty else {
            hasCachedSession = false
            authPhase = .signedOut
            return
        }
        let lastUserId = UserDefaults.standard.string(forKey: Self.lastSignedInUserIdKey)
        currentServerURL = saved.serverURL
        cachedUser = saved.user
        hasCachedSession = true

        if let savedUid = saved.user?.id, !savedUid.isEmpty, savedUid == lastUserId {
            await loadOfflineCache()
        }

        do {
            if let user = try await authService.getSession() {
                if let lastUserId, !lastUserId.isEmpty, lastUserId != user.id {
                    await wipeUserScopedLocalCachesAndMemory()
                } else if saved.user?.id != nil && saved.user?.id != user.id {
                    await wipeUserScopedLocalCachesAndMemory()
                }
                UserDefaults.standard.set(user.id, forKey: Self.lastSignedInUserIdKey)
                cachedUser = user
                isOffline = false
                isConnectionWarmed = true
                authPhase = .signedIn(user)
                await DiagnosticsLogger.shared.log("auth", "Session verified")
                startConnectionKeepalive()
                startDevicePolling()
                await refreshWorkspaceData(silent: false)
                await restoreActiveTopicIfNeeded()
            } else {
                await wipeUserScopedLocalCachesAndMemory()
                UserDefaults.standard.removeObject(forKey: Self.lastSignedInUserIdKey)
                authPhase = .signedOut
                hasCachedSession = false
            }
        } catch let error as APIError where error.isUnauthorized {
            await wipeUserScopedLocalCachesAndMemory()
            UserDefaults.standard.removeObject(forKey: Self.lastSignedInUserIdKey)
            authPhase = .signedOut
            hasCachedSession = false
            stopConnectionKeepalive()
            stopDevicePolling()
        } catch {
            await DiagnosticsLogger.shared.log("auth", "Bootstrap network error: \(error.localizedDescription)")
            if let user = saved.user, user.id == lastUserId, !topics.isEmpty {
                // Graceful offline cache mode instead of infinite spinner
                isOffline = true
                authPhase = .signedIn(user)
                showToast("当前离线，已加载本地缓存")
            } else {
                authPhase = .connectionError(error.localizedDescription)
            }
        }
    }

    func enterOfflineCachedMode() {
        let fallbackUser = cachedUser ?? AuthUser(id: "offline", name: "离线用户")
        isOffline = true
        authPhase = .signedIn(fallbackUser)
        showToast("已进入离线只读模式")
    }

    func completeSignIn(user: AuthUser, serverURL: String) async {
        let prevUserId = UserDefaults.standard.string(forKey: Self.lastSignedInUserIdKey)
        let serverChanged = !currentServerURL.isEmpty && currentServerURL != serverURL
        if serverChanged || (prevUserId != nil && prevUserId != user.id) {
            stopAllLiveRuns()
            await wipeUserScopedLocalCachesAndMemory()
        }
        UserDefaults.standard.set(user.id, forKey: Self.lastSignedInUserIdKey)
        currentServerURL = serverURL
        cachedUser = user
        hasCachedSession = true
        isOffline = false
        isConnectionWarmed = true
        isUnauthorizedHalted = false
        lastSyncError = nil
        modelsError = nil
        messagesError = nil
        authPhase = .signedIn(user)
        await DiagnosticsLogger.shared.log("auth", "Signed in successfully")
        startConnectionKeepalive()
        startDevicePolling()
        await refreshWorkspaceData(silent: false)
    }

    func signOut(clearLocalCache: Bool = true) async {
        stopConnectionKeepalive()
        stopDevicePolling()
        stopAllLiveRuns()
        await gatewayHub.disconnectAll()
        clock.pause()
        await authService.signOut()
        UserDefaults.standard.removeObject(forKey: Self.lastSignedInUserIdKey)
        // Always wipe local cache & user-scoped caches on sign-out to prevent cross-account leakage
        _ = clearLocalCache
        await wipeUserScopedLocalCachesAndMemory()
        isLeftDrawerOpen = false
        isRightDrawerOpen = false
        isSettingsPresented = false
        isSearchPresented = false
        isToolsHubPresented = false
        isContextSheetPresented = false
        isContextUsagePresented = false
        isCapabilitySheetPresented = false
        isModelPickerPresented = false
        isDevicesSheetPresented = false
        isDiagnosticsSheetPresented = false
        isNewProjectSheetPresented = false
        editingProject = nil
        expandedWidget = nil
        previewFile = nil
        previewImage = nil
        topics = []
        projects = []
        projectTopicsMap = [:]
        workingDirsByProject = [:]
        devices = []
        deviceRunningCounts = [:]
        connectors = []
        agents = []
        models = []
        modelsError = nil
        isLoadingModels = false
        messagesError = nil
        messagesErrorByTopic = [:]
        lastSyncError = nil
        activeAgentId = ""
        activeTopicId = nil
        activeDraftKey = nil
        selectedDeviceId = nil
        selectedProjectId = nil
        messagesByTopic = [:]
        rootBranchIndexByTopic = [:]
        pendingBranchParentIds = [:]
        messageLRUOrder = []
        liveRuns = [:]
        pendingInterventions = [:]
        cancelledDraftKeys = []
        namingTopicIds = []
        composerText = ""
        pendingAttachments = []
        editingMessage = nil
        editingMessageId = nil
        editingText = ""
        isSavingEdit = false
        editError = nil
        isVisualModeEnabled = false
        isReasoningSliderPresented = false
        isSuppressingEdgeSwipe = false
        oneShotToolHints = []
        cachedUser = nil
        hasCachedSession = false
        isOffline = false
        isConnectionWarmed = false
        authPhase = .signedOut
    }

    func handleUnauthorized(_ error: Error) {
        guard !isUnauthorizedHalted else { return }
        isUnauthorizedHalted = true
        stopConnectionKeepalive()
        stopDevicePolling()
        stopAllLiveRuns()
        confirmedModelEfforts = [:]
        let hub = gatewayHub
        Task { await hub.disconnectAll() }
        clock.pause()
        authPhase = .signedOut
        showToast("登录状态已过期，请重新登录", isError: true)
    }

    func handleScenePhaseChange(_ phase: ScenePhase) {
        isSceneActive = (phase == .active)
        updateClockState()
        if phase == .active {
            if case .connectionError = authPhase {
                Task { await bootstrap() }
            } else if case .signedIn = authPhase, !isUnauthorizedHalted {
                startConnectionKeepalive()
                startDevicePolling()
                Task { [weak self] in
                    guard let self else { return }
                    await self.gatewayHub.nudge(gatewayUrl: self.serverConfig.agentGatewayUrl)
                }
                let activeClients = Array(streamClients.values)
                if !activeClients.isEmpty {
                    Task {
                        for client in activeClients {
                            await client.nudge()
                        }
                    }
                }
                let now = Date()
                if now.timeIntervalSince(lastForegroundRefreshAt) >= 2.0 {
                    lastForegroundRefreshAt = now
                    foregroundRefreshTask?.cancel()
                    foregroundRefreshTask = Task { [weak self] in
                        guard let self else { return }
                        _ = await self.trpc.ensureWarmConnection(maxIdleSeconds: 6.5, timeout: 5.0)
                        guard !Task.isCancelled else { return }
                        await self.refreshDevicesAndStatus()
                        try? await Task.sleep(for: .milliseconds(250))
                        guard !Task.isCancelled else { return }
                        await self.refreshTopicsOnly(silent: true)
                    }
                }
            }
        } else {
            foregroundRefreshTask?.cancel()
            foregroundRefreshTask = nil
            stopConnectionKeepalive()
            stopDevicePolling()
            if phase == .background {
                let hub = gatewayHub
                Task { await hub.disconnectIfIdle() }
            }
        }
    }

    func handleDeepLink(_ url: URL) {
        guard url.scheme?.lowercased() == "lobechamber" else { return }
        let host = url.host?.lowercased() ?? ""
        if host == "new" {
            startNewChat()
        } else if host == "sessions" {
            isLeftDrawerOpen = true
            isRightDrawerOpen = false
        }
    }

    // MARK: - Offline Cache & LRU
    func loadOfflineCache() async {
        guard let db = database else { return }
        if let cachedTopics = try? await db.loadTopics(), !cachedTopics.isEmpty {
            topics = cachedTopics
        }
        if let cachedProjects = try? await db.loadProjects(), !cachedProjects.isEmpty {
            projects = cachedProjects
        }
        if let cachedDevices = try? await db.loadDevices(), !cachedDevices.isEmpty {
            devices = cachedDevices
        }
    }

    func storeMessagesInMemory(_ messages: [ChatMessage], forTopicId topicId: String) {
        messagesByTopic[topicId] = messages
        messagesRevisionByTopic[topicId, default: 0] &+= 1
        messageLRUOrder.removeAll { $0 == topicId }
        messageLRUOrder.append(topicId)
        while messageLRUOrder.count > maxCachedTopics {
            let evicted = messageLRUOrder.removeFirst()
            if evicted != activeTopicId && liveRuns[evicted] == nil {
                messagesByTopic.removeValue(forKey: evicted)
                messagesRevisionByTopic.removeValue(forKey: evicted)
            }
        }
    }

    func persistMessages(_ messages: [ChatMessage], forTopicId topicId: String) {
        guard let db = database else { return }
        Task {
            try? await db.saveMessages(messages, forTopicId: topicId)
        }
    }

    func persistTopics() {
        guard let db = database else { return }
        let snapshot = topics
        Task { try? await db.saveTopics(snapshot) }
    }

    func clearOfflineCache() async {
        if let db = database {
            try? await db.clearAll()
        }
        try? files.clearPreviewCache()
        MarkdownRenderCache.shared.removeAll()
        normalizedTurnsCache = nil
        showToast("已清除本地缓存")
    }

    // MARK: - Data Fetching & Safe Topic Merging
    private func captureResult<T>(_ operation: () async throws -> T) async -> Result<T, Error> {
        do {
            return .success(try await operation())
        } catch {
            return .failure(error)
        }
    }

    private func isUnauthorized(_ error: Error) -> Bool {
        if let apiErr = error as? APIError { return apiErr.isUnauthorized }
        return false
    }

    func ensureAgentGatewayURL() async {
        if let existing = serverConfig.agentGatewayUrl, !existing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return
        }
        do {
            let cfg = try await api.getGlobalConfig()
            serverConfig = cfg
            isConnectionWarmed = true
            if let gw = cfg.agentGatewayUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !gw.isEmpty {
                Task { [weak self] in
                    guard let self else { return }
                    await self.gatewayHub.prewarm(gatewayUrl: gw)
                }
            }
        } catch let err as APIError where err.isUnauthorized {
            handleUnauthorized(err)
        } catch {
            await DiagnosticsLogger.shared.log("config", "Retry getGlobalConfig failed: \(error.localizedDescription)")
        }
    }

    func refreshModels() async {
        guard !isLoadingModels else { return }
        isLoadingModels = true
        modelsError = nil
        defer { isLoadingModels = false }

        do {
            let mp = try await api.getModelsAndProviders()
            if !mp.models.isEmpty || models.isEmpty {
                models = mp.models
            }
            if !mp.defaultProviderId.isEmpty {
                defaultProviderId = mp.defaultProviderId
            }
            modelsError = nil
            lastSyncError = nil
            isConnectionWarmed = true
            isOffline = false
        } catch let err as APIError where err.isUnauthorized {
            handleUnauthorized(err)
            return
        } catch {
            modelsError = error.localizedDescription
            await DiagnosticsLogger.shared.log("models", "Refresh failed: \(error.localizedDescription)")
        }

        if agents.isEmpty {
            _ = await fetchAndApplyAgents()
        }
    }

    @discardableResult
    func fetchAndApplyAgents() async -> Bool {
        let client = api
        async let inboxRes = captureResult { try await client.getBuiltinInboxAgent() }
        async let agentsRes = captureResult { try await client.listAgents() }
        let inboxResult = await inboxRes
        let agentsResult = await agentsRes

        if case .failure(let err) = inboxResult, isUnauthorized(err) {
            handleUnauthorized(err)
            return false
        }
        if case .failure(let err) = agentsResult, isUnauthorized(err) {
            handleUnauthorized(err)
            return false
        }

        let inbox = try? inboxResult.get()
        var fetchedAgents: [AgentItem] = []
        var anySucceeded = false
        if case .success = inboxResult { anySucceeded = true }
        if case .success(let list) = agentsResult {
            fetchedAgents = list
            anySucceeded = true
        }

        if let inbox, !fetchedAgents.contains(where: { $0.id == inbox.id }) {
            fetchedAgents.insert(inbox, at: 0)
        }

        if !fetchedAgents.isEmpty {
            agents = fetchedAgents
            for ag in fetchedAgents {
                if let m = ag.model, !m.isEmpty {
                    confirmedAgentModels[ag.id] = ModelRef(
                        model: m,
                        provider: ag.provider ?? confirmedAgentModels[ag.id]?.provider ?? ""
                    )
                }
            }
            if activeAgentId.isEmpty || !agents.contains(where: { $0.id == activeAgentId }) {
                activeAgentId = inbox?.id
                    ?? agents.first(where: { $0.slug == "inbox" })?.id
                    ?? agents.first?.id
                    ?? ""
            }
            if !activeAgentId.isEmpty,
               let idx = agents.firstIndex(where: { $0.id == activeAgentId }),
               agents[idx].chatConfig == nil {
                let targetId = activeAgentId
                if let full = try? await client.getAgentConfig(agentId: targetId),
                   let curIdx = agents.firstIndex(where: { $0.id == targetId }) {
                    agents[curIdx].systemRole = full.systemRole ?? agents[curIdx].systemRole
                    agents[curIdx].params = full.params ?? agents[curIdx].params
                    agents[curIdx].chatConfig = full.chatConfig ?? agents[curIdx].chatConfig
                    if let fm = full.model, !fm.isEmpty {
                        agents[curIdx].model = fm
                        agents[curIdx].provider = full.provider ?? agents[curIdx].provider
                        confirmedAgentModels[targetId] = ModelRef(
                            model: fm,
                            provider: full.provider ?? agents[curIdx].provider ?? ""
                        )
                    }
                }
            }
            return true
        }

        if !anySucceeded {
            if case .failure(let err) = agentsResult {
                await DiagnosticsLogger.shared.log("agents", "Fetch failed: \(err.localizedDescription)")
            }
        }
        return !agents.isEmpty
    }

    func refreshWorkspaceData(silent: Bool = true) async {
        if !silent { isRefreshing = true }
        lastSyncError = nil
        isLoadingModels = true
        defer {
            isRefreshing = false
            isLoadingModels = false
        }

        let client = api
        var firstCoreError: String?

        // Warm a single HTTP/2 TLS socket before issuing parallel requests so they multiplex cleanly
        var didLoadConfig = false
        if !isConnectionWarmed {
            let warmRes = await captureResult { try await client.getGlobalConfig() }
            switch warmRes {
            case .success(let cfg):
                serverConfig = cfg
                isConnectionWarmed = true
                didLoadConfig = true
            case .failure(let err):
                if isUnauthorized(err) {
                    handleUnauthorized(err)
                    return
                }
                firstCoreError = firstCoreError ?? err.localizedDescription
                await DiagnosticsLogger.shared.log("config", "Warm getGlobalConfig failed: \(err.localizedDescription)")
            }
        } else {
            let cfgRes = await captureResult { try await client.getGlobalConfig() }
            if case .success(let cfg) = cfgRes {
                serverConfig = cfg
                didLoadConfig = true
            } else if case .failure(let err) = cfgRes, isUnauthorized(err) {
                handleUnauthorized(err)
                return
            }
        }

        if didLoadConfig, case .signedIn = authPhase, !isUnauthorizedHalted,
           let gw = serverConfig.agentGatewayUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !gw.isEmpty {
            Task { [weak self] in
                guard let self else { return }
                await self.gatewayHub.prewarm(gatewayUrl: gw)
            }
        }

        async let userRes = captureResult { try await client.getUserState() }
        async let modelsRes = captureResult { try await client.getModelsAndProviders() }
        async let agentsOk = fetchAndApplyAgents()

        let userResult = await userRes
        let modelsResult = await modelsRes
        _ = await agentsOk

        switch userResult {
        case .success(let uState):
            userState = uState
        case .failure(let err):
            if isUnauthorized(err) {
                handleUnauthorized(err)
                return
            }
            await DiagnosticsLogger.shared.log("user", "getUserState failed: \(err.localizedDescription)")
        }

        switch modelsResult {
        case .success(let mp):
            if !mp.models.isEmpty || models.isEmpty {
                models = mp.models
            }
            if !mp.defaultProviderId.isEmpty {
                defaultProviderId = mp.defaultProviderId
            }
            modelsError = nil
        case .failure(let err):
            if isUnauthorized(err) {
                handleUnauthorized(err)
                return
            }
            modelsError = err.localizedDescription
            if models.isEmpty {
                firstCoreError = firstCoreError ?? err.localizedDescription
            }
            await DiagnosticsLogger.shared.log("models", "getModelsAndProviders failed: \(err.localizedDescription)")
        }
        isLoadingModels = false

        // Load devices & working dirs BEFORE topics so offline-device chats never flash
        await refreshDevicesAndStatus()
        await refreshProjectsAndDirs()
        await refreshTopicsOnly(silent: silent)
        await refreshConnectors()
        if case .signedIn = authPhase, !isUnauthorizedHalted,
           let gw = serverConfig.agentGatewayUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !gw.isEmpty {
            Task { [weak self] in
                guard let self else { return }
                await self.gatewayHub.prewarm(gatewayUrl: gw)
            }
        }

        if models.isEmpty && agents.isEmpty, let coreErr = firstCoreError {
            lastSyncError = lastSyncError ?? coreErr
        } else if !models.isEmpty || !agents.isEmpty || !topics.isEmpty {
            isOffline = false
        }
        updateClockState()
    }

    func refreshTopicsOnly(silent: Bool = true) async {
        if isRefreshingTopics && silent { return }
        isRefreshingTopics = true
        defer { isRefreshingTopics = false }
        let client = api
        async let recentRes = captureResult { try await client.getRecentTopics(limit: 50) }
        async let allRes = captureResult { try await client.getTopics(agentId: nil, sortBy: "updatedAt", pageSize: 80) }
        async let statusRes = captureResult { try await client.getTopics(agentId: nil, sortBy: "status", pageSize: 50) }

        let rRecent = await recentRes
        let rAll = await allRes
        let rStatus = await statusRes

        for res in [rRecent, rAll, rStatus] {
            if case .failure(let err) = res, isUnauthorized(err) {
                handleUnauthorized(err)
                return
            }
        }

        var succeededCount = 0
        var recent: [TopicItem] = []
        var all: [TopicItem] = []
        var byStatus: [TopicItem] = []

        if case .success(let list) = rRecent { recent = list; succeededCount += 1 }
        if case .success(let list) = rAll { all = list; succeededCount += 1 }
        if case .success(let list) = rStatus { byStatus = list; succeededCount += 1 }

        if succeededCount == 0 {
            let primaryError: Error? = {
                if case .failure(let e) = rAll { return e }
                if case .failure(let e) = rRecent { return e }
                if case .failure(let e) = rStatus { return e }
                return nil
            }()
            if silent && !topics.isEmpty {
                await DiagnosticsLogger.shared.log("sync", "Silent topic refresh failed, retrying once")
                try? await Task.sleep(for: .milliseconds(600))
                if let retryList = try? await client.getTopics(agentId: nil, sortBy: "updatedAt", pageSize: 80) {
                    all = retryList
                    succeededCount = 1
                }
            }
            if succeededCount == 0 {
                if let err = primaryError {
                    if isUnauthorized(err) {
                        handleUnauthorized(err)
                        return
                    }
                    isOffline = true
                    lastSyncError = err.localizedDescription
                    await DiagnosticsLogger.shared.log("sync", "Topic refresh failed: \(err.localizedDescription)")
                }
                return
            }
        }

        let now = Date()
        for item in recent + byStatus + all {
            if let m = item.model, !m.isEmpty {
                let serverRef = ModelRef(
                    model: m,
                    provider: item.provider ?? confirmedTopicModels[item.id]?.provider ?? ""
                )
                if let guardEntry = protectedTopicModelUntil[item.id], now < guardEntry.until {
                    if guardEntry.ref == serverRef {
                        confirmedTopicModels[item.id] = serverRef
                    }
                } else {
                    confirmedTopicModels[item.id] = serverRef
                }
            }
        }

        let combined = mergeTopicLists(existing: topics, incoming: recent + byStatus + all)
        topics = combined
        isOffline = false
        lastSyncError = nil
        persistTopics()
        reconcileRemoteRunningTopics(combined)
        updateClockState()
    }

    func mergeTopicLists(existing: [TopicItem], incoming: [TopicItem]) -> [TopicItem] {
        let now = Date()
        let existingById = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var merged: [String: TopicItem] = [:]

        for var item in incoming {
            if let prev = merged[item.id] {
                if item.title == nil || item.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true {
                    item.title = prev.title
                }
                if item.projectId == nil { item.projectId = prev.projectId }
                if item.projectWorkingDirectoryId == nil { item.projectWorkingDirectoryId = prev.projectWorkingDirectoryId }
                if item.agentId == nil { item.agentId = prev.agentId }
                if item.model == nil { item.model = prev.model }
                if item.provider == nil { item.provider = prev.provider }
                if item.metadata == nil {
                    item.metadata = prev.metadata
                } else if let prevMeta = prev.metadata {
                    var meta = item.metadata ?? TopicMetadata()
                    if meta.runningOperation == nil { meta.runningOperation = prevMeta.runningOperation }
                    if meta.lastSettledOperationId == nil { meta.lastSettledOperationId = prevMeta.lastSettledOperationId }
                    if meta.deviceId == nil { meta.deviceId = prevMeta.deviceId }
                    if meta.boundDeviceId == nil { meta.boundDeviceId = prevMeta.boundDeviceId }
                    item.metadata = meta
                }
                if let pDate = prev.updatedAt, let iDate = item.updatedAt, pDate > iDate {
                    item.updatedAt = pDate
                }
            }
            if let old = existingById[item.id] {
                if item.projectId == nil { item.projectId = old.projectId }
                if item.agentId == nil { item.agentId = old.agentId }
                if item.model == nil { item.model = old.model }
                if item.provider == nil { item.provider = old.provider }
                if item.metadata?.deviceId == nil, let oldDev = old.metadata?.deviceId {
                    var meta = item.metadata ?? TopicMetadata()
                    meta.deviceId = oldDev
                    item.metadata = meta
                }
                if item.metadata?.boundDeviceId == nil, let oldBound = old.metadata?.boundDeviceId {
                    var meta = item.metadata ?? TopicMetadata()
                    meta.boundDeviceId = oldBound
                    item.metadata = meta
                }
            }
            // Strip already-settled runningOperation metadata so we never re-attach to finished runs
            if let roId = item.metadata?.runningOperation?.operationId,
               !roId.isEmpty,
               settledOperationIds.contains(roId) {
                var meta = item.metadata ?? TopicMetadata()
                meta.runningOperation = nil
                item.metadata = meta
                if item.status == .running || item.status == .waitingForHuman {
                    let prevStatus = existingById[item.id]?.status
                    if prevStatus != .running && prevStatus != .waitingForHuman {
                        item.status = prevStatus ?? .active
                    } else {
                        item.status = .active
                    }
                }
            }
            // Protect recently renamed/auto-named titles from stale refresh overwrite (20s window)
            if let guardEntry = protectedTitleUntil[item.id] {
                if now < guardEntry.until {
                    item.title = guardEntry.title
                } else {
                    protectedTitleUntil.removeValue(forKey: item.id)
                }
            }
            // Protect recently switched model from stale refresh overwrite (25s window)
            if let modelGuard = protectedTopicModelUntil[item.id] {
                if now < modelGuard.until {
                    item.model = modelGuard.ref.model
                    item.provider = modelGuard.ref.provider
                } else {
                    protectedTopicModelUntil.removeValue(forKey: item.id)
                    if selectedModelOverrideByTopic[item.id] == modelGuard.ref {
                        selectedModelOverrideByTopic.removeValue(forKey: item.id)
                    }
                }
            }
            // Protect locally active live runs from being downgraded to stale status
            if let run = liveRuns[item.id], !run.isSettling {
                switch run.status {
                case .connecting, .running:
                    item.status = .running
                case .waitingForHuman:
                    item.status = .waitingForHuman
                case .completed, .error, .interrupted:
                    break
                }
            }
            merged[item.id] = item
        }

        // Retain any optimistic local topic that is actively running or currently selected and not yet echoed back
        for (id, old) in existingById where merged[id] == nil {
            if liveRuns[id] != nil || id == activeTopicId {
                merged[id] = old
            }
        }

        return merged.values.sorted { lhs, rhs in
            let lDate = lhs.updatedAt ?? lhs.createdAt ?? .distantPast
            let rDate = rhs.updatedAt ?? rhs.createdAt ?? .distantPast
            if lDate != rDate { return lDate > rDate }
            return lhs.id < rhs.id
        }
    }

    func refreshProjectsAndDirs() async {
        do {
            let fetched = try await api.listProjects()
            projects = fetched
            if let db = database {
                Task { try? await db.saveProjects(fetched) }
            }
            if let allDirs = try? await api.listProjectWorkingDirectories(projectId: nil) {
                workingDirsByProject = Dictionary(grouping: allDirs, by: \.projectId)
            }
            // Bounded concurrency (max 4 in-flight) instead of sequential 20-project loop
            let projectIds = Array(fetched.prefix(20).map(\.id))
            let client = api
            var fetchedMap: [String: [String]] = [:]
            await withTaskGroup(of: (String, [String]?).self) { group in
                var nextIdx = 0
                let limit = min(4, projectIds.count)
                while nextIdx < limit {
                    let pid = projectIds[nextIdx]
                    nextIdx += 1
                    group.addTask {
                        let list = try? await client.listProjectTopics(projectId: pid)
                        return (pid, list?.map(\.id))
                    }
                }
                while let (pid, topicIds) = await group.next() {
                    if let topicIds {
                        fetchedMap[pid] = topicIds
                    }
                    if nextIdx < projectIds.count {
                        let nextPid = projectIds[nextIdx]
                        nextIdx += 1
                        group.addTask {
                            let list = try? await client.listProjectTopics(projectId: nextPid)
                            return (nextPid, list?.map(\.id))
                        }
                    }
                }
            }
            for (pid, topicIds) in fetchedMap {
                projectTopicsMap[pid] = topicIds
                let ids = Set(topicIds)
                for idx in topics.indices where ids.contains(topics[idx].id) {
                    topics[idx].projectId = pid
                }
            }
            persistTopics()
        } catch let err as APIError where err.isUnauthorized {
            handleUnauthorized(err)
        } catch {
            await DiagnosticsLogger.shared.log("projects", "Failed: \(error.localizedDescription)")
        }
    }

    func refreshDevicesAndStatus() async {
        guard case .signedIn = authPhase, !isUnauthorizedHalted else { return }
        do {
            async let devTask = api.listDevices()
            async let summaryTask = api.getRunningSummary()
            let fetchedDevices = try await devTask
            let uid = currentUser?.id
            let owned = fetchedDevices.filter { d in
                let ownerMatch = (d.userId == nil || uid == nil || d.userId == uid)
                let notSharedWorkspace = (d.scope != "workspace")
                return ownerMatch && notSharedWorkspace
            }
            devices = owned.sorted { a, b in
                if a.online != b.online { return a.online && !b.online }
                return (a.lastSeen ?? .distantPast) > (b.lastSeen ?? .distantPast)
            }
            let onlineIds = Set(devices.filter(\.online).map(\.deviceId))
            if let summaries = try? await summaryTask {
                deviceRunningCounts = Dictionary(
                    uniqueKeysWithValues: summaries.filter { onlineIds.contains($0.deviceId) }.map { ($0.deviceId, $0.count) }
                )
            }
            if let sel = selectedDeviceId, !onlineIds.contains(sel) {
                selectedDeviceId = nil
            }
            if let cur = activeTopic, !isTopicVisible(cur) {
                startNewChat()
            }
            if isRightDrawerOpen && workspaceTargetDevice == nil {
                isRightDrawerOpen = false
            }
            if let db = database {
                let snap = devices
                Task { try? await db.saveDevices(snap) }
            }
        } catch let err as APIError where err.isUnauthorized {
            handleUnauthorized(err)
        } catch {
            await DiagnosticsLogger.shared.log("devices", "Poll failed: \(error.localizedDescription)")
        }
    }

    func refreshConnectors() async {
        do {
            connectors = try await api.listConnectors()
        } catch let err as APIError where err.isUnauthorized {
            handleUnauthorized(err)
        } catch {
            await DiagnosticsLogger.shared.log("connectors", "Failed: \(error.localizedDescription)")
        }
    }

    func startConnectionKeepalive() {
        keepaliveTask?.cancel()
        keepaliveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(8))
                guard !Task.isCancelled, let self, self.isSceneActive else { break }
                if case .signedIn = self.authPhase, !self.isUnauthorizedHalted {
                    if self.trpc.secondsSinceLastActivity >= 7.0 {
                        _ = await self.trpc.probeWarmConnection(timeout: 5.0)
                    }
                    guard !Task.isCancelled, self.isSceneActive else { break }
                    if case .signedIn = self.authPhase, !self.isUnauthorizedHalted,
                       let gw = self.serverConfig.agentGatewayUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !gw.isEmpty {
                        await self.gatewayHub.prewarm(gatewayUrl: gw)
                    }
                }
            }
        }
    }

    func stopConnectionKeepalive() {
        keepaliveTask?.cancel()
        keepaliveTask = nil
    }

    func startDevicePolling() {
        devicePollTask?.cancel()
        devicePollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                guard !Task.isCancelled, let self, self.isSceneActive else { break }
                if case .signedIn = self.authPhase, !self.isUnauthorizedHalted {
                    await self.refreshDevicesAndStatus()
                    await self.pollInterventionsForActiveRuns()
                }
            }
        }
    }

    func stopDevicePolling() {
        devicePollTask?.cancel()
        devicePollTask = nil
    }

    private func restoreActiveTopicIfNeeded() async {
        guard activeTopicId == nil, let first = topics.first(where: { isTopicVisible($0) }) else { return }
        await selectTopic(topicId: first.id, closeDrawers: false)
    }

    // MARK: - Topic & Navigation Actions
    private func clearInlineEditState() {
        editingMessage = nil
        editingMessageId = nil
        editingText = ""
        isSavingEdit = false
        editError = nil
    }

    func startNewChat(projectId: String? = nil, deviceId: String? = nil) {
        // NEVER cancel running tasks when creating a new chat!
        // Always default to cloud and the single default inbox agent.
        if let inboxId = agents.first(where: { $0.slug == "inbox" })?.id {
            activeAgentId = inboxId
        }
        activeTopicId = nil
        activeDraftKey = nil
        clearInlineEditState()
        messagesError = nil
        if let projectId { selectedProjectId = projectId }
        if let deviceId, devices.contains(where: { $0.deviceId == deviceId && $0.online }) {
            selectedDeviceId = deviceId
        } else {
            selectedDeviceId = nil
        }
        isLeftDrawerOpen = false
        hapticSelectionNonce &+= 1
    }

    func continueInCloudFromOfflineTopic() {
        let contextSummary: String
        if let lastAssistant = activeNormalizedTurns.last(where: { $0.role == "assistant" && !$0.content.isEmpty }) {
            let excerpt = String(lastAssistant.content.prefix(400))
            contextSummary = "继续之前的云端讨论（原话题：\(activeTopic?.displayTitle ?? "本地会话")）。上次结论摘要：\n\(excerpt)\n\n"
        } else {
            contextSummary = ""
        }
        selectedDeviceId = nil
        activeTopicId = nil
        activeDraftKey = nil
        clearInlineEditState()
        messagesError = nil
        if !contextSummary.isEmpty {
            composerText = contextSummary
        }
        isRightDrawerOpen = false
        isLeftDrawerOpen = false
        showToast("已切换到云端新对话")
    }

    func selectTopic(topicId: String, closeDrawers: Bool = true) async {
        // NEVER interrupt running tasks when switching topics!
        if closeDrawers {
            isLeftDrawerOpen = false
        }
        clearInlineEditState()
        hapticSelectionNonce &+= 1

        if topicId.hasPrefix("draft-") {
            activeTopicId = nil
            activeDraftKey = topicId
            messagesError = nil
            scrollToBottomNonce &+= 1
            return
        }

        if let topic = topics.first(where: { $0.id == topicId }), !isTopicVisible(topic) {
            showToast("该对话所属设备已离线，暂不可查看")
            return
        }

        activeDraftKey = nil
        activeTopicId = topicId
        messagesError = messagesErrorByTopic[topicId]

        if let topic = topics.first(where: { $0.id == topicId }) {
            if let devId = boundDeviceId(for: topic),
               devices.contains(where: { $0.deviceId == devId && $0.online }) {
                selectedDeviceId = devId
            } else {
                selectedDeviceId = nil
            }
            if topic.status == .unread || topic.status == .completed {
                await markTopicRead(topicId: topicId)
            }
        }

        await loadMessages(forTopicId: topicId)
        scrollToBottomNonce &+= 1

        if let run = liveRuns[topicId], run.status == .waitingForHuman {
            await fetchInterventions(operationId: run.operationId)
        } else if let topic = topics.first(where: { $0.id == topicId }),
                  (topic.status == .running || topic.status == .waitingForHuman),
                  let opId = topic.metadata?.runningOperation?.operationId,
                  !opId.isEmpty,
                  !settledOperationIds.contains(opId),
                  liveRuns[topicId] == nil {
            attachToExistingOperation(topicId: topicId, operationId: opId)
        }
    }

    func loadMessages(forTopicId topicId: String, forceRemote: Bool = false) async {
        if !forceRemote, messagesByTopic[topicId] == nil, let db = database {
            if let cached = try? await db.loadMessages(forTopicId: topicId), !cached.isEmpty {
                storeMessagesInMemory(cached, forTopicId: topicId)
            }
        }
        var agentId = topics.first(where: { $0.id == topicId })?.agentId ?? activeAgentId
        if agentId.isEmpty {
            _ = await fetchAndApplyAgents()
            agentId = topics.first(where: { $0.id == topicId })?.agentId ?? activeAgentId
        }
        guard !agentId.isEmpty else { return }
        if topicId == activeTopicId {
            messagesError = nil
        }
        messagesErrorByTopic.removeValue(forKey: topicId)
        isLoadingMessages = (messagesByTopic[topicId]?.isEmpty ?? true)
        defer { isLoadingMessages = false }

        let seq = (messagesLoadSeq[topicId] ?? 0) &+ 1
        messagesLoadSeq[topicId] = seq

        do {
            var fetched = try await api.getMessages(agentId: agentId, topicId: topicId)
            guard messagesLoadSeq[topicId] == seq else { return }
            if execTasks[topicId] != nil,
               let existing = messagesByTopic[topicId] {
                let localPending = existing.filter { $0.id.hasPrefix("local-") }
                if !localPending.isEmpty {
                    let tailUser = MessageNormalizer.flattenRaw(fetched).last(where: { $0.role == "user" })
                    for localMsg in localPending {
                        let alreadyPersisted = tailUser.map {
                            $0.content == localMsg.content
                                && $0.imageList.count >= localMsg.imageList.count
                                && $0.fileList.count >= localMsg.fileList.count
                        } ?? false
                        if !alreadyPersisted {
                            fetched.append(localMsg)
                        }
                    }
                }
            }
            storeMessagesInMemory(fetched, forTopicId: topicId)
            persistMessages(fetched.filter { !$0.id.hasPrefix("local-") }, forTopicId: topicId)
            isOffline = false
            lastSyncError = nil
            messagesErrorByTopic.removeValue(forKey: topicId)
            if topicId == activeTopicId {
                messagesError = nil
            }
        } catch let err as APIError where err.isUnauthorized {
            guard messagesLoadSeq[topicId] == seq else { return }
            handleUnauthorized(err)
        } catch {
            guard messagesLoadSeq[topicId] == seq else { return }
            messagesErrorByTopic[topicId] = error.localizedDescription
            if topicId == activeTopicId {
                messagesError = error.localizedDescription
            }
            await DiagnosticsLogger.shared.log("messages", "Load failed for \(topicId): \(error.localizedDescription)")
        }
    }

    func markTopicRead(topicId: String) async {
        if let idx = topics.firstIndex(where: { $0.id == topicId }) {
            if topics[idx].status == .unread || topics[idx].status == .completed {
                topics[idx].status = .active
                persistTopics()
            }
        }
        if let run = liveRuns[topicId], run.status == .completed {
            liveRuns.removeValue(forKey: topicId)
        }
        try? await api.markTopicRead(id: topicId)
        updateClockState()
    }

    func toggleFavorite(topicId: String) async {
        guard let idx = topics.firstIndex(where: { $0.id == topicId }) else { return }
        let newValue = !topics[idx].favorite
        topics[idx].favorite = newValue
        persistTopics()
        do {
            try await api.updateTopic(id: topicId, favorite: newValue)
        } catch {
            topics[idx].favorite = !newValue
            showToast("更新置顶状态失败", isError: true)
        }
    }

    func renameTopic(topicId: String, newTitle: String, isManual: Bool = true) async {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let version = (titleVersions[topicId] ?? 0) + 1
        titleVersions[topicId] = version
        protectedTitleUntil[topicId] = (trimmed, Date().addingTimeInterval(20))

        if isManual {
            updateSettings { s in
                if !s.manuallyRenamedTopicIds.contains(topicId) {
                    s.manuallyRenamedTopicIds.append(topicId)
                }
            }
        }

        let previousTitle = topics.first(where: { $0.id == topicId })?.title
        if let idx = topics.firstIndex(where: { $0.id == topicId }) {
            topics[idx].title = trimmed
            persistTopics()
        }

        do {
            try await api.updateTopic(id: topicId, title: trimmed)
            if isManual { hapticSuccessNonce &+= 1 }
        } catch {
            if titleVersions[topicId] == version, let idx = topics.firstIndex(where: { $0.id == topicId }) {
                topics[idx].title = previousTitle
            }
            if isManual { showToast("重命名失败：\(error.localizedDescription)", isError: true) }
        }
    }

    func aiRenameTopic(topicId: String) async {
        func firstUserPrompt(in raw: [ChatMessage]) -> String? {
            let flat = MessageNormalizer.flattenRaw(raw)
            return flat.first(where: { $0.role == "user" && !TopicNaming.isGreetingOrFiller($0.content) })?.content
                ?? flat.first(where: { $0.role == "user" })?.content
        }
        var userPrompt: String?
        if let msgs = messagesByTopic[topicId] {
            userPrompt = firstUserPrompt(in: msgs)
        }
        if userPrompt == nil {
            await loadMessages(forTopicId: topicId)
            if let msgs = messagesByTopic[topicId] {
                userPrompt = firstUserPrompt(in: msgs)
            }
        }
        guard let prompt = userPrompt, !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            showToast("暂无可用于命名的用户消息", isError: true)
            return
        }
        await triggerImmediateTopicNaming(topicId: topicId, prompt: prompt, force: true)
    }

    func deleteTopic(topicId: String) async {
        if let run = liveRuns[topicId], (run.status == .running || run.status == .connecting || run.status == .waitingForHuman) {
            await stopRun(key: topicId)
        }
        if topicId.hasPrefix("draft-") {
            liveRuns.removeValue(forKey: topicId)
            if activeDraftKey == topicId { activeDraftKey = nil }
            return
        }
        let backup = topics
        topics.removeAll { $0.id == topicId }
        if activeTopicId == topicId { activeTopicId = nil }
        messagesByTopic.removeValue(forKey: topicId)
        if let db = database { Task { try? await db.deleteTopic(id: topicId) } }

        do {
            try await api.removeTopic(id: topicId)
            hapticSuccessNonce &+= 1
        } catch {
            topics = backup
            showToast("删除对话失败", isError: true)
        }
    }

    func assignTopic(_ topicId: String, toProject projectId: String) async {
        do {
            let dirId = workingDirsByProject[projectId]?.first?.id
            try await api.associateTopic(projectId: projectId, topicId: topicId, directoryId: dirId)
            if let idx = topics.firstIndex(where: { $0.id == topicId }) {
                topics[idx].projectId = projectId
                topics[idx].projectWorkingDirectoryId = dirId
            }
            for key in projectTopicsMap.keys {
                projectTopicsMap[key]?.removeAll { $0 == topicId }
            }
            var list = projectTopicsMap[projectId] ?? []
            if !list.contains(topicId) { list.append(topicId) }
            projectTopicsMap[projectId] = list
            persistTopics()
            hapticSuccessNonce &+= 1
            showToast("已移动到项目")
        } catch {
            showToast("关联项目失败：\(error.localizedDescription)", isError: true)
        }
    }

    func syncAgentModelAndEffort(
        agentId: String,
        modelId: String?,
        providerId: String?,
        effort: ReasoningEffort,
        updateModel: Bool
    ) async throws {
        guard !agentId.isEmpty else { return }
        var ag = agents.first(where: { $0.id == agentId })
        if ag == nil || ag?.chatConfig == nil {
            if let full = try? await api.getAgentConfig(agentId: agentId) {
                if let idx = agents.firstIndex(where: { $0.id == agentId }) {
                    agents[idx].systemRole = full.systemRole ?? agents[idx].systemRole
                    agents[idx].params = full.params ?? agents[idx].params
                    agents[idx].chatConfig = full.chatConfig ?? agents[idx].chatConfig
                    ag = agents[idx]
                } else {
                    ag = full
                }
            }
        }
        let targetModel = modelId.flatMap { mid in models.first(where: { $0.id == mid }) } ?? activeModel
        let supportsEffort = targetModel?.isDirectFlagship ?? false
        let normalizedEff: ReasoningEffort = supportsEffort ? effort : .auto

        var curParams: [String: JSONValue] = [:]
        if case .object(let existingParams) = ag?.params {
            curParams = existingParams
        }
        if normalizedEff == .auto {
            curParams.removeValue(forKey: "reasoning_effort")
        } else {
            curParams["reasoning_effort"] = .string(normalizedEff.rawValue)
        }

        var curChatConfig: [String: JSONValue] = [:]
        if case .object(let existingCfg) = ag?.chatConfig {
            curChatConfig = existingCfg
        }
        curChatConfig["enableReasoningEffort"] = .bool(normalizedEff != .auto)

        var patch: [String: JSONValue] = [
            "params": .object(curParams),
            "chatConfig": .object(curChatConfig),
        ]
        if updateModel, let mid = modelId, !mid.isEmpty {
            patch["model"] = .string(mid)
            if let pid = providerId, !pid.isEmpty {
                patch["provider"] = .string(pid)
            }
        }
        try await api.updateAgentConfig(agentId: agentId, value: patch)
        if let idx = agents.firstIndex(where: { $0.id == agentId }) {
            if updateModel, let mid = modelId, !mid.isEmpty {
                agents[idx].model = mid
                if let pid = providerId, !pid.isEmpty {
                    agents[idx].provider = pid
                }
            }
            agents[idx].params = .object(curParams)
            agents[idx].chatConfig = .object(curChatConfig)
        }
        if updateModel, let mid = modelId, !mid.isEmpty {
            confirmedAgentModels[agentId] = ModelRef(model: mid, provider: providerId ?? "")
        }

        let resolvedProviderId: String = {
            if let p = providerId?.trimmingCharacters(in: .whitespacesAndNewlines), !p.isEmpty { return p }
            if let p = targetModel?.providerId, !p.isEmpty { return p }
            if let p = ag?.provider, !p.isEmpty { return p }
            return defaultProviderId
        }()
        if supportsEffort {
            let mid: String = {
                if let m = modelId?.trimmingCharacters(in: .whitespacesAndNewlines), !m.isEmpty { return m }
                return targetModel?.id ?? ""
            }()
            if !mid.isEmpty && !resolvedProviderId.isEmpty {
                if normalizedEff == .auto {
                    try await api.updateAiModel(
                        id: mid,
                        providerId: resolvedProviderId,
                        value: ["settings": .object(["extendParams": .array([])])]
                    )
                } else {
                    try await api.updateAiModelReasoningConfig(
                        id: mid,
                        providerId: resolvedProviderId,
                        value: ["gpt5_6ReasoningEffort": .string(normalizedEff.rawValue)]
                    )
                    try await api.updateAiModel(
                        id: mid,
                        providerId: resolvedProviderId,
                        value: ["settings": .object(["extendParams": .array([.string("gpt5_6ReasoningEffort")])])]
                    )
                }
                confirmedModelEfforts["\(resolvedProviderId)/\(mid)"] = normalizedEff
            }
        }
    }

    func setReasoningEffort(_ effort: ReasoningEffort) async {
        guard let model = activeModel, model.isDirectFlagship else { return }
        let normalized = model.normalizedReasoningEffort(effort.rawValue)
        updateSettings { s in
            s.reasoningEffortByModel[model.id] = normalized.rawValue
        }
        let targetAgentId = activeTopic?.agentId ?? activeAgentId
        if !targetAgentId.isEmpty {
            do {
                try await syncAgentModelAndEffort(
                    agentId: targetAgentId,
                    modelId: model.id,
                    providerId: model.providerId,
                    effort: normalized,
                    updateModel: false
                )
            } catch {
                await DiagnosticsLogger.shared.log("model", "setReasoningEffort sync failed: \(error.localizedDescription)")
            }
        }
        hapticSelectionNonce &+= 1
    }

    func selectModel(_ model: ModelItem) {
        let ref = ModelRef(model: model.id, provider: model.providerId)
        updateSettings { s in
            s.preferredModelId = model.id
            s.preferredProviderId = model.providerId
        }
        let tid = activeTopicId
        let draftKey = activeDraftKey
        if let tid {
            selectedModelOverrideByTopic[tid] = ref
            protectedTopicModelUntil[tid] = (ref, Date().addingTimeInterval(25))
            if let idx = topics.firstIndex(where: { $0.id == tid }) {
                topics[idx].model = model.id
                topics[idx].provider = model.providerId
                persistTopics()
            }
        } else if let draftKey {
            selectedModelOverrideByTopic[draftKey] = ref
        }
        let targetAgentId = activeTopic?.agentId ?? activeAgentId
        let effort = model.normalizedReasoningEffort(settings.reasoningEffortByModel[model.id])
        hapticSelectionNonce &+= 1

        modelSyncVersion &+= 1
        let version = modelSyncVersion
        modelSyncTask?.cancel()
        modelSyncTask = Task { [weak self] in
            guard let self else { return }
            do {
                if let tid, !tid.hasPrefix("draft-") {
                    try await self.api.updateTopicModel(id: tid, model: model.id, provider: model.providerId)
                    guard !Task.isCancelled else { return }
                    self.confirmedTopicModels[tid] = ref
                }
                if !targetAgentId.isEmpty {
                    try await self.syncAgentModelAndEffort(
                        agentId: targetAgentId,
                        modelId: model.id,
                        providerId: model.providerId,
                        effort: effort,
                        updateModel: true
                    )
                }
            } catch is CancellationError {
                return
            } catch let err as APIError where err.isUnauthorized {
                self.handleUnauthorized(err)
            } catch {
                await DiagnosticsLogger.shared.log("model", "Background selectModel sync failed: \(error.localizedDescription)")
                if self.modelSyncVersion == version {
                    self.showToast("模型切换暂未同步到服务器，发送时会自动重试", isError: false)
                }
            }
        }
    }

    func createOrUpdateProject(existingId: String?, name: String, description: String?, identifier: String?) async throws {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDesc = description?.trimmingCharacters(in: .whitespacesAndNewlines)
        let descArg = (trimmedDesc?.isEmpty == false) ? trimmedDesc : nil
        if let existingId {
            let updated = try await api.updateProject(id: existingId, name: trimmedName, description: descArg)
            if let idx = projects.firstIndex(where: { $0.id == existingId }) {
                projects[idx] = updated
            }
        } else {
            let trimmedIdent = identifier?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let identArg = (trimmedIdent?.isEmpty == false) ? trimmedIdent : nil
            let created = try await api.createProject(name: trimmedName, description: descArg, identifier: identArg)
            projects.insert(created, at: 0)
        }
        hapticSuccessNonce &+= 1
    }

    func deleteProject(id: String) async {
        let backup = projects
        projects.removeAll { $0.id == id }
        do {
            try await api.deleteProject(id: id)
            showToast("项目已删除")
        } catch {
            projects = backup
            showToast("删除项目失败：\(error.localizedDescription)", isError: true)
        }
    }

    func exportActiveTopicMarkdown() -> String {
        let title = activeTopic?.displayTitle ?? "LobeChamber 对话"
        var lines: [String] = ["# \(title)", ""]
        for turn in activeNormalizedTurns {
            let speaker = turn.role == "user" ? "User" : (turn.model ?? "Assistant")
            lines.append("## \(speaker)")
            lines.append("")
            lines.append(turn.content)
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    func openWorkspace(for deviceId: String? = nil, tab: WorkspaceTab? = nil) {
        if let deviceId {
            guard let target = devices.first(where: { $0.deviceId == deviceId && $0.online }) else {
                showToast("该设备当前已离线")
                return
            }
            selectedDeviceId = target.deviceId
        } else {
            guard let firstOnline = workspaceTargetDevice ?? devices.first(where: { $0.online }) else {
                showToast("暂无在线设备")
                return
            }
            selectedDeviceId = firstOnline.deviceId
        }
        if let tab { activeWorkspaceTab = tab }
        isLeftDrawerOpen = false
        isRightDrawerOpen = true
        hapticSelectionNonce &+= 1
    }

    func previewAttachment(_ file: MessageFileItem) async {
        guard !loadingPreviewFileIds.contains(file.id) else { return }
        loadingPreviewFileIds.insert(file.id)
        defer { loadingPreviewFileIds.remove(file.id) }
        do {
            let localURL = try await files.downloadForPreview(fileId: file.id, urlString: file.url, suggestedName: file.name)
            let ext = (file.name as NSString).pathExtension.lowercased()
            let mime = (file.fileType ?? "").lowercased()
            if ext == "html" || ext == "htm" || ext == "svg" || mime.contains("text/html") || mime.contains("image/svg") {
                if let text = try? String(contentsOf: localURL, encoding: .utf8), !text.isEmpty {
                    let kind: VisualWidgetKind = (ext == "svg" || mime.contains("image/svg")) ? .svg : .html
                    expandedWidget = ExpandedWidgetPayload(kind: kind, code: text, title: file.name)
                    return
                }
            }
            previewFile = PreviewFilePayload(url: localURL)
        } catch {
            showToast("无法预览文件：\(error.localizedDescription)", isError: true)
        }
    }

    func handleWidgetPrompt(_ prompt: String) {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        expandedWidget = nil
        if isActiveTopicBoundToOfflineDevice || isCurrentChatRunning {
            composerText = trimmed
            showToast("已填入输入框")
            return
        }
        composerText = trimmed
        Task { await sendCurrentComposer() }
    }

    func togglePinnedTool(_ toolId: String) {
        updateSettings { s in
            if let idx = s.pinnedToolIds.firstIndex(of: toolId) {
                s.pinnedToolIds.remove(at: idx)
            } else {
                s.pinnedToolIds.append(toolId)
            }
        }
        hapticSelectionNonce &+= 1
    }

    func syncConnector(_ connectorId: String) async {
        do {
            try await api.syncConnectorTools(id: connectorId)
            await refreshConnectors()
            showToast("工具列表已同步")
        } catch {
            showToast("同步失败：\(error.localizedDescription)", isError: true)
        }
    }

    func requestNotificationPermission() async -> Bool {
        do {
            return try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            return false
        }
    }

    func scheduleLocalNotification(title: String, body: String, topicId: String) {
        guard settings.notifyOnCompletion, !isSceneActive else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["topicId": topicId]
        let request = UNNotificationRequest(
            identifier: "lobechamber-\(topicId)-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }
}
