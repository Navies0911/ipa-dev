import Foundation

struct ExecAgentRequest: Sendable {
    var agentId: String
    var prompt: String
    var topicId: String?
    var title: String?
    var projectId: String?
    var projectWorkingDirectoryId: String?
    var deviceId: String?
    var requireDevice: Bool
    var fileIds: [String]
    var selectedToolIds: [String]
    var parentMessageId: String?
    var steer: Bool
    var approvalMode: String

    init(
        agentId: String,
        prompt: String,
        topicId: String? = nil,
        title: String? = nil,
        projectId: String? = nil,
        projectWorkingDirectoryId: String? = nil,
        deviceId: String? = nil,
        requireDevice: Bool = false,
        fileIds: [String] = [],
        selectedToolIds: [String] = [],
        parentMessageId: String? = nil,
        steer: Bool = false,
        approvalMode: String = "auto-run"
    ) {
        self.agentId = agentId
        self.prompt = prompt
        self.topicId = topicId
        self.title = title
        self.projectId = projectId
        self.projectWorkingDirectoryId = projectWorkingDirectoryId
        self.deviceId = deviceId
        self.requireDevice = requireDevice
        self.fileIds = fileIds
        self.selectedToolIds = selectedToolIds
        self.parentMessageId = parentMessageId
        self.steer = steer
        self.approvalMode = approvalMode
    }
}

struct ExecAgentResponse: Codable, Hashable, Sendable {
    var operationId: String
    var topicId: String
    var assistantMessageId: String?
    var userMessageId: String?
    var token: String?
    var status: String?
    var error: String?

    init(
        operationId: String,
        topicId: String,
        assistantMessageId: String? = nil,
        userMessageId: String? = nil,
        token: String? = nil,
        status: String? = nil,
        error: String? = nil
    ) {
        self.operationId = operationId
        self.topicId = topicId
        self.assistantMessageId = assistantMessageId
        self.userMessageId = userMessageId
        self.token = token
        self.status = status
        self.error = error
    }

    private enum CodingKeys: String, CodingKey {
        case operationId, topicId, assistantMessageId, userMessageId, token, status, error
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.operationId = try container.decodeIfPresent(String.self, forKey: .operationId) ?? ""
        self.topicId = try container.decodeIfPresent(String.self, forKey: .topicId) ?? ""
        self.assistantMessageId = try container.decodeIfPresent(String.self, forKey: .assistantMessageId)
        self.userMessageId = try container.decodeIfPresent(String.self, forKey: .userMessageId)
        self.token = try container.decodeIfPresent(String.self, forKey: .token)
        self.status = try container.decodeIfPresent(String.self, forKey: .status)
        if let errStr = try? container.decodeIfPresent(String.self, forKey: .error) {
            self.error = errStr
        } else if let errVal = try? container.decodeIfPresent(JSONValue.self, forKey: .error), errVal != .null {
            self.error = errVal["message"]?.stringValue ?? errVal.jsonString()
        } else {
            self.error = nil
        }
    }
}

struct OperationStatusResponse: Codable, Hashable, Sendable {
    var operationId: String?
    var isCompleted: Bool
    var hasError: Bool
    var isActive: Bool
    var needsHumanInput: Bool
    var stateStatus: String?
    var stepCount: Int?
    var errorMessage: String?

    init(
        operationId: String? = nil,
        isCompleted: Bool = false,
        hasError: Bool = false,
        isActive: Bool = false,
        needsHumanInput: Bool = false,
        stateStatus: String? = nil,
        stepCount: Int? = nil,
        errorMessage: String? = nil
    ) {
        self.operationId = operationId
        self.isCompleted = isCompleted
        self.hasError = hasError
        self.isActive = isActive
        self.needsHumanInput = needsHumanInput
        self.stateStatus = stateStatus
        self.stepCount = stepCount
        self.errorMessage = errorMessage
    }

    private enum CodingKeys: String, CodingKey {
        case operationId, isCompleted, hasError, isActive, needsHumanInput
        case currentState, status, stepCount, currentStep, error, stateStatus, errorMessage
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.operationId = try container.decodeIfPresent(String.self, forKey: .operationId)
        self.isCompleted = try container.decodeIfPresent(Bool.self, forKey: .isCompleted) ?? false
        self.hasError = try container.decodeIfPresent(Bool.self, forKey: .hasError) ?? false
        self.isActive = try container.decodeIfPresent(Bool.self, forKey: .isActive) ?? false
        self.needsHumanInput = try container.decodeIfPresent(Bool.self, forKey: .needsHumanInput) ?? false

        let currentState = try? container.decodeIfPresent(JSONValue.self, forKey: .currentState)
        self.stateStatus = currentState?["status"]?.stringValue
            ?? (try? container.decodeIfPresent(String.self, forKey: .stateStatus))
            ?? (try? container.decodeIfPresent(String.self, forKey: .status))
        self.stepCount = currentState?["stepCount"]?.intValue
            ?? (try? container.decodeIfPresent(Int.self, forKey: .stepCount))
            ?? (try? container.decodeIfPresent(Int.self, forKey: .currentStep))

        if let flatErr = try? container.decodeIfPresent(String.self, forKey: .errorMessage), !flatErr.isEmpty {
            self.errorMessage = flatErr
        } else if let stateErr = currentState?["error"], stateErr != .null {
            self.errorMessage = GatewayStreamParser.extractErrorMessage(stateErr)
        } else if let topErr = try? container.decodeIfPresent(JSONValue.self, forKey: .error), topErr != .null {
            self.errorMessage = GatewayStreamParser.extractErrorMessage(topErr)
        } else {
            self.errorMessage = nil
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(operationId, forKey: .operationId)
        try container.encode(isCompleted, forKey: .isCompleted)
        try container.encode(hasError, forKey: .hasError)
        try container.encode(isActive, forKey: .isActive)
        try container.encode(needsHumanInput, forKey: .needsHumanInput)
        try container.encodeIfPresent(stateStatus, forKey: .stateStatus)
        try container.encodeIfPresent(stepCount, forKey: .stepCount)
        try container.encodeIfPresent(errorMessage, forKey: .errorMessage)
    }
}

enum QuickTransformMode: String, Sendable, CaseIterable {
    case summarize, translateZh, translateEn, actionItems

    var label: String {
        switch self {
        case .summarize: return "速读摘要"
        case .translateZh: return "译为中文"
        case .translateEn: return "译为英文"
        case .actionItems: return "提取待办"
        }
    }
}

private final class InterventionRawCache: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: [JSONValue]] = [:]

    func set(_ items: [JSONValue], for operationId: String) {
        lock.lock()
        storage[operationId] = items
        if storage.count > 40 {
            let overflow = storage.count - 40
            for key in storage.keys.prefix(overflow) {
                storage.removeValue(forKey: key)
            }
        }
        lock.unlock()
    }

    func get(for operationId: String) -> [JSONValue]? {
        lock.lock()
        let val = storage[operationId]
        lock.unlock()
        return val
    }

    func clear(for operationId: String) {
        lock.lock()
        storage.removeValue(forKey: operationId)
        lock.unlock()
    }
}

