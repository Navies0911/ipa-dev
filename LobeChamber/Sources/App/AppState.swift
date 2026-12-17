import Foundation
import Observation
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

struct TransformResultPayload: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let content: String
}

struct EditingMessageState: Equatable {
    let messageId: String
    let originalContent: String
    let parentId: String?
}

@MainActor
@Observable
final class AppState {
    // MARK: - Auth & Lifecycle
    var authPhase: AuthPhase = .checking
    var currentServerURL: String = ""
    var isOffline: Bool = false
    var hasCachedSession: Bool = false
    var isSceneActive: Bool = true
    var isRefreshing: Bool = false
    var isLoadingMessages: Bool = false
    var lastSyncError: String?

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
    private var cachedUser: AuthUser?

    // MARK: - Services
    let sessionStore: SessionStore
    let trpc: TRPCClient
    let authService: AuthService
    let api: LobeAPIClient
    let files: FileTransferService
    let database: LocalDatabase?
    let clock: StatusClock

    // MARK: - Domain State
    var serverConfig: ServerConfig = ServerConfig()
    var userState: UserState = UserState()
    var settings: AppSettings
    var models: [ModelItem] = []
    var defaultProviderId: String = ""
    var agents: [AgentItem] = []
    var activeAgentId: String = ""
    var topics: [TopicItem] = []
    var projects: [ProjectItem] = []
    var projectTopicsMap: [String: [String]] = [:]
    var workingDirsByProject: [String: [ProjectWorkingDirectory]] = [:]
    var devices: [DeviceItem] = []
    var deviceRunningCounts: [String: Int] = [:]
    var connectors: [ConnectorItem] = []
    var activeTopicId: String?
    var messagesByTopic: [String: [ChatMessage]] = [:]
    var rootBranchIndexByTopic: [String: Int] = [:]
    var liveRuns: [String: LiveRunState] = [:]
    var pendingInterventions: [String: [PendingIntervention]] = [:]
    var selectedDeviceId: String?
    var selectedProjectId: String?
    var selectedWorkingDirPath: String?

    // MARK: - Composer & Navigation State
    var composerText: String = ""
    var pendingAttachments: [PendingAttachment] = []
    var oneShotToolHints: [String] = []
    var editingMessage: EditingMessageState?
    var highlightedMessageId: String?
    var scrollToBottomNonce: Int = 0
    var activeDraftKey: String?
    var namingTopicIds: Set<String> = []
    var loadingPreviewFileIds: Set<String> = []

    // MARK: - Shell Navigation & Sheets
    var groupMode: SidebarGroupMode
    var isLeftDrawerOpen: Bool = false
    var isRightDrawerOpen: Bool = false
    var activeWorkspaceTab: WorkspaceTab = .status
    var isSearchPresented: Bool = false
    var isSettingsPresented: Bool = false
    var isToolsHubPresented: Bool = false
    var isContextSheetPresented: Bool = false
    var isContextUsagePresented: Bool = false
    var isCapabilitySheetPresented: Bool = false
    var isModelPickerPresented: Bool = false
    var isDevicesSheetPresented: Bool = false
    var isDiagnosticsSheetPresented: Bool = false
    var editingProject: ProjectItem?
    var isNewProjectSheetPresented: Bool = false
    var expandedWidget: ExpandedWidgetPayload?
    var previewFile: PreviewFilePayload?
    var toast: AppToast?
    var hapticSendNonce: Int = 0
    var hapticSuccessNonce: Int = 0
    var hapticErrorNonce: Int = 0
    var hapticSelectionNonce: Int = 0
    var hapticCompleteNonce: Int = 0

    // MARK: - Internal Run Pool & Guards
    var streamClients: [String: GatewayStreamClient] = [:]
    var streamTasks: [String: Task<Void, Never>] = [:]
    var execTasks: [String: Task<Void, Never>] = [:]
    var cancelledDraftKeys: Set<String> = []
    var titleVersions: [String: Int] = [:]
    var protectedTitleUntil: [String: (title: String, until: Date)] = [:]
    private var messageLRUOrder: [String] = []
    private let maxCachedTopics = 50
    private var devicePollTask: Task<Void, Never>?
    private var toastDismissTask: Task<Void, Never>?
    private var isUnauthorizedHalted: Bool = false
    var pendingTransformResult: TransformResultPayload?

    // MARK: - Init
    init() {
        let store = SessionStore()
        let client = TRPCClient(sessionStore: store)
        let apiClient = LobeAPIClient(trpc: client)
        self.sessionStore = store
        self.trpc = client
        self.authService = AuthService(sessionStore: store)
        self.api = apiClient
        self.files = FileTransferService(api: apiClient)
        self.database = try? LocalDatabase.makeDefault()
        self.clock = StatusClock()
        let loadedSettings = AppSettings.load()
        self.settings = loadedSettings
        self.groupMode = loadedSettings.defaultGroupMode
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
        return run.status == .connecting || run.status == .running
    }