final class LobeAPIClient: Sendable {
    let trpc: TRPCClient
    private let interventionCache = InterventionRawCache()

    init(trpc: TRPCClient) {
        self.trpc = trpc
    }

    // MARK: - Config & User

    func getGlobalConfig() async throws -> ServerConfig {
        let raw = try await trpc.queryRaw("config.getGlobalConfig")
        let target = raw["serverConfig"] ?? raw
        if target == .null {
            return ServerConfig()
        }
        return try trpc.decode(target, as: ServerConfig.self, procedure: "config.getGlobalConfig")
    }

    func getUserState() async throws -> UserState {
        let raw = try await trpc.queryRaw("user.getUserState")
        if raw == .null {
            return UserState()
        }
        return try trpc.decode(raw, as: UserState.self, procedure: "user.getUserState")
    }

    func getModelsAndProviders() async throws -> (models: [ModelItem], defaultProviderId: String) {
        let raw = try await trpc.queryRaw(
            "aiProvider.getAiProviderRuntimeState",
            input: .object(["isLogin": .bool(true)])
        )
        let enabledProviders = raw["enabledAiProviders"]?.arrayValue ?? []
        let enabledProviderIds = Set(enabledProviders.compactMap { $0["id"]?.stringValue }.filter { !$0.isEmpty })
        let rawModels = raw["enabledAiModels"]?.arrayValue ?? []

        // Strictly filter enabledAiModels by enabledAiProviders when non-empty so unenabled built-in models are excluded.
        // Fall back to the returned list only when enabledAiProviders itself is empty (matching web behavior).
        let filteredValues: [JSONValue]
        if enabledProviderIds.isEmpty {
            filteredValues = rawModels
        } else {
            filteredValues = rawModels.filter { item in
                guard let pid = item["providerId"]?.stringValue else { return false }
                return enabledProviderIds.contains(pid)
            }
        }

        let models: [ModelItem] = filteredValues.compactMap { item in
            try? trpc.decode(item, as: ModelItem.self, procedure: "aiProvider.getAiProviderRuntimeState")
        }

        let chatModels = models.filter {
            $0.enabled && $0.type == "chat" && !$0.id.lowercased().contains("embedding")
        }
        let defaultProviderId = chatModels.first?.providerId
            ?? enabledProviders.first?["id"]?.stringValue
            ?? ""
        return (models: models, defaultProviderId: defaultProviderId)
    }

    // MARK: - Agents

    func listAgents() async throws -> [AgentItem] {
        let raw = try await trpc.queryRaw(
            "agent.queryAgents",
            input: .object(["includeInbox": .bool(true), "limit": .int(100)])
        )
        let arr = raw.arrayValue ?? raw["items"]?.arrayValue ?? raw["agents"]?.arrayValue ?? []
        return arr.compactMap { try? trpc.decode($0, as: AgentItem.self, procedure: "agent.queryAgents") }
    }

    func getBuiltinInboxAgent() async throws -> AgentItem? {
        do {
            let raw = try await trpc.queryRaw(
                "agent.getBuiltinAgent",
                input: .object(["slug": .string("inbox")])
            )
            if raw == .null { return nil }
            return try trpc.decode(raw, as: AgentItem.self, procedure: "agent.getBuiltinAgent")
        } catch let error as APIError where error.isUnauthorized {
            throw error
        } catch {
            return nil
        }
    }

    func getAgentConfig(agentId: String) async throws -> AgentItem? {
        let raw = try await trpc.queryRaw(
            "agent.getAgentConfigById",
            input: .object(["agentId": .string(agentId)])
        )
        if raw == .null { return nil }
        return try trpc.decode(raw, as: AgentItem.self, procedure: "agent.getAgentConfigById")
    }

    func createAgent(
        title: String,
        description: String,
        systemRole: String,
        model: String,
        provider: String
    ) async throws -> String {
        let raw = try await trpc.mutateRaw(
            "agent.createAgentOnly",
            input: .object([
                "config": .object([
                    "title": .string(title),
                    "description": .string(description),
                    "systemRole": .string(systemRole),
                    "model": .string(model),
                    "provider": .string(provider),
                ]),
            ])
        )
        let unwrapped = raw.unwrappedDataEnvelope()
        guard let id = unwrapped["agentId"]?.stringValue ?? unwrapped["id"]?.stringValue ?? unwrapped.stringValue,
              !id.isEmpty else {
            throw APIError.decodingError("Missing agentId from agent.createAgentOnly")
        }
        return id
    }

    func updateAgentConfig(agentId: String, value: [String: JSONValue]) async throws {
        _ = try await trpc.mutateRaw(
            "agent.updateAgentConfig",
            input: .object([
                "agentId": .string(agentId),
                "replaceWorkingDirDeviceIds": .array([]),
                "value": .object(value),
            ])
        )
    }

    func removeAgent(agentId: String) async throws {
        _ = try await trpc.mutateRaw("agent.removeAgent", input: .object(["agentId": .string(agentId)]))
    }

    // MARK: - Topics

    func getTopics(agentId: String? = nil, sortBy: String? = nil, pageSize: Int = 80) async throws -> [TopicItem] {
        var payload: [String: JSONValue] = [
            "current": .int(0),
            "pageSize": .int(min(100, max(1, pageSize))),
            "excludeTriggers": .array([.string("channel")]),
        ]
        if let agentId, !agentId.isEmpty {
            payload["agentId"] = .string(agentId)
        }
        if let sortBy, !sortBy.isEmpty {
            payload["sortBy"] = .string(sortBy)
        }
        let raw = try await trpc.queryRaw("topic.getTopics", input: .object(payload))
        let arr = raw.arrayValue ?? raw["items"]?.arrayValue ?? []
        return arr.compactMap { try? trpc.decode($0, as: TopicItem.self, procedure: "topic.getTopics") }
    }

    func getRecentTopics(limit: Int = 50) async throws -> [TopicItem] {
        let clamped = min(50, max(1, limit))
        let raw = try await trpc.queryRaw("topic.recentTopics", input: .object(["limit": .int(clamped)]))
        let arr = raw.arrayValue ?? raw["items"]?.arrayValue ?? []
        return arr.compactMap { try? trpc.decode($0, as: TopicItem.self, procedure: "topic.recentTopics") }
    }

    func searchTopics(keywords: String, agentId: String? = nil) async throws -> [TopicItem] {
        let q = keywords.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        var payload: [String: JSONValue] = ["keywords": .string(q)]
        if let agentId, !agentId.isEmpty {
            payload["agentId"] = .string(agentId)
        }
        let raw = try await trpc.queryRaw("topic.searchTopics", input: .object(payload))
        let arr = raw.arrayValue ?? raw["items"]?.arrayValue ?? []
        return arr.compactMap { try? trpc.decode($0, as: TopicItem.self, procedure: "topic.searchTopics") }
    }

    func createTopic(
        title: String,
        agentId: String?,
        projectId: String? = nil,
        directoryId: String? = nil,
        model: String? = nil,
        provider: String? = nil
    ) async throws -> String {
        var payload: [String: JSONValue] = ["title": .string(title)]
        if let agentId, !agentId.isEmpty { payload["agentId"] = .string(agentId) }
        if let projectId, !projectId.isEmpty { payload["projectId"] = .string(projectId) }
        if let directoryId, !directoryId.isEmpty { payload["projectWorkingDirectoryId"] = .string(directoryId) }
        if let model, !model.isEmpty { payload["model"] = .string(model) }
        if let provider, !provider.isEmpty { payload["provider"] = .string(provider) }

        let raw = try await trpc.mutateRaw("topic.createTopic", input: .object(payload))
        let unwrapped = raw.unwrappedDataEnvelope()
        if case .string(let id) = unwrapped, !id.isEmpty {
            return id
        }
        if let id = unwrapped["id"]?.stringValue ?? unwrapped["topicId"]?.stringValue, !id.isEmpty {
            return id
        }
        throw APIError.decodingError("Missing topic id from topic.createTopic")
    }

    func updateTopic(
        id: String,
        title: String? = nil,
        favorite: Bool? = nil,
        status: ChatTopicStatus? = nil
    ) async throws {
        var value: [String: JSONValue] = [:]
        if let title { value["title"] = .string(title) }
        if let favorite { value["favorite"] = .bool(favorite) }
        if let status { value["status"] = .string(status.rawValue) }
        guard !value.isEmpty else { return }
        _ = try await trpc.mutateRaw(
            "topic.updateTopic",
            input: .object(["id": .string(id), "value": .object(value)])
        )
    }

    func markTopicRead(id: String) async throws {
        _ = try await trpc.mutateRaw("topic.markTopicRead", input: .object(["id": .string(id)]))
    }

    func updateTopicModel(id: String, model: String, provider: String) async throws {
        _ = try await trpc.mutateRaw(
            "topic.updateTopicModel",
            input: .object([
                "id": .string(id),
                "model": .string(model),
                "provider": .string(provider),
            ])
        )
    }

    func removeTopic(id: String, removeFiles: Bool = false) async throws {
        _ = try await trpc.mutateRaw(
            "topic.removeTopic",
            input: .object(["id": .string(id), "removeFiles": .bool(removeFiles)])
        )
    }

    // MARK: - Messages

    func getMessages(agentId: String, topicId: String) async throws -> [ChatMessage] {
        var payload: [String: JSONValue] = [
            "agentId": .string(agentId),
            "type": .string("agent"),
        ]
        if !topicId.isEmpty {
            payload["topicId"] = .string(topicId)
        }
        let raw = try await trpc.queryRaw("message.getMessages", input: .object(payload))
        let arr = raw.arrayValue ?? raw["messages"]?.arrayValue ?? raw["items"]?.arrayValue ?? []
        return arr.compactMap { try? trpc.decode($0, as: ChatMessage.self, procedure: "message.getMessages") }
    }

    func searchMessages(keywords: String, limit: Int = 30) async throws -> [MessageSearchHit] {
        let q = keywords.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        let safeLimit = min(50, max(1, limit))

        do {
            let raw = try await trpc.queryRaw(
                "message.searchByKeyword",
                input: .object([
                    "keywords": .string(q),
                    "limit": .int(safeLimit),
                    "roles": .array([.string("user"), .string("assistant")]),
                ])
            )
            let arr = raw.arrayValue ?? raw["items"]?.arrayValue ?? []
            return arr.compactMap { try? trpc.decode($0, as: MessageSearchHit.self, procedure: "message.searchByKeyword") }
        } catch let error as APIError where error.isUnauthorized {
            throw error
        } catch {
            let raw = try await trpc.queryRaw(
                "message.searchMessages",
                input: .object(["keywords": .string(q)])
            )
            let arr = raw.arrayValue ?? raw["items"]?.arrayValue ?? []
            let decoded = arr.compactMap {
                try? trpc.decode($0, as: MessageSearchHit.self, procedure: "message.searchMessages")
            }
            return Array(decoded.prefix(safeLimit))
        }
    }

    func updateMessage(
        id: String,
        content: String,
        agentId: String,
        topicId: String?,
        clearEditorData: Bool = false
    ) async throws {
        var valueObj: [String: JSONValue] = ["content": .string(content)]
        if clearEditorData {
            valueObj["editorData"] = .null
        }
        var payload: [String: JSONValue] = [
            "id": .string(id),
            "value": .object(valueObj),
            "agentId": .string(agentId),
        ]
        if let topicId, !topicId.isEmpty { payload["topicId"] = .string(topicId) }
        _ = try await trpc.mutateRaw("message.update", input: .object(payload))
    }

    func updateMessageMetadata(
        id: String,
        value: [String: JSONValue],
        agentId: String,
        topicId: String?
    ) async throws {
        var payload: [String: JSONValue] = [
            "id": .string(id),
            "value": .object(value),
            "agentId": .string(agentId),
        ]
        if let topicId, !topicId.isEmpty { payload["topicId"] = .string(topicId) }
        _ = try await trpc.mutateRaw("message.updateMetadata", input: .object(payload))
    }

    func removeMessage(id: String, agentId: String, topicId: String?) async throws {
        var payload: [String: JSONValue] = [
            "id": .string(id),
            "agentId": .string(agentId),
        ]
        if let topicId, !topicId.isEmpty { payload["topicId"] = .string(topicId) }
        _ = try await trpc.mutateRaw("message.removeMessage", input: .object(payload))
    }

    // MARK: - Agent Execution & Gateway

    func execAgent(_ request: ExecAgentRequest) async throws -> ExecAgentResponse {
        var appContext: [String: JSONValue] = [
            "agentId": .string(request.agentId),
            "scope": .string("main"),
        ]
        if let topicId = request.topicId, !topicId.isEmpty {
            appContext["topicId"] = .string(topicId)
        }
        if let projectId = request.projectId, !projectId.isEmpty {
            appContext["projectId"] = .string(projectId)
        }
        if let dirId = request.projectWorkingDirectoryId, !dirId.isEmpty {
            appContext["projectWorkingDirectoryId"] = .string(dirId)
        }

        var basePayload: [String: JSONValue] = [
            "agentId": .string(request.agentId),
            "prompt": .string(request.prompt),
            "appContext": .object(appContext),
            "userInterventionConfig": .object(["approvalMode": .string(request.approvalMode)]),
        ]
        if let title = request.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            basePayload["title"] = .string(String(title.prefix(255)))
        }
        if let deviceId = request.deviceId, !deviceId.isEmpty {
            basePayload["deviceId"] = .string(deviceId)
        }
        if request.requireDevice {
            basePayload["requireDevice"] = .bool(true)
        }
        if !request.fileIds.isEmpty {
            basePayload["fileIds"] = .array(request.fileIds.map(JSONValue.string))
        }
        if !request.selectedToolIds.isEmpty {
            basePayload["selectedToolIds"] = .array(request.selectedToolIds.map(JSONValue.string))
        }
        if let parentMessageId = request.parentMessageId, !parentMessageId.isEmpty {
            basePayload["parentMessageId"] = .string(parentMessageId)
        }
        if request.steer {
            basePayload["steer"] = .bool(true)
        }