    var hasAnyRunningOrAttention: Bool {
        if liveRuns.values.contains(where: { $0.status == .connecting || $0.status == .running || $0.status == .waitingForHuman }) {
            return true
        }
        return topics.contains(where: { $0.status == .running || $0.status == .waitingForHuman })
    }

    var highestBackgroundBadgeBucket: TopicStatusBucket? {
        var best: TopicStatusBucket?
        for topic in topics where topic.id != activeTopicId {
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
            if run.status == .running || run.status == .connecting { best = .running }
        }
        return best
    }

    var activeModel: ModelItem? {
        let modelId = activeTopic?.model ?? settings.preferredModelId ?? activeAgent?.model
        let providerId = activeTopic?.provider ?? settings.preferredProviderId ?? activeAgent?.provider
        let chatModels = models.filter { $0.enabled && $0.type == "chat" }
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

    var activeMessages: [ChatMessage] {
        guard let tid = activeTopicId else { return [] }
        return messagesByTopic[tid] ?? []
    }

    var activeNormalizedTurns: [NormalizedTurn] {
        guard let tid = activeTopicId else { return [] }
        let raw = messagesByTopic[tid] ?? []
        let rootIdx = rootBranchIndexByTopic[tid] ?? 0
        return MessageNormalizer.normalize(raw, rootBranchIndex: rootIdx)
    }

    var activeTopicDevice: DeviceItem? {
        if let did = activeTopic?.metadata?.deviceId ?? activeLiveRun?.deviceId {
            return devices.first(where: { $0.deviceId == did })
        }
        if activeTopicId == nil, let did = selectedDeviceId {
            return devices.first(where: { $0.deviceId == did })
        }
        return nil
    }

    var workspaceTargetDevice: DeviceItem? {
        if let did = selectedDeviceId, let d = devices.first(where: { $0.deviceId == did }) {
            return d
        }
        if let topicDevice = activeTopicDevice {
            return topicDevice
        }
        return devices.first(where: { $0.online }) ?? devices.first
    }

    var isActiveTopicBoundToOfflineDevice: Bool {
        guard let did = activeTopic?.metadata?.deviceId, !did.isEmpty else { return false }
        guard let device = devices.first(where: { $0.deviceId == did }) else { return true }
        return !device.online
    }

    var activeInterventions: [PendingIntervention] {
        guard let opId = activeLiveRun?.operationId ?? activeTopic?.metadata?.runningOperation?.operationId,
              !opId.isEmpty else { return [] }
        return pendingInterventions[opId] ?? []
    }

    var activeContextUsageProgress: Double {
        let total = activeTopic?.totalTokens
            ?? activeMessages.compactMap(\.usage?.totalTokens).reduce(0, +)
        let window = activeModel?.contextWindowTokens ?? 128_000
        guard window > 0, total > 0 else { return 0 }
        return min(1.0, Double(total) / Double(window))
    }

    var activeTotalTokens: Int {
        activeTopic?.totalTokens ?? activeMessages.compactMap(\.usage?.totalTokens).reduce(0, +)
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
                    metadata: TopicMetadata(deviceId: run.deviceId)
                ),
                at: 0
            )
        }
        return result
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
    func bootstrap() async {
        authPhase = .checking
        isUnauthorizedHalted = false
        guard let saved = await sessionStore.load(), !saved.serverURL.isEmpty else {
            hasCachedSession = false
            authPhase = .signedOut
            return
        }
        currentServerURL = saved.serverURL
        cachedUser = saved.user
        hasCachedSession = true

        await loadOfflineCache()

        do {
            if let user = try await authService.getSession() {
                cachedUser = user
                isOffline = false
                authPhase = .signedIn(user)
                await DiagnosticsLogger.shared.log("auth", "Session verified")
                startDevicePolling()
                await refreshWorkspaceData(silent: false)
                await restoreActiveTopicIfNeeded()
            } else {
                authPhase = .signedOut
                hasCachedSession = false
            }
        } catch let error as APIError where error.isUnauthorized {
            authPhase = .signedOut
            hasCachedSession = false
            stopDevicePolling()
        } catch {
            await DiagnosticsLogger.shared.log("auth", "Bootstrap network error: \(error.localizedDescription)")
            if let user = saved.user, !topics.isEmpty {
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
        currentServerURL = serverURL
        cachedUser = user
        hasCachedSession = true
        isOffline = false
        isUnauthorizedHalted = false
        authPhase = .signedIn(user)
        await DiagnosticsLogger.shared.log("auth", "Signed in successfully")
        startDevicePolling()
        await refreshWorkspaceData(silent: false)
    }

    func signOut(clearLocalCache: Bool = false) async {
        stopDevicePolling()
        stopAllLiveRuns()
        clock.pause()
        await authService.signOut()
        if clearLocalCache, let db = database {
            try? await db.clearAll()
        }
        isLeftDrawerOpen = false
        isRightDrawerOpen = false
        isSettingsPresented = false
        isSearchPresented = false
        isToolsHubPresented = false
        isContextSheetPresented = false
        isDevicesSheetPresented = false
        isDiagnosticsSheetPresented = false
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
        messagesByTopic = [:]
        messageLRUOrder = []
        liveRuns = [:]
        pendingInterventions = [:]
        cancelledDraftKeys = []
        namingTopicIds = []
        composerText = ""
        pendingAttachments = []
        editingMessage = nil
        oneShotToolHints = []
        cachedUser = nil
        hasCachedSession = false
        isOffline = false
        authPhase = .signedOut
    }

    func handleUnauthorized(_ error: Error) {
        guard !isUnauthorizedHalted else { return }
        isUnauthorizedHalted = true
        stopDevicePolling()
        stopAllLiveRuns()
        clock.pause()
        authPhase = .signedOut
        showToast("登录状态已过期，请重新登录", isError: true)
    }

    func handleScenePhaseChange(_ phase: ScenePhase) {
        isSceneActive = (phase == .active)
        updateClockState()
        if phase == .active {
            if case .signedIn = authPhase, !isUnauthorizedHalted {
                startDevicePolling()
                Task { await refreshDevicesAndStatus() }
                Task { await refreshTopicsOnly() }
            }
        } else {
            stopDevicePolling()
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
        messageLRUOrder.removeAll { $0 == topicId }
        messageLRUOrder.append(topicId)
        while messageLRUOrder.count > maxCachedTopics {
            let evicted = messageLRUOrder.removeFirst()
            if evicted != activeTopicId && liveRuns[evicted] == nil {
                messagesByTopic.removeValue(forKey: evicted)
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
        showToast("已清除本地缓存")
    }

    // MARK: - Data Fetching & Safe Topic Merging
    func refreshWorkspaceData(silent: Bool = true) async {
        if !silent { isRefreshing = true }
        defer { isRefreshing = false }

        async let configTask = api.getGlobalConfig()
        async let userTask = api.getUserState()
        async let modelsTask = api.getModelsAndProviders()
        async let inboxTask = api.getBuiltinInboxAgent()
        async let agentsTask = api.listAgents()

        if let cfg = try? await configTask { serverConfig = cfg }
        if let uState = try? await userTask { userState = uState }
        if let mp = try? await modelsTask {
            models = mp.models
            defaultProviderId = mp.defaultProviderId
        }

        let inbox = try? await inboxTask
        var fetchedAgents = (try? await agentsTask) ?? []
        if let inbox, !fetchedAgents.contains(where: { $0.id == inbox.id }) {
            fetchedAgents.insert(inbox, at: 0)
        }
        agents = fetchedAgents
        if activeAgentId.isEmpty {
            activeAgentId = inbox?.id ?? fetchedAgents.first?.id ?? ""
        }

        await refreshTopicsOnly()
        await refreshProjectsAndDirs()
        await refreshDevicesAndStatus()
        await refreshConnectors()

        if lastSyncError == nil { isOffline = false }
        updateClockState()
    }

    func refreshTopicsOnly() async {
        do {
            async let recentTask = api.getRecentTopics(limit: 50)
            async let allTask = api.getTopics(agentId: nil, sortBy: "updatedAt", pageSize: 80)
            async let statusTask = api.getTopics(agentId: nil, sortBy: "status", pageSize: 50)

            let recent = (try? await recentTask) ?? []
            let all = try await allTask
            let byStatus = (try? await statusTask) ?? []

            let combined = mergeTopicLists(existing: topics, incoming: recent + all + byStatus)
            topics = combined
            isOffline = false
            persistTopics()
            reconcileRemoteRunningTopics(combined)
            updateClockState()
        } catch let err as APIError where err.isUnauthorized {
            handleUnauthorized(err)
        } catch {
            isOffline = true
            lastSyncError = error.localizedDescription
            await DiagnosticsLogger.shared.log("sync", "Topic refresh failed: \(error.localizedDescription)")
        }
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
                if item.metadata == nil { item.metadata = prev.metadata }
                if let pDate = prev.updatedAt, let iDate = item.updatedAt, pDate > iDate {
                    item.updatedAt = pDate
                }
            }
            if let old = existingById[item.id] {
                if item.projectId == nil { item.projectId = old.projectId }
                if item.agentId == nil { item.agentId = old.agentId }
                if item.metadata?.deviceId == nil, let oldDev = old.metadata?.deviceId {
                    var meta = item.metadata ?? TopicMetadata()
                    meta.deviceId = oldDev
                    item.metadata = meta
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
            // Protect locally active live runs from being downgraded to stale status
            if let run = liveRuns[item.id] {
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
            for project in fetched.prefix(20) {
                if let pTopics = try? await api.listProjectTopics(projectId: project.id) {
                    projectTopicsMap[project.id] = pTopics.map(\.id)
                    let ids = Set(pTopics.map(\.id))
                    for idx in topics.indices where ids.contains(topics[idx].id) {
                        topics[idx].projectId = project.id
                    }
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
            devices = fetchedDevices.sorted { a, b in
                if a.online != b.online { return a.online && !b.online }
                return (a.lastSeen ?? .distantPast) > (b.lastSeen ?? .distantPast)
            }
            if let summaries = try? await summaryTask {
                deviceRunningCounts = Dictionary(uniqueKeysWithValues: summaries.map { ($0.deviceId, $0.count) })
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
        guard activeTopicId == nil, let first = topics.first else { return }
        await selectTopic(topicId: first.id, closeDrawers: false)
    }

    // MARK: - Topic & Navigation Actions
    func startNewChat(projectId: String? = nil, deviceId: String? = nil) {
        // NEVER cancel running tasks when creating a new chat!
        activeTopicId = nil
        activeDraftKey = nil
        editingMessage = nil
        if let projectId { selectedProjectId = projectId }
        if let deviceId { selectedDeviceId = deviceId }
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
        editingMessage = nil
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
        editingMessage = nil
        hapticSelectionNonce &+= 1

        if topicId.hasPrefix("draft-") {
            activeTopicId = nil
            activeDraftKey = topicId
            scrollToBottomNonce &+= 1
            return
        }

        activeDraftKey = nil
        activeTopicId = topicId

        if let topic = topics.first(where: { $0.id == topicId }) {
            if let devId = topic.metadata?.deviceId {
                selectedDeviceId = devId
            }
            if topic.status == .unread || topic.status == .completed {
                await markTopicRead(topicId: topicId)
            }
        }

        await loadMessages(forTopicId: topicId)
        scrollToBottomNonce &+= 1

        if let run = liveRuns[topicId], run.status == .waitingForHuman {
            await fetchInterventions(operationId: run.operationId)
        } else if let opId = topics.first(where: { $0.id == topicId })?.metadata?.runningOperation?.operationId,
                  !opId.isEmpty, liveRuns[topicId] == nil {
            attachToExistingOperation(topicId: topicId, operationId: opId)
        }
    }

    func loadMessages(forTopicId topicId: String, forceRemote: Bool = false) async {
        if !forceRemote, messagesByTopic[topicId] == nil, let db = database {
            if let cached = try? await db.loadMessages(forTopicId: topicId), !cached.isEmpty {
                storeMessagesInMemory(cached, forTopicId: topicId)
            }
        }
        guard !isOffline || forceRemote else { return }
        let agentId = topics.first(where: { $0.id == topicId })?.agentId ?? activeAgentId
        guard !agentId.isEmpty else { return }
        isLoadingMessages = (messagesByTopic[topicId]?.isEmpty ?? true)
        defer { isLoadingMessages = false }

        do {
            let fetched = try await api.getMessages(agentId: agentId, topicId: topicId)
            storeMessagesInMemory(fetched, forTopicId: topicId)
            persistMessages(fetched, forTopicId: topicId)
        } catch let err as APIError where err.isUnauthorized {
            handleUnauthorized(err)
        } catch {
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
        var userPrompt: String?
        if let msgs = messagesByTopic[topicId] {
            userPrompt = msgs.first(where: { $0.role == "user" && !TopicNaming.isGreetingOrFiller($0.content) })?.content
                ?? msgs.first(where: { $0.role == "user" })?.content
        }
        if userPrompt == nil {
            await loadMessages(forTopicId: topicId)
            userPrompt = messagesByTopic[topicId]?.first(where: { $0.role == "user" && !TopicNaming.isGreetingOrFiller($0.content) })?.content
                ?? messagesByTopic[topicId]?.first(where: { $0.role == "user" })?.content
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

    func selectModel(_ model: ModelItem) async {
        updateSettings { s in
            s.preferredModelId = model.id
            s.preferredProviderId = model.providerId
        }
        if let tid = activeTopicId, let idx = topics.firstIndex(where: { $0.id == tid }) {
            topics[idx].model = model.id
            topics[idx].provider = model.providerId
            persistTopics()
            try? await api.updateTopicModel(id: tid, model: model.id, provider: model.providerId)
        }
        hapticSelectionNonce &+= 1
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
        if let deviceId { selectedDeviceId = deviceId }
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
            previewFile = PreviewFilePayload(url: localURL)
        } catch {
            showToast("无法预览文件：\(error.localizedDescription)", isError: true)
        }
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