        var v2Payload = basePayload
        v2Payload["clientProtocol"] = .int(2)
        v2Payload["streamFeatures"] = .array([.string("file_works"), .string("member_runtime_end")])

        do {
            return try await trpc.mutate("aiAgent.execAgent", input: .object(v2Payload), as: ExecAgentResponse.self)
        } catch let error as APIError where !error.isUnauthorized {
            let msg = error.localizedDescription
            if msg.contains("unrecognized_keys") || msg.contains("clientProtocol") || msg.contains("streamFeatures") {
                return try await trpc.mutate("aiAgent.execAgent", input: .object(basePayload), as: ExecAgentResponse.self)
            }
            throw error
        }
    }

    func interruptTask(operationId: String? = nil, topicId: String? = nil) async throws {
        var payload: [String: JSONValue] = [:]
        if let operationId, !operationId.isEmpty { payload["operationId"] = .string(operationId) }
        if let topicId, !topicId.isEmpty { payload["topicId"] = .string(topicId) }
        guard !payload.isEmpty else { return }
        _ = try await trpc.mutateRaw("aiAgent.interruptTask", input: .object(payload))
    }

    func getOperationStatus(operationId: String) async throws -> OperationStatusResponse? {
        let raw = try await trpc.queryRaw(
            "aiAgent.getOperationStatus",
            input: .object(["operationId": .string(operationId)])
        )
        if raw == .null { return nil }
        return try trpc.decode(raw, as: OperationStatusResponse.self, procedure: "aiAgent.getOperationStatus")
    }

    func getPendingInterventions(operationId: String) async throws -> [PendingIntervention] {
        let raw = try await trpc.queryRaw(
            "aiAgent.getPendingInterventions",
            input: .object(["operationId": .string(operationId)])
        )
        let data = raw.unwrappedDataEnvelope()
        var mergedItems: [JSONValue] = []

        if case .array(let arr) = data {
            mergedItems = arr
        } else if case .object(let dict) = data {
            if case .array(let items)? = dict["items"] {
                var batchMeta = dict
                batchMeta.removeValue(forKey: "items")
                mergedItems = items.map { item in
                    if case .object(let itemDict) = item {
                        var combined = batchMeta
                        for (k, v) in itemDict { combined[k] = v }
                        return .object(combined)
                    }
                    return item
                }
            } else if dict["reviewToken"] != nil
                || dict["id"] != nil
                || dict["approvedToolCall"] != nil
                || dict["toolCalling"] != nil {
                mergedItems = [data]
            }
        }

        interventionCache.set(mergedItems, for: operationId)
        return mergedItems.compactMap {
            try? trpc.decode($0, as: PendingIntervention.self, procedure: "aiAgent.getPendingInterventions")
        }
    }

    /// Resolves a pending intervention using the exact LobeHub 2.3.6 contract:
    /// - `aiAgent.resolveAgentIntervention` (`.strict()` v2 batch schema) when `reviewToken`,
    ///   `expectedBatchVersion`, and `expectedRequestRevisions` are present on the item.
    /// - `aiAgent.processHumanIntervention` otherwise (with `data.approvedToolCall` for approvals).
    func resolveIntervention(
        operationId: String,
        toolCallId: String?,
        approved: Bool,
        responseText: String? = nil
    ) async throws {
        var cached = interventionCache.get(for: operationId) ?? []
        if cached.isEmpty {
            _ = try? await getPendingInterventions(operationId: operationId)
            cached = interventionCache.get(for: operationId) ?? []
        }

        let matched: JSONValue? = {
            if let toolCallId, !toolCallId.isEmpty {
                if let exact = cached.first(where: {
                    $0["toolCallId"]?.stringValue == toolCallId || $0["id"]?.stringValue == toolCallId
                }) {
                    return exact
                }
            }
            return cached.first
        }()

        let (procedure, payload) = Self.buildInterventionResolutionPayload(
            operationId: operationId,
            toolCallId: toolCallId,
            approved: approved,
            responseText: responseText,
            rawItem: matched
        )
        _ = try await trpc.mutateRaw(procedure, input: payload)
        interventionCache.clear(for: operationId)
    }

    static func buildInterventionResolutionPayload(
        operationId: String,
        toolCallId: String?,
        approved: Bool,
        responseText: String?,
        rawItem: JSONValue?
    ) -> (procedure: String, input: JSONValue) {
        if let raw = rawItem,
           let reviewToken = raw["reviewToken"]?.stringValue, !reviewToken.isEmpty,
           let batchVersion = raw["expectedBatchVersion"]?.intValue, batchVersion >= 0,
           let revisions = raw["expectedRequestRevisions"], revisions != .null {
            let itemIds: [String]
            if let arr = raw["itemIds"]?.arrayValue {
                itemIds = arr.compactMap(\.stringValue).filter { !$0.isEmpty }
            } else if let id = raw["id"]?.stringValue, !id.isEmpty {
                itemIds = [id]
            } else if let tcId = toolCallId, !tcId.isEmpty {
                itemIds = [tcId]
            } else {
                itemIds = []
            }

            let actionObj: [String: JSONValue]
            if approved && !itemIds.isEmpty {
                actionObj = [
                    "type": .string("approve_tool"),
                    "itemIds": .array(itemIds.map(JSONValue.string)),
                    "scope": .string("once"),
                ]
            } else if !itemIds.isEmpty {
                var reject: [String: JSONValue] = [
                    "type": .string("reject_continue"),
                    "itemIds": .array(itemIds.map(JSONValue.string)),
                ]
                if let reason = responseText?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty {
                    reject["reason"] = .string(reason)
                }
                actionObj = reject
            } else {
                actionObj = [
                    "type": .string("stop"),
                    "scope": .string("operation"),
                ]
            }

            return (
                procedure: "aiAgent.resolveAgentIntervention",
                input: .object([
                    "reviewToken": .string(reviewToken),
                    "resolutionRequestId": .string(UUID().uuidString.lowercased()),
                    "expectedBatchVersion": .int(batchVersion),
                    "expectedRequestRevisions": revisions,
                    "action": .object(actionObj),
                ])
            )
        }

        // Legacy/direct human intervention endpoint: aiAgent.processHumanIntervention
        let trimmedText = responseText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let action: String
        var dataObj: [String: JSONValue] = [:]

        if approved {
            if let raw = rawItem,
               let approvedCall = raw["approvedToolCall"] ?? raw["toolCalling"],
               approvedCall != .null {
                action = "approve"
                dataObj["approvedToolCall"] = approvedCall
            } else if let tcId = toolCallId ?? rawItem?["toolCallId"]?.stringValue, !tcId.isEmpty {
                action = "approve"
                var callObj: [String: JSONValue] = ["id": .string(tcId)]
                if let identifier = rawItem?["identifier"]?.stringValue { callObj["identifier"] = .string(identifier) }
                if let apiName = rawItem?["apiName"]?.stringValue { callObj["apiName"] = .string(apiName) }
                if let args = rawItem?["arguments"] { callObj["arguments"] = args }
                dataObj["approvedToolCall"] = .object(callObj)
            } else if !trimmedText.isEmpty {
                action = "input"
                dataObj["input"] = .string(trimmedText)
            } else {
                action = "approve"
            }
        } else {
            action = "reject_continue"
        }

        var payload: [String: JSONValue] = [
            "operationId": .string(operationId),
            "action": .string(action),
        ]
        if !dataObj.isEmpty {
            payload["data"] = .object(dataObj)
        }
        if !approved && !trimmedText.isEmpty {
            payload["reason"] = .string(trimmedText)
        }
        if let stepIndex = rawItem?["stepIndex"]?.intValue {
            payload["stepIndex"] = .int(stepIndex)
        }
        if let toolMessageId = rawItem?["toolMessageId"]?.stringValue, !toolMessageId.isEmpty {
            payload["toolMessageId"] = .string(toolMessageId)
        }
        return (procedure: "aiAgent.processHumanIntervention", input: .object(payload))
    }

    func issueGatewayToken(topicId: String? = nil) async throws -> String? {
        do {
            let raw = try await trpc.queryRaw("aiAgent.issueGatewayUserToken")
            if let token = raw["token"]?.stringValue, !token.isEmpty {
                return token
            }
        } catch let error as APIError where error.isUnauthorized {
            throw error
        } catch {
            // Fall through to topic-scoped gateway token
        }

        if let topicId, !topicId.isEmpty {
            do {
                let raw = try await trpc.queryRaw(
                    "aiAgent.refreshGatewayToken",
                    input: .object(["topicId": .string(topicId)])
                )
                if let token = raw["token"]?.stringValue, !token.isEmpty {
                    return token
                }
            } catch let error as APIError where error.isUnauthorized {
                throw error
            } catch {
                return nil
            }
        }
        return nil
    }

    func summarizeTopicTitle(
        prompt: String,
        topicId: String?,
        provider: String,
        model: String
    ) async throws -> String? {
        let cleaned = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned != "...", !provider.isEmpty, !model.isEmpty else {
            return nil
        }
        let snippet = String(cleaned.prefix(600))
        let systemPrompt = "你是会话标题总结助手。请仅根据用户的提问或需求内容，提炼一个简洁、精准、有辨识度的会话标题。要求：与用户使用相同语言（中文 4–16 字，英文 3–7 词），直接概括用户要做什么或问什么，不要回答问题，不要臆造未提及内容，不带引号、书名号、句号、Emoji、序号或任何前缀说明。"
        let messages: [JSONValue] = [
            .object(["role": .string("system"), "content": .string(systemPrompt)]),
            .object(["role": .string("user"), "content": .string(snippet)]),
        ]

        let schema: JSONValue = .object([
            "name": .string("topic_title"),
            "strict": .bool(true),
            "schema": .object([
                "type": .string("object"),
                "properties": .object([
                    "title": .object([
                        "type": .string("string"),
                        "description": .string("A concise, descriptive conversation title without quotes or trailing punctuation"),
                    ]),
                ]),
                "required": .array([.string("title")]),
                "additionalProperties": .bool(false),
            ]),
        ])

        var payload: [String: JSONValue] = [
            "provider": .string(provider),
            "model": .string(model),
            "messages": .array(messages),
            "schema": schema,
        ]
        if let topicId, !topicId.isEmpty {
            payload["metadata"] = .object(["topicId": .string(topicId)])
        }

        do {
            let raw = try await trpc.mutateRaw("aiChat.outputJSON", input: .object(payload))
            let titleRaw = raw["data"]?["title"]?.stringValue ?? raw["title"]?.stringValue ?? ""
            let title = TopicNaming.cleanGeneratedTitle(titleRaw)
            if !title.isEmpty { return title }
        } catch let error as APIError where error.isUnauthorized {
            throw error
        } catch {
            // Fall back to direct fast chat proxy
        }

        do {
            let text = try await callFastChat(
                provider: provider,
                model: model,
                messages: messages,
                temperature: 0.25
            )
            let title = TopicNaming.cleanGeneratedTitle(text)
            return title.isEmpty ? nil : title
        } catch let error as APIError where error.isUnauthorized {
            throw error
        } catch {
            return nil
        }
    }

    func enhancePrompt(_ raw: String, provider: String, model: String) async throws -> String {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "" }
        let systemPrompt = "你是 Prompt 优化专家。请把用户简短或模糊的输入改写为更清晰、结构化、可直接交给 AI 助手高质量执行的指令。保留用户原本的语言和全部意图，不要凭空捏造不存在的事实，也不要输出任何解释说明或引号包装，只直接输出优化后的最终 Prompt 正文。"
        let messages: [JSONValue] = [
            .object(["role": .string("system"), "content": .string(systemPrompt)]),
            .object(["role": .string("user"), "content": .string(cleaned)]),
        ]
        return try await callFastChat(provider: provider, model: model, messages: messages, temperature: 0.35)
    }

    func quickTransform(
        mode: QuickTransformMode,
        content: String,
        provider: String,
        model: String
    ) async throws -> String {
        let systemPrompt: String
        switch mode {
        case .summarize:
            systemPrompt = "请用简洁的中文把以下内容提炼为「核心结论 + 3～5 条要点」（TL;DR），保留关键数据与链接，总长度控制在 220 字以内。"
        case .translateZh:
            systemPrompt = "请将以下内容精准流畅地翻译为自然地道的简体中文，保留原有 Markdown 结构、代码和链接不变。"
        case .translateEn:
            systemPrompt = "Translate the following content into crisp, natural English while preserving all Markdown formatting, code blocks, and links."
        case .actionItems:
            systemPrompt = "请从以下内容中提取可执行待办清单（Action Items），使用 Markdown 复选框 `- [ ]` 格式按优先级排列，直奔主题。"
        }
        let messages: [JSONValue] = [
            .object(["role": .string("system"), "content": .string(systemPrompt)]),
            .object(["role": .string("user"), "content": .string(String(content.prefix(12_000)))]),
        ]
        return try await callFastChat(provider: provider, model: model, messages: messages, temperature: 0.25)
    }

    // MARK: - Projects & Working Directories

    func listProjects() async throws -> [ProjectItem] {
        let raw = try await trpc.queryRaw("project.list", input: .object(["limit": .int(100)]))
        let data = raw.unwrappedDataEnvelope()
        let arr = data.arrayValue ?? data["items"]?.arrayValue ?? []
        return arr.compactMap { try? trpc.decode($0, as: ProjectItem.self, procedure: "project.list") }
    }

    func createProject(name: String, description: String? = nil, identifier: String? = nil) async throws -> ProjectItem {
        var payload: [String: JSONValue] = ["name": .string(name.trimmingCharacters(in: .whitespacesAndNewlines))]
        if let desc = description?.trimmingCharacters(in: .whitespacesAndNewlines), !desc.isEmpty {
            payload["description"] = .string(desc)
        }
        if let ident = identifier?.trimmingCharacters(in: .whitespacesAndNewlines), !ident.isEmpty {
            payload["identifier"] = .string(ident.uppercased())
        }
        let raw = try await trpc.mutateRaw("project.create", input: .object(payload))
        return try trpc.decode(raw.unwrappedDataEnvelope(), as: ProjectItem.self, procedure: "project.create")
    }

    func updateProject(id: String, name: String? = nil, description: String? = nil) async throws -> ProjectItem {
        var payload: [String: JSONValue] = ["id": .string(id)]
        if let name { payload["name"] = .string(name.trimmingCharacters(in: .whitespacesAndNewlines)) }
        if let description { payload["description"] = .string(description) }
        let raw = try await trpc.mutateRaw("project.update", input: .object(payload))
        return try trpc.decode(raw.unwrappedDataEnvelope(), as: ProjectItem.self, procedure: "project.update")
    }

    func updateProjectStatus(id: String, status: ProjectStatus) async throws {
        if status == .completed || status == .reviewing {
            throw APIError.preconditionFailed(
                "Project status '\(status.rawValue)' requires the completion approval workflow."
            )
        }
        _ = try await trpc.mutateRaw(
            "project.updateStatus",
            input: .object(["id": .string(id), "status": .string(status.rawValue)])
        )
    }

    func deleteProject(id: String) async throws {
        _ = try await trpc.mutateRaw("project.delete", input: .object(["id": .string(id)]))
    }

    func listProjectWorkingDirectories(projectId: String? = nil) async throws -> [ProjectWorkingDirectory] {
        let input: JSONValue = projectId.map { .object(["projectId": .string($0)]) } ?? .object([:])
        let raw = try await trpc.queryRaw("projectWorkingDirectory.list", input: input)
        let data = raw.unwrappedDataEnvelope()
        let arr = data.arrayValue ?? data["items"]?.arrayValue ?? []
        return arr.compactMap {
            try? trpc.decode($0, as: ProjectWorkingDirectory.self, procedure: "projectWorkingDirectory.list")
        }
    }

    func listProjectTopics(projectId: String) async throws -> [TopicItem] {
        let raw = try await trpc.queryRaw(
            "projectWorkingDirectory.listProjectTopics",
            input: .object(["projectId": .string(projectId)])
        )
        let data = raw.unwrappedDataEnvelope()
        let arr = data.arrayValue ?? data["items"]?.arrayValue ?? []
        return arr.compactMap {
            try? trpc.decode($0, as: TopicItem.self, procedure: "projectWorkingDirectory.listProjectTopics")
        }
    }

    func associateTopic(projectId: String, topicId: String, directoryId: String? = nil) async throws {
        var payload: [String: JSONValue] = [
            "projectId": .string(projectId),
            "topicId": .string(topicId),
        ]
        if let directoryId, !directoryId.isEmpty {
            payload["directoryId"] = .string(directoryId)
        }
        _ = try await trpc.mutateRaw("projectWorkingDirectory.associateTopic", input: .object(payload))
    }

    // MARK: - Devices (built-in LobeHub 2.3.6 device.*)

    func listDevices() async throws -> [DeviceItem] {
        let raw = try await trpc.queryRaw("device.listDevices")
        let data = raw.unwrappedDataEnvelope()
        let arr = data.arrayValue ?? data["devices"]?.arrayValue ?? data["items"]?.arrayValue ?? []
        return arr.compactMap { try? trpc.decode($0, as: DeviceItem.self, procedure: "device.listDevices") }
    }

    func getRunningSummary() async throws -> [DeviceRunningSummary] {
        let raw = try await trpc.queryRaw("device.getRunningSummary")
        let data = raw.unwrappedDataEnvelope()
        let arr = data.arrayValue ?? []
        return arr.compactMap {
            try? trpc.decode($0, as: DeviceRunningSummary.self, procedure: "device.getRunningSummary")
        }
    }

    func getDeviceActivity(deviceId: String) async throws -> DeviceActivity {
        let raw = try await trpc.queryRaw(
            "device.getDeviceActivity",
            input: .object(["deviceId": .string(deviceId)])
        )
        let data = raw.unwrappedDataEnvelope()
        if data == .null { return DeviceActivity() }
        return try trpc.decode(data, as: DeviceActivity.self, procedure: "device.getDeviceActivity")
    }

    func scanAgents(deviceId: String) async throws -> [String] {
        let raw = try await trpc.queryRaw(
            "device.scanAgents",
            input: .object(["deviceId": .string(deviceId)])
        )
        let data = raw.unwrappedDataEnvelope()
        let agentsVal = data["agents"] ?? data
        if case .object(let dict) = agentsVal {
            return dict.compactMap { key, val -> String? in
                if val["available"]?.boolValue == false || val["installed"]?.boolValue == false {
                    return nil
                }
                return val["name"]?.stringValue ?? val["displayName"]?.stringValue ?? key
            }.sorted()
        }
        if case .array(let arr) = agentsVal {
            return arr.compactMap { $0.stringValue ?? $0["name"]?.stringValue ?? $0["type"]?.stringValue }
        }
        return []
    }

    func gitWorkingTreeStatus(deviceId: String, path: String) async throws -> GitStatusSummary {
        let raw = try await trpc.queryRaw(
            "device.gitWorkingTreeStatus",
            input: .object(["deviceId": .string(deviceId), "path": .string(path)])
        )
        let data = raw.unwrappedDataEnvelope()
        let branch = data["branch"]?.stringValue ?? data["currentBranch"]?.stringValue
        let ahead = data["ahead"]?.intValue ?? 0
        let behind = data["behind"]?.intValue ?? 0

        var files: [GitFileChange] = []
        if let arr = data["files"]?.arrayValue ?? data["entries"]?.arrayValue ?? data["changes"]?.arrayValue {
            files = arr.compactMap { try? trpc.decode($0, as: GitFileChange.self) }
        } else {
            let buckets: [(String, String, Bool)] = [
                ("staged", "M", true),
                ("modified", "M", false),
                ("unstaged", "M", false),
                ("added", "A", true),
                ("created", "A", false),
                ("deleted", "D", false),
                ("untracked", "?", false),
                ("not_added", "?", false),
            ]
            for (key, defaultStatus, staged) in buckets {
                if let arr = data[key]?.arrayValue {
                    for item in arr {
                        if let filePath = item.stringValue, !filePath.isEmpty {
                            files.append(GitFileChange(path: filePath, status: defaultStatus, staged: staged))
                        } else if var parsed = try? trpc.decode(item, as: GitFileChange.self) {
                            parsed.staged = staged || parsed.staged
                            files.append(parsed)
                        }
                    }
                }
            }
        }

        let isClean = data["isClean"]?.boolValue ?? data["clean"]?.boolValue ?? files.isEmpty
        return GitStatusSummary(branch: branch, isClean: isClean, ahead: ahead, behind: behind, files: files)
    }

    func getGitBranchDiff(deviceId: String, path: String, baseRef: String? = nil) async throws -> String {
        var payload: [String: JSONValue] = [
            "deviceId": .string(deviceId),
            "path": .string(path),
        ]
        if let baseRef, !baseRef.isEmpty {
            payload["baseRef"] = .string(baseRef)
        }
        let raw = try await trpc.queryRaw("device.getGitBranchDiff", input: .object(payload))
        return Self.extractDiffText(from: raw)
    }

    func getGitWorkingTreePatches(deviceId: String, path: String) async throws -> String {
        let raw = try await trpc.queryRaw(
            "device.getGitWorkingTreePatches",
            input: .object(["deviceId": .string(deviceId), "path": .string(path)])
        )
        return Self.extractDiffText(from: raw)
    }

    func listProjectDirectory(
        deviceId: String,
        root: String,
        relativePath: String = ""
    ) async throws -> [RemoteDirectoryEntry] {
        let raw = try await trpc.queryRaw(
            "device.listProjectDirectory",
            input: .object([
                "deviceId": .string(deviceId),
                "root": .string(root),
                "relativePath": .string(relativePath),
            ])
        )
        let data = raw.unwrappedDataEnvelope()
        let arr = data.arrayValue ?? data["entries"]?.arrayValue ?? data["items"]?.arrayValue ?? data["files"]?.arrayValue ?? []
        return arr.compactMap {
            try? trpc.decode($0, as: RemoteDirectoryEntry.self, procedure: "device.listProjectDirectory")
        }.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    /// Calls `device.getLocalFilePreview` (required backend preview procedure in LobeHub 2.3.6).
    func readProjectFile(
        deviceId: String,
        path: String,
        workingDirectory: String? = nil
    ) async throws -> RemoteFilePreview {
        var payload: [String: JSONValue] = [
            "deviceId": .string(deviceId),
            "path": .string(path),
        ]
        if let workingDirectory, !workingDirectory.isEmpty {
            payload["workingDirectory"] = .string(workingDirectory)
        }
        let ext = (path as NSString).pathExtension.lowercased()
        if ["png", "jpg", "jpeg", "gif", "webp", "svg", "bmp", "ico"].contains(ext) {
            payload["accept"] = .string("image")
        }

        let raw = try await trpc.queryRaw("device.getLocalFilePreview", input: .object(payload))
        let data = raw.unwrappedDataEnvelope()
        if case .string(let text) = data {
            return RemoteFilePreview(path: path, content: text)
        }
        return RemoteFilePreview(
            path: data["path"]?.stringValue ?? path,
            content: data["content"]?.stringValue ?? data["text"]?.stringValue,
            isBinary: data["isBinary"]?.boolValue ?? data["binary"]?.boolValue ?? false,
            truncated: data["truncated"]?.boolValue ?? false,
            mimeType: data["mimeType"]?.stringValue ?? data["contentType"]?.stringValue,
            base64Data: data["base64Data"]?.stringValue ?? data["base64"]?.stringValue ?? data["dataUrl"]?.stringValue
        )
    }

    func createTerminalSession(
        deviceId: String,
        cols: Int,
        rows: Int,
        cwd: String? = nil
    ) async throws -> RemoteTerminalSession {
        var payload: [String: JSONValue] = [
            "deviceId": .string(deviceId),
            "cols": .int(min(1000, max(1, cols))),
            "rows": .int(min(1000, max(1, rows))),
        ]
        if let cwd, !cwd.isEmpty {
            payload["cwd"] = .string(cwd)
        }
        let raw = try await trpc.mutateRaw("device.createTerminalSession", input: .object(payload))
        let data = raw.unwrappedDataEnvelope()
        guard let id = data["id"]?.stringValue ?? data["sessionId"]?.stringValue, !id.isEmpty else {
            throw APIError.decodingError("Missing terminal session id")
        }
        return RemoteTerminalSession(
            id: id,
            deviceId: deviceId,
            cwd: data["cwd"]?.stringValue ?? cwd,
            cols: data["cols"]?.intValue ?? cols,
            rows: data["rows"]?.intValue ?? rows
        )
    }

    func writeTerminal(deviceId: String, sessionId: String, data: String) async throws {
        _ = try await trpc.mutateRaw(
            "device.writeTerminal",
            input: .object([
                "deviceId": .string(deviceId),
                "id": .string(sessionId),
                "data": .string(String(data.prefix(65_536))),
            ])
        )
    }

    /// `device.readTerminal` is a cursor-based POST mutation poll (not a WebSocket push).
    func readTerminal(deviceId: String, sessionId: String, cursor: Int) async throws -> TerminalReadResult {
        let raw = try await trpc.mutateRaw(
            "device.readTerminal",
            input: .object([
                "deviceId": .string(deviceId),
                "id": .string(sessionId),
                "cursor": .int(max(0, cursor)),
            ])
        )
        let data = raw.unwrappedDataEnvelope()
        let output = data["output"]?.stringValue ?? data["data"]?.stringValue ?? data["chunk"]?.stringValue ?? ""
        let nextCursor = data["cursor"]?.intValue ?? data["nextCursor"]?.intValue ?? (cursor + output.utf8.count)
        let closed = data["closed"]?.boolValue ?? data["exited"]?.boolValue ?? false
        return TerminalReadResult(output: output, cursor: nextCursor, closed: closed)
    }

    func resizeTerminal(deviceId: String, sessionId: String, cols: Int, rows: Int) async throws {
        _ = try await trpc.mutateRaw(
            "device.resizeTerminal",
            input: .object([
                "deviceId": .string(deviceId),
                "id": .string(sessionId),
                "cols": .int(min(1000, max(1, cols))),
                "rows": .int(min(1000, max(1, rows))),
            ])
        )
    }

    func closeTerminal(deviceId: String, sessionId: String) async throws {
        _ = try await trpc.mutateRaw(
            "device.closeTerminal",
            input: .object([
                "deviceId": .string(deviceId),
                "id": .string(sessionId),
            ])
        )
    }

    func createTunnel(deviceId: String, port: Int, ttlSeconds: Int? = nil) async throws -> RemoteTunnelInfo {
        var payload: [String: JSONValue] = [
            "deviceId": .string(deviceId),
            "port": .int(min(65_535, max(1, port))),
        ]
        if let ttlSeconds {
            payload["ttlSeconds"] = .int(ttlSeconds)
        }
        let raw = try await trpc.mutateRaw("device.createTunnel", input: .object(payload))
        let data = raw.unwrappedDataEnvelope()
        guard let slug = data["slug"]?.stringValue ?? data["id"]?.stringValue, !slug.isEmpty else {
            throw APIError.decodingError("Missing tunnel slug")
        }
        return RemoteTunnelInfo(
            slug: slug,
            port: data["port"]?.intValue ?? port,
            url: data["url"]?.stringValue ?? data["openUrl"]?.stringValue
        )
    }

    // MARK: - Connectors, Knowledge, Files, Memory

    func listConnectors() async throws -> [ConnectorItem] {
        let raw = try await trpc.queryRaw("connector.list")
        let arr = raw.arrayValue ?? raw["items"]?.arrayValue ?? []
        return arr.compactMap { try? trpc.decode($0, as: ConnectorItem.self, procedure: "connector.list") }
    }

    func syncConnectorTools(id: String) async throws {
        _ = try await trpc.mutateRaw(
            "connector.syncTools",
            input: .object(["id": .string(id), "pruneMissingAutoTools": .bool(true)])
        )
    }

    func listKnowledgeBases() async throws -> [KnowledgeBaseItem] {
        let raw = try await trpc.queryRaw("knowledgeBase.getKnowledgeBases", input: .object([:]))
        let arr = raw.arrayValue ?? raw["items"]?.arrayValue ?? []
        return arr.compactMap {
            try? trpc.decode($0, as: KnowledgeBaseItem.self, procedure: "knowledgeBase.getKnowledgeBases")
        }
    }

    func recentFiles() async throws -> [FileRecord] {
        let raw = try await trpc.queryRaw("file.recentFiles", input: .object([:]))
        let arr = raw.arrayValue ?? raw["items"]?.arrayValue ?? []
        return arr.compactMap { try? trpc.decode($0, as: FileRecord.self, procedure: "file.recentFiles") }
    }

    func getMemories() async throws -> [MemoryItem] {
        let sources: [(proc: String, kind: String)] = [
            ("userMemory.getContexts", "context"),
            ("userMemory.getExperiences", "experience"),
            ("userMemory.getPreferences", "preference"),
            ("userMemory.getActivities", "activity"),
            ("userMemory.getIdentities", "identity"),
        ]

        var out: [MemoryItem] = []
        for source in sources {
            do {
                let raw = try await trpc.queryRaw(source.proc)
                let arr = raw.arrayValue ?? raw["items"]?.arrayValue ?? []
                for item in arr {
                    guard let id = item["id"]?.stringValue ?? item["userMemoryId"]?.stringValue, !id.isEmpty else {
                        continue
                    }
                    let objTags: String = {
                        guard let objs = item["associatedObjects"]?.arrayValue else { return "" }
                        return objs.compactMap { $0["name"]?.stringValue }.filter { !$0.isEmpty }.joined(separator: " · ")
                    }()
                    let title = item["title"]?.stringValue
                        ?? item["type"]?.stringValue
                        ?? (objTags.isEmpty ? source.kind : objTags)
                    let summary = item["summary"]?.stringValue
                        ?? item["description"]?.stringValue
                        ?? item["conclusionDirectives"]?.stringValue
                        ?? objTags
                    let category = item["memoryCategory"]?.stringValue ?? item["type"]?.stringValue ?? source.kind
                    let createdAt = DateParser.date(from: item["createdAt"])
                        ?? DateParser.date(from: item["accessedAt"])
                    out.append(MemoryItem(
                        id: id,
                        kind: source.kind,
                        title: title,
                        summary: summary,
                        memoryCategory: category,
                        createdAt: createdAt
                    ))
                }
            } catch let error as APIError where error.isUnauthorized {
                throw error
            } catch {
                // Ignore unsupported or empty memory category
            }
        }
        return out
    }

    func deleteMemory(kind: String, id: String) async throws {
        let normalized = kind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let procedure: String
        switch normalized {
        case "experience", "experiences":
            procedure = "userMemory.deleteExperience"
        case "preference", "preferences":
            procedure = "userMemory.deletePreference"
        case "activity", "activities":
            procedure = "userMemory.deleteActivity"
        case "identity", "identities":
            procedure = "userMemory.deleteIdentity"
        default:
            procedure = "userMemory.deleteContext"
        }
        _ = try await trpc.mutateRaw(procedure, input: .object(["id": .string(id)]))
    }

    // MARK: - Helpers

    private func callFastChat(
        provider: String,
        model: String,
        messages: [JSONValue],
        temperature: Double
    ) async throws -> String {
        guard !provider.isEmpty, !model.isEmpty else {
            throw APIError.preconditionFailed("No helper model configured.")
        }
        let encodedProvider = TRPCClient.percentEncodeQueryValue(provider)
        var request = try await trpc.makeAuthenticatedRequest(pathOrURL: "/webapi/chat/\(encodedProvider)", method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream, application/json", forHTTPHeaderField: "Accept")

        let body: JSONValue = .object([
            "model": .string(model),
            "stream": .bool(true),
            "reasoning_effort": .string("none"),
            "reasoning": .object(["effort": .string("none")]),
            "temperature": .double(temperature),
            "messages": .array(messages),
        ])
        request.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await TRPCClient.performData(
            request,
            using: trpc.urlSession,
            isIdempotent: false,
            category: "chat",
            label: "/webapi/chat/\(encodedProvider)"
        )

        await trpc.captureCookies(from: response)

        guard let http = response as? HTTPURLResponse else {
            throw APIError.networkError("Invalid HTTP response")
        }
        if http.statusCode == 401 {
            throw APIError.unauthorized("Unauthorized")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.httpError(statusCode: http.statusCode, message: "Helper model request failed")
        }

        let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        let rawText = Self.parseChatSSEText(data: data, contentType: contentType)
        let stripped = rawText.replacingOccurrences(
            of: "(?is)<think>[\\s\\S]*?</think>",
            with: "",
            options: .regularExpression
        )
        return stripped.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func parseChatSSEText(data: Data, contentType: String) -> String {
        guard let raw = String(data: data, encoding: .utf8),
              !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return ""
        }
        if contentType.contains("application/json"),
           let json = try? JSONDecoder().decode(JSONValue.self, from: data) {
            return json["choices"]?[0]?["message"]?["content"]?.stringValue
                ?? json["text"]?.stringValue
                ?? json["content"]?.stringValue
                ?? ""
        }

        var output = ""
        var currentEvent = ""
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        for lineSub in normalized.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(lineSub)
            if line.hasPrefix("event:") {
                currentEvent = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("data:") {
                let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                if payload.isEmpty || payload == "[DONE]" { continue }
                if currentEvent == "text" || currentEvent.isEmpty {
                    if let payloadData = payload.data(using: .utf8),
                       let parsed = try? JSONDecoder().decode(JSONValue.self, from: payloadData) {
                        if case .string(let s) = parsed {
                            output += s
                        } else if let delta = parsed["choices"]?[0]?["delta"]?["content"]?.stringValue {
                            output += delta
                        } else if let text = parsed["text"]?.stringValue {
                            output += text
                        }
                    } else if currentEvent == "text" {
                        output += payload
                    }
                }
            } else if line.isEmpty {
                currentEvent = ""
            }
        }
        return output
    }

    private static func extractDiffText(from raw: JSONValue) -> String {
        let data = raw.unwrappedDataEnvelope()
        if case .string(let text) = data { return text }
        if let diff = data["diff"]?.stringValue ?? data["patch"]?.stringValue ?? data["content"]?.stringValue {
            return diff
        }
        if let patches = data["patches"]?.arrayValue ?? data.arrayValue {
            return patches.compactMap { item -> String? in
                if case .string(let s) = item { return s }
                return item["patch"]?.stringValue ?? item["diff"]?.stringValue
            }.joined(separator: "\n")
        }
        if case .object(let dict)? = data["patches"] {
            let parts = dict.keys.sorted().compactMap { key -> String? in
                guard let val = dict[key]?.stringValue, !val.isEmpty else { return nil }
                return val
            }
            if !parts.isEmpty { return parts.joined(separator: "\n") }
        }
        return ""
    }
}
