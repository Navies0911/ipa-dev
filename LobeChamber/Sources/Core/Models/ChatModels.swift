import Foundation

enum ReasoningEffort: String, Codable, Hashable, Sendable, CaseIterable, Identifiable {
    case auto
    case none
    case low
    case medium
    case high
    case xhigh
    case max

    var id: String { rawValue }

    var label: String {
        switch self {
        case .auto: return "自动（默认）"
        case .none: return "关闭思考"
        case .low: return "轻度思考"
        case .medium: return "标准思考"
        case .high: return "深度思考"
        case .xhigh: return "超深思考"
        case .max: return "极致思考"
        }
    }

    var shortLabel: String {
        switch self {
        case .auto: return "自动"
        case .none: return "关闭"
        case .low: return "低"
        case .medium: return "中"
        case .high: return "高"
        case .xhigh: return "超高"
        case .max: return "极致"
        }
    }

    var desc: String {
        switch self {
        case .auto: return "由模型自动决定推理深度"
        case .none: return "极速直出，不展开推理链"
        case .low: return "快速响应，轻量推理"
        case .medium: return "速度与推理质量均衡"
        case .high: return "复杂任务推荐，深入分析"
        case .xhigh: return "极难推理与长链路规划"
        case .max: return "最高推理预算，耗时更长"
        }
    }
}

struct ModelAbilities: Codable, Hashable, Sendable {
    var vision: Bool
    var functionCall: Bool
    var reasoning: Bool
    var files: Bool

    init(
        vision: Bool = false,
        functionCall: Bool = false,
        reasoning: Bool = false,
        files: Bool = false
    ) {
        self.vision = vision
        self.functionCall = functionCall
        self.reasoning = reasoning
        self.files = files
    }

    private enum CodingKeys: String, CodingKey {
        case vision, functionCall, reasoning, files
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.vision = try container.decodeIfPresent(Bool.self, forKey: .vision) ?? false
        self.functionCall = try container.decodeIfPresent(Bool.self, forKey: .functionCall) ?? false
        self.reasoning = try container.decodeIfPresent(Bool.self, forKey: .reasoning) ?? false
        self.files = try container.decodeIfPresent(Bool.self, forKey: .files) ?? false
    }
}

struct ModelItem: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var displayName: String
    var providerId: String
    var type: String
    var enabled: Bool
    var contextWindowTokens: Int?
    var abilities: ModelAbilities

    var shortLabel: String {
        let base = displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? id : displayName
        if let slash = base.firstIndex(of: "/") {
            let prefix = base[..<slash].lowercased()
            let suffix = String(base[base.index(after: slash)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !suffix.isEmpty, prefix == "group" || base == id {
                return suffix
            }
        }
        return base
    }

    /// Exact Magpie direct flagship reasoning levels (smart-routing groups return empty).
    var supportedReasoningEfforts: [ReasoningEffort] {
        switch id.lowercased() {
        case "group/claude-opus-5-6",
             "group/claude-fable-5-2",
             "group/gpt-6.2-sol",
             "group/gpt-6.3-astra":
            return [.auto, .low, .medium, .high, .xhigh, .max]
        case "group/gemini-4-neon":
            return [.auto, .low, .medium, .high, .xhigh]
        case "group/deepseek-flash":
            return [.auto, .none, .low, .high, .max]
        default:
            return []
        }
    }

    var isDirectFlagship: Bool {
        !supportedReasoningEfforts.isEmpty
    }

    var isSmartRoutingGroup: Bool {
        let lower = id.lowercased()
        guard lower.hasPrefix("group/") else { return false }
        if isDirectFlagship { return false }
        let keywords = ["auto", "balanced", "fast", "high-quality", "engineering"]
        return keywords.contains(where: { lower.contains($0) })
    }

    var friendlyLabel: String {
        switch id.lowercased() {
        case "group/deepseek-flash": return "DeepSeek V4.1 Flash"
        case "group/gemini-4-neon": return "Gemini 4 Neon"
        case "group/claude-opus-5-6": return "Claude Opus 5.6"
        case "group/claude-fable-5-2": return "Claude Fable 5.2"
        case "group/gpt-6.2-sol": return "GPT-6.2 Sol"
        case "group/gpt-6.3-astra": return "GPT-6.3 Astra"
        case "group/balanced-accurate": return "均衡精准"
        case "group/fast-accurate": return "极速精准"
        case "group/fast-cheap": return "极速轻量"
        case "group/high-quality": return "旗舰高质"
        case "group/engineering": return "工程代码"
        case "group/auto-smart": return "自动智能"
        default: return shortLabel
        }
    }

    func normalizedReasoningEffort(_ raw: String?) -> ReasoningEffort {
        let levels = supportedReasoningEfforts
        guard !levels.isEmpty else { return .auto }
        if let raw, let parsed = ReasoningEffort(rawValue: raw), levels.contains(parsed) {
            return parsed
        }
        return .auto
    }

    init(
        id: String,
        displayName: String,
        providerId: String,
        type: String = "chat",
        enabled: Bool = true,
        contextWindowTokens: Int? = nil,
        abilities: ModelAbilities = .init()
    ) {
        self.id = id
        self.displayName = displayName
        self.providerId = providerId
        self.type = type
        self.enabled = enabled
        self.contextWindowTokens = contextWindowTokens
        self.abilities = abilities
    }

    private enum CodingKeys: String, CodingKey {
        case id, displayName, providerId, type, enabled
        case contextWindowTokens, contextWindow, abilities
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedId = try container.decodeIfPresent(String.self, forKey: .id) ?? ""
        self.id = decodedId
        let name = try container.decodeIfPresent(String.self, forKey: .displayName)
        self.displayName = (name?.isEmpty == false ? name! : decodedId)
        self.providerId = try container.decodeIfPresent(String.self, forKey: .providerId) ?? ""
        self.type = try container.decodeIfPresent(String.self, forKey: .type) ?? "chat"
        self.enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.contextWindowTokens = try container.decodeIfPresent(Int.self, forKey: .contextWindowTokens)
            ?? container.decodeIfPresent(Int.self, forKey: .contextWindow)
        self.abilities = try container.decodeIfPresent(ModelAbilities.self, forKey: .abilities) ?? .init()
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(displayName, forKey: .displayName)
        try container.encode(providerId, forKey: .providerId)
        try container.encode(type, forKey: .type)
        try container.encode(enabled, forKey: .enabled)
        try container.encodeIfPresent(contextWindowTokens, forKey: .contextWindowTokens)
        try container.encode(abilities, forKey: .abilities)
    }
}

struct AgentItem: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var slug: String?
    var title: String?
    var description: String?
    var avatar: String?
    var model: String?
    var provider: String?
    var systemRole: String?
    var params: JSONValue?
    var chatConfig: JSONValue?
    var virtual: Bool
    var pinned: Bool
    var updatedAt: Date?

    var displayTitle: String {
        if slug == "inbox" {
            return ""
        }
        if let t = title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty, t != "Lobe AI" {
            return t
        }
        return ""
    }

    init(
        id: String,
        slug: String? = nil,
        title: String? = nil,
        description: String? = nil,
        avatar: String? = nil,
        model: String? = nil,
        provider: String? = nil,
        systemRole: String? = nil,
        params: JSONValue? = nil,
        chatConfig: JSONValue? = nil,
        virtual: Bool = false,
        pinned: Bool = false,
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.slug = slug
        self.title = title
        self.description = description
        self.avatar = avatar
        self.model = model
        self.provider = provider
        self.systemRole = systemRole
        self.params = params
        self.chatConfig = chatConfig
        self.virtual = virtual
        self.pinned = pinned
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, slug, title, description, avatar, model, provider
        case systemRole, params, chatConfig, virtual, pinned, updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(String.self, forKey: .id) ?? ""
        self.slug = try container.decodeIfPresent(String.self, forKey: .slug)
        self.title = try container.decodeIfPresent(String.self, forKey: .title)
        self.description = try container.decodeIfPresent(String.self, forKey: .description)
        self.avatar = try container.decodeIfPresent(String.self, forKey: .avatar)
        self.model = try container.decodeIfPresent(String.self, forKey: .model)
        self.provider = try container.decodeIfPresent(String.self, forKey: .provider)
        self.systemRole = try container.decodeIfPresent(String.self, forKey: .systemRole)
        self.params = try? container.decodeIfPresent(JSONValue.self, forKey: .params)
        self.chatConfig = try? container.decodeIfPresent(JSONValue.self, forKey: .chatConfig)
        self.virtual = try container.decodeIfPresent(Bool.self, forKey: .virtual) ?? false
        self.pinned = try container.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        self.updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt)
    }
}

struct RunningOperationMeta: Codable, Hashable, Sendable {
    var operationId: String
    var status: String?
    var assistantMessageId: String?

    init(
        operationId: String,
        status: String? = nil,
        assistantMessageId: String? = nil
    ) {
        self.operationId = operationId
        self.status = status
        self.assistantMessageId = assistantMessageId
    }
}

struct TopicMetadata: Codable, Hashable, Sendable {
    var runningOperation: RunningOperationMeta?
    var lastSettledOperationId: String?
    var deviceId: String?
    var boundDeviceId: String?

    var effectiveDeviceId: String? {
        if let b = boundDeviceId?.trimmingCharacters(in: .whitespacesAndNewlines), !b.isEmpty {
            return b
        }
        if let d = deviceId?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty {
            return d
        }
        return nil
    }

    init(
        runningOperation: RunningOperationMeta? = nil,
        lastSettledOperationId: String? = nil,
        deviceId: String? = nil,
        boundDeviceId: String? = nil
    ) {
        self.runningOperation = runningOperation
        self.lastSettledOperationId = lastSettledOperationId
        self.deviceId = deviceId
        self.boundDeviceId = boundDeviceId
    }
}

enum ChatTopicStatus: String, Codable, Hashable, Sendable, CaseIterable {
    case active, running, waitingForHuman, scheduled, failed, completed, archived, unread

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        if let exact = ChatTopicStatus(rawValue: raw) {
            self = exact
            return
        }
        switch raw {
        case "waiting_for_human":
            self = .waitingForHuman
        case "done":
            self = .completed
        case "error":
            self = .failed
        default:
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unknown ChatTopicStatus: \(raw)"
            )
        }
    }
}

struct TopicItem: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var title: String?
    var agentId: String?
    var sessionId: String?
    var projectId: String?
    var projectWorkingDirectoryId: String?
    var favorite: Bool
    var status: ChatTopicStatus?
    var model: String?
    var provider: String?
    var totalTokens: Int?
    var totalCost: Double?
    var createdAt: Date?
    var updatedAt: Date?
    var metadata: TopicMetadata?

    var displayTitle: String {
        let trimmed = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "新对话" : trimmed
    }

    init(
        id: String,
        title: String? = nil,
        agentId: String? = nil,
        sessionId: String? = nil,
        projectId: String? = nil,
        projectWorkingDirectoryId: String? = nil,
        favorite: Bool = false,
        status: ChatTopicStatus? = nil,
        model: String? = nil,
        provider: String? = nil,
        totalTokens: Int? = nil,
        totalCost: Double? = nil,
        createdAt: Date? = nil,
        updatedAt: Date? = nil,
        metadata: TopicMetadata? = nil
    ) {
        self.id = id
        self.title = title
        self.agentId = agentId
        self.sessionId = sessionId
        self.projectId = projectId
        self.projectWorkingDirectoryId = projectWorkingDirectoryId
        self.favorite = favorite
        self.status = status
        self.model = model
        self.provider = provider
        self.totalTokens = totalTokens
        self.totalCost = totalCost
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.metadata = metadata
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, agentId, agent, sessionId
        case projectId, projectWorkingDirectoryId
        case favorite, status, model, provider
        case totalTokens, totalCost, createdAt, updatedAt, metadata
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(String.self, forKey: .id) ?? ""
        self.title = try container.decodeIfPresent(String.self, forKey: .title)

        let directAgentId = try container.decodeIfPresent(String.self, forKey: .agentId)
        if let directAgentId, !directAgentId.isEmpty {
            self.agentId = directAgentId
        } else if let nestedAgent = try? container.decodeIfPresent(JSONValue.self, forKey: .agent) {
            self.agentId = nestedAgent["id"]?.stringValue
        } else {
            self.agentId = nil
        }

        self.sessionId = try container.decodeIfPresent(String.self, forKey: .sessionId)
        self.projectId = try container.decodeIfPresent(String.self, forKey: .projectId)
        self.projectWorkingDirectoryId = try container.decodeIfPresent(String.self, forKey: .projectWorkingDirectoryId)
        self.favorite = try container.decodeIfPresent(Bool.self, forKey: .favorite) ?? false
        self.status = try? container.decodeIfPresent(ChatTopicStatus.self, forKey: .status)
        self.model = try container.decodeIfPresent(String.self, forKey: .model)
        self.provider = try container.decodeIfPresent(String.self, forKey: .provider)
        self.totalTokens = try container.decodeIfPresent(Int.self, forKey: .totalTokens)

        if let costDouble = try? container.decodeIfPresent(Double.self, forKey: .totalCost) {
            self.totalCost = costDouble
        } else if let costInt = try? container.decodeIfPresent(Int.self, forKey: .totalCost) {
            self.totalCost = Double(costInt)
        } else if let costStr = try? container.decodeIfPresent(String.self, forKey: .totalCost) {
            self.totalCost = Double(costStr)
        } else {
            self.totalCost = nil
        }

        self.createdAt = try? container.decodeIfPresent(Date.self, forKey: .createdAt)
        self.updatedAt = try? container.decodeIfPresent(Date.self, forKey: .updatedAt)
        self.metadata = try? container.decodeIfPresent(TopicMetadata.self, forKey: .metadata)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encodeIfPresent(title, forKey: .title)
        try container.encodeIfPresent(agentId, forKey: .agentId)
        try container.encodeIfPresent(sessionId, forKey: .sessionId)
        try container.encodeIfPresent(projectId, forKey: .projectId)
        try container.encodeIfPresent(projectWorkingDirectoryId, forKey: .projectWorkingDirectoryId)
        try container.encode(favorite, forKey: .favorite)
        try container.encodeIfPresent(status, forKey: .status)
        try container.encodeIfPresent(model, forKey: .model)
        try container.encodeIfPresent(provider, forKey: .provider)
        try container.encodeIfPresent(totalTokens, forKey: .totalTokens)
        try container.encodeIfPresent(totalCost, forKey: .totalCost)
        try container.encodeIfPresent(createdAt, forKey: .createdAt)
        try container.encodeIfPresent(updatedAt, forKey: .updatedAt)
        try container.encodeIfPresent(metadata, forKey: .metadata)
    }
}

struct MessageToolCall: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var identifier: String
    var apiName: String
    var arguments: String?
    var type: String?
    var resultMsgId: String?
    var resultContent: String?
    var resultError: String?

    init(
        id: String,
        identifier: String,
        apiName: String,
        arguments: String? = nil,
        type: String? = nil,
        resultMsgId: String? = nil,
        resultContent: String? = nil,
        resultError: String? = nil
    ) {
        self.id = id
        self.identifier = identifier
        self.apiName = apiName
        self.arguments = arguments
        self.type = type
        self.resultMsgId = resultMsgId
        self.resultContent = resultContent
        self.resultError = resultError
    }

    private enum CodingKeys: String, CodingKey {
        case id, identifier, apiName, arguments, type
        case resultMsgId
        case resultMsgIdSnake = "result_msg_id"
        case result, resultContent, resultError
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let identifier = try container.decodeIfPresent(String.self, forKey: .identifier) ?? "tool"
        let apiName = try container.decodeIfPresent(String.self, forKey: .apiName) ?? "call"
        let rawId = try container.decodeIfPresent(String.self, forKey: .id)
        self.id = (rawId?.isEmpty == false ? rawId! : "\(identifier):\(apiName)")
        self.identifier = identifier
        self.apiName = apiName
        if let argStr = try? container.decodeIfPresent(String.self, forKey: .arguments) {
            self.arguments = argStr
        } else if let argVal = try? container.decodeIfPresent(JSONValue.self, forKey: .arguments), argVal != .null {
            self.arguments = argVal.jsonString()
        } else {
            self.arguments = nil
        }
        self.type = try container.decodeIfPresent(String.self, forKey: .type)
        var resolvedResultMsgId = try container.decodeIfPresent(String.self, forKey: .resultMsgIdSnake)
            ?? container.decodeIfPresent(String.self, forKey: .resultMsgId)
        var resolvedContent = try? container.decodeIfPresent(String.self, forKey: .resultContent)
        var resolvedError = try? container.decodeIfPresent(String.self, forKey: .resultError)

        if let rawResult = try? container.decodeIfPresent(JSONValue.self, forKey: .result), rawResult != .null {
            switch rawResult {
            case .string(let s):
                if resolvedContent == nil { resolvedContent = s }
            case .object(let dict):
                if resolvedResultMsgId == nil, let rid = dict["id"]?.stringValue, !rid.isEmpty {
                    resolvedResultMsgId = rid
                }
                if resolvedContent == nil, let c = dict["content"], c != .null {
                    resolvedContent = c.stringValue ?? c.jsonString()
                }
                if resolvedError == nil, let err = dict["error"], err != .null {
                    resolvedError = err["message"]?.stringValue
                        ?? err["error"]?.stringValue
                        ?? err["body"]?["message"]?.stringValue
                        ?? err.stringValue
                        ?? err.jsonString()
                }
            default:
                if resolvedContent == nil {
                    resolvedContent = rawResult.jsonString()
                }
            }
        }

        self.resultMsgId = resolvedResultMsgId
        self.resultContent = resolvedContent
        self.resultError = resolvedError
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(identifier, forKey: .identifier)
        try container.encode(apiName, forKey: .apiName)
        try container.encodeIfPresent(arguments, forKey: .arguments)
        try container.encodeIfPresent(type, forKey: .type)
        try container.encodeIfPresent(resultMsgId, forKey: .resultMsgIdSnake)
        try container.encodeIfPresent(resultContent, forKey: .resultContent)
        try container.encodeIfPresent(resultError, forKey: .resultError)
    }
}

struct MessageFileItem: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var url: String?
    var fileType: String?
    var size: Int64?

    init(
        id: String,
        name: String,
        url: String? = nil,
        fileType: String? = nil,
        size: Int64? = nil
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.fileType = fileType
        self.size = size
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, url, fileType, size
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let name = try container.decodeIfPresent(String.self, forKey: .name) ?? "file"
        let url = try container.decodeIfPresent(String.self, forKey: .url)
        let rawId = try container.decodeIfPresent(String.self, forKey: .id)
        self.id = (rawId?.isEmpty == false ? rawId! : (url ?? name))
        self.name = name
        self.url = url
        self.fileType = try container.decodeIfPresent(String.self, forKey: .fileType)
        self.size = try? container.decodeIfPresent(Int64.self, forKey: .size)
    }
}

struct MessageImageItem: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var url: String
    var alt: String?

    init(id: String, url: String, alt: String? = nil) {
        self.id = id
        self.url = url
        self.alt = alt
    }

    private enum CodingKeys: String, CodingKey {
        case id, url, alt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let url = try container.decodeIfPresent(String.self, forKey: .url) ?? ""
        let rawId = try container.decodeIfPresent(String.self, forKey: .id)
        self.id = (rawId?.isEmpty == false ? rawId! : url)
        self.url = url
        self.alt = try container.decodeIfPresent(String.self, forKey: .alt)
    }
}

struct MessageReasoning: Codable, Hashable, Sendable {
    var content: String?
    var duration: Double?

    init(content: String? = nil, duration: Double? = nil) {
        self.content = content
        self.duration = duration
    }

    private enum CodingKeys: String, CodingKey {
        case content, duration
    }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let str = try? single.decode(String.self) {
            self.content = str
            self.duration = nil
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.content = try container.decodeIfPresent(String.self, forKey: .content)
        self.duration = try? container.decodeIfPresent(Double.self, forKey: .duration)
    }
}

struct MessageUsage: Codable, Hashable, Sendable {
    var totalInputTokens: Int?
    var totalOutputTokens: Int?
    var totalTokens: Int?
    var inputCachedTokens: Int?
    var inputWriteCacheTokens: Int?
    var inputCacheMissTokens: Int?
    var outputReasoningTokens: Int?
    var cost: Double?
    var tps: Double?
    var ttft: Double?

    init(
        totalInputTokens: Int? = nil,
        totalOutputTokens: Int? = nil,
        totalTokens: Int? = nil,
        inputCachedTokens: Int? = nil,
        inputWriteCacheTokens: Int? = nil,
        inputCacheMissTokens: Int? = nil,
        outputReasoningTokens: Int? = nil,
        cost: Double? = nil,
        tps: Double? = nil,
        ttft: Double? = nil
    ) {
        self.totalInputTokens = totalInputTokens
        self.totalOutputTokens = totalOutputTokens
        self.totalTokens = totalTokens
        self.inputCachedTokens = inputCachedTokens
        self.inputWriteCacheTokens = inputWriteCacheTokens
        self.inputCacheMissTokens = inputCacheMissTokens
        self.outputReasoningTokens = outputReasoningTokens
        self.cost = cost
        self.tps = tps
        self.ttft = ttft
    }

    private enum CodingKeys: String, CodingKey {
        case totalInputTokens, totalOutputTokens, totalTokens
        case inputCachedTokens, inputWriteCacheTokens, inputCacheMissTokens, outputReasoningTokens
        case cost, tps, ttft
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.totalInputTokens = try? container.decodeIfPresent(Int.self, forKey: .totalInputTokens)
        self.totalOutputTokens = try? container.decodeIfPresent(Int.self, forKey: .totalOutputTokens)
        self.totalTokens = try? container.decodeIfPresent(Int.self, forKey: .totalTokens)
        self.inputCachedTokens = try? container.decodeIfPresent(Int.self, forKey: .inputCachedTokens)
        self.inputWriteCacheTokens = try? container.decodeIfPresent(Int.self, forKey: .inputWriteCacheTokens)
        self.inputCacheMissTokens = try? container.decodeIfPresent(Int.self, forKey: .inputCacheMissTokens)
        self.outputReasoningTokens = try? container.decodeIfPresent(Int.self, forKey: .outputReasoningTokens)
        if let d = try? container.decodeIfPresent(Double.self, forKey: .cost) {
            self.cost = d
        } else if let s = try? container.decodeIfPresent(String.self, forKey: .cost) {
            self.cost = Double(s)
        } else {
            self.cost = nil
        }
        self.tps = try? container.decodeIfPresent(Double.self, forKey: .tps)
        self.ttft = try? container.decodeIfPresent(Double.self, forKey: .ttft)
    }
}

struct SearchCitation: Codable, Hashable, Sendable, Identifiable {
    var id: String { url ?? title ?? content ?? "citation" }
    var title: String?
    var url: String?
    var content: String?

    init(title: String? = nil, url: String? = nil, content: String? = nil) {
        self.title = title
        self.url = url
        self.content = content
    }
}

struct ChatMessage: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var role: String
    var content: String
    var createdAt: Date?
    var updatedAt: Date?
    var model: String?
    var provider: String?
    var parentId: String?
    var topicId: String?
    var agentId: String?
    var threadId: String?
    var toolCallId: String?
    var pluginIdentifier: String?
    var pluginApiName: String?
    var pluginArguments: String?
    var reasoning: MessageReasoning?
    var tools: [MessageToolCall]
    var citations: [SearchCitation]
    var imageList: [MessageImageItem]
    var fileList: [MessageFileItem]
    var errorMessage: String?
    var usage: MessageUsage?
    var activeBranchIndex: Int?
    var children: [ChatMessage]
    var lastMessageId: String?
    var compressedMessages: [ChatMessage]
    var compressedOmittedIds: [String]
    var compressedTurnCount: Int?
    var pinnedMessages: [ChatMessage]

    init(
        id: String,
        role: String,
        content: String,
        createdAt: Date? = nil,
        updatedAt: Date? = nil,
        model: String? = nil,
        provider: String? = nil,
        parentId: String? = nil,
        topicId: String? = nil,
        agentId: String? = nil,
        threadId: String? = nil,
        toolCallId: String? = nil,
        pluginIdentifier: String? = nil,
        pluginApiName: String? = nil,
        pluginArguments: String? = nil,
        reasoning: MessageReasoning? = nil,
        tools: [MessageToolCall] = [],
        citations: [SearchCitation] = [],
        imageList: [MessageImageItem] = [],
        fileList: [MessageFileItem] = [],
        errorMessage: String? = nil,
        usage: MessageUsage? = nil,
        activeBranchIndex: Int? = nil,
        children: [ChatMessage] = [],
        lastMessageId: String? = nil,
        compressedMessages: [ChatMessage] = [],
        compressedOmittedIds: [String] = [],
        compressedTurnCount: Int? = nil,
        pinnedMessages: [ChatMessage] = []
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.model = model
        self.provider = provider
        self.parentId = parentId
        self.topicId = topicId
        self.agentId = agentId
        self.threadId = threadId
        self.toolCallId = toolCallId
        self.pluginIdentifier = pluginIdentifier
        self.pluginApiName = pluginApiName
        self.pluginArguments = pluginArguments
        self.reasoning = reasoning
        self.tools = tools
        self.citations = citations
        self.imageList = imageList
        self.fileList = fileList
        self.errorMessage = errorMessage
        self.usage = usage
        self.activeBranchIndex = activeBranchIndex
        self.children = children
        self.lastMessageId = lastMessageId
        self.compressedMessages = compressedMessages
        self.compressedOmittedIds = compressedOmittedIds
        self.compressedTurnCount = compressedTurnCount
        self.pinnedMessages = pinnedMessages
    }

    private enum CodingKeys: String, CodingKey {
        case id, role, content, createdAt, updatedAt
        case model, provider, parentId, topicId, agentId
        case threadId
        case threadIdSnake = "thread_id"
        case toolCallId
        case toolCallIdSnake = "tool_call_id"
        case plugin
        case pluginIdentifier, pluginApiName, pluginArguments
        case reasoning, tools
        case search, citations
        case imageList, fileList
        case error, errorMessage
        case usage
        case metadata, activeBranchIndex
        case children
        case lastMessageId, compressedMessages, compressedOmittedIds, compressedTurnCount, pinnedMessages
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        let rawRole = (try? container.decodeIfPresent(String.self, forKey: .role))?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.role = (rawRole?.isEmpty == false) ? rawRole! : "assistant"
        self.content = try container.decodeIfPresent(String.self, forKey: .content) ?? ""
        self.createdAt = try? container.decodeIfPresent(Date.self, forKey: .createdAt)
        self.updatedAt = try? container.decodeIfPresent(Date.self, forKey: .updatedAt)
        self.model = try container.decodeIfPresent(String.self, forKey: .model)
        self.provider = try container.decodeIfPresent(String.self, forKey: .provider)
        self.parentId = try container.decodeIfPresent(String.self, forKey: .parentId)
        self.topicId = try container.decodeIfPresent(String.self, forKey: .topicId)
        self.agentId = try container.decodeIfPresent(String.self, forKey: .agentId)
        self.threadId = try container.decodeIfPresent(String.self, forKey: .threadId)
            ?? container.decodeIfPresent(String.self, forKey: .threadIdSnake)

        self.toolCallId = try container.decodeIfPresent(String.self, forKey: .toolCallIdSnake)
            ?? container.decodeIfPresent(String.self, forKey: .toolCallId)

        let plugin = try? container.decodeIfPresent(JSONValue.self, forKey: .plugin)
        self.pluginIdentifier = try container.decodeIfPresent(String.self, forKey: .pluginIdentifier)
            ?? plugin?["identifier"]?.stringValue
        self.pluginApiName = try container.decodeIfPresent(String.self, forKey: .pluginApiName)
            ?? plugin?["apiName"]?.stringValue
        if let flatArgs = try container.decodeIfPresent(String.self, forKey: .pluginArguments) {
            self.pluginArguments = flatArgs
        } else if let argVal = plugin?["arguments"], argVal != .null {
            self.pluginArguments = argVal.stringValue ?? argVal.jsonString()
        } else {
            self.pluginArguments = nil
        }

        self.reasoning = try? container.decodeIfPresent(MessageReasoning.self, forKey: .reasoning)
        self.tools = (try? container.decodeIfPresent([MessageToolCall].self, forKey: .tools)) ?? []

        if let flatCitations = try? container.decodeIfPresent([SearchCitation].self, forKey: .citations) {
            self.citations = flatCitations
        } else if let searchVal = try? container.decodeIfPresent(JSONValue.self, forKey: .search),
                  let arr = searchVal["citations"]?.arrayValue {
            self.citations = arr.map { item in
                SearchCitation(
                    title: item["title"]?.stringValue,
                    url: item["url"]?.stringValue,
                    content: item["content"]?.stringValue
                )
            }
        } else {
            self.citations = []
        }

        self.imageList = (try? container.decodeIfPresent([MessageImageItem].self, forKey: .imageList)) ?? []
        self.fileList = (try? container.decodeIfPresent([MessageFileItem].self, forKey: .fileList)) ?? []

        if let flatErr = try container.decodeIfPresent(String.self, forKey: .errorMessage), !flatErr.isEmpty {
            self.errorMessage = flatErr
        } else if let errVal = try? container.decodeIfPresent(JSONValue.self, forKey: .error), errVal != .null {
            self.errorMessage = errVal["message"]?.stringValue
                ?? errVal["error"]?.stringValue
                ?? errVal["body"]?["message"]?.stringValue
                ?? errVal.stringValue
                ?? errVal.jsonString()
        } else {
            self.errorMessage = nil
        }

        let directUsage = try? container.decodeIfPresent(MessageUsage.self, forKey: .usage)
        let metadata = try? container.decodeIfPresent(JSONValue.self, forKey: .metadata)
        if var merged = directUsage {
            if merged.inputCachedTokens == nil { merged.inputCachedTokens = metadata?["inputCachedTokens"]?.intValue }
            if merged.inputWriteCacheTokens == nil { merged.inputWriteCacheTokens = metadata?["inputWriteCacheTokens"]?.intValue }
            if merged.inputCacheMissTokens == nil { merged.inputCacheMissTokens = metadata?["inputCacheMissTokens"]?.intValue }
            if merged.outputReasoningTokens == nil { merged.outputReasoningTokens = metadata?["outputReasoningTokens"]?.intValue }
            if merged.tps == nil { merged.tps = metadata?["tps"]?.doubleValue }
            if merged.ttft == nil { merged.ttft = metadata?["ttft"]?.doubleValue }
            self.usage = merged
        } else if let meta = metadata,
                  meta["totalTokens"] != nil || meta["totalInputTokens"] != nil || meta["totalOutputTokens"] != nil || meta["cost"] != nil || meta["inputCachedTokens"] != nil {
            self.usage = MessageUsage(
                totalInputTokens: meta["totalInputTokens"]?.intValue,
                totalOutputTokens: meta["totalOutputTokens"]?.intValue,
                totalTokens: meta["totalTokens"]?.intValue,
                inputCachedTokens: meta["inputCachedTokens"]?.intValue,
                inputWriteCacheTokens: meta["inputWriteCacheTokens"]?.intValue,
                inputCacheMissTokens: meta["inputCacheMissTokens"]?.intValue,
                outputReasoningTokens: meta["outputReasoningTokens"]?.intValue,
                cost: meta["cost"]?.doubleValue,
                tps: meta["tps"]?.doubleValue,
                ttft: meta["ttft"]?.doubleValue
            )
        } else {
            self.usage = nil
        }

        self.activeBranchIndex = (try? container.decodeIfPresent(Int.self, forKey: .activeBranchIndex))
            ?? metadata?["activeBranchIndex"]?.intValue
        self.children = (try? container.decodeIfPresent([ChatMessage].self, forKey: .children)) ?? []
        self.lastMessageId = try? container.decodeIfPresent(String.self, forKey: .lastMessageId)
        self.compressedMessages = (try? container.decodeIfPresent([ChatMessage].self, forKey: .compressedMessages)) ?? []
        self.compressedOmittedIds = (try? container.decodeIfPresent([String].self, forKey: .compressedOmittedIds)) ?? []
        self.compressedTurnCount = try? container.decodeIfPresent(Int.self, forKey: .compressedTurnCount)
        self.pinnedMessages = (try? container.decodeIfPresent([ChatMessage].self, forKey: .pinnedMessages)) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(role, forKey: .role)
        try container.encode(content, forKey: .content)
        try container.encodeIfPresent(createdAt, forKey: .createdAt)
        try container.encodeIfPresent(updatedAt, forKey: .updatedAt)
        try container.encodeIfPresent(model, forKey: .model)
        try container.encodeIfPresent(provider, forKey: .provider)
        try container.encodeIfPresent(parentId, forKey: .parentId)
        try container.encodeIfPresent(topicId, forKey: .topicId)
        try container.encodeIfPresent(agentId, forKey: .agentId)
        try container.encodeIfPresent(threadId, forKey: .threadId)
        try container.encodeIfPresent(toolCallId, forKey: .toolCallId)
        try container.encodeIfPresent(pluginIdentifier, forKey: .pluginIdentifier)
        try container.encodeIfPresent(pluginApiName, forKey: .pluginApiName)
        try container.encodeIfPresent(pluginArguments, forKey: .pluginArguments)
        try container.encodeIfPresent(reasoning, forKey: .reasoning)
        if !tools.isEmpty { try container.encode(tools, forKey: .tools) }
        if !citations.isEmpty { try container.encode(citations, forKey: .citations) }
        if !imageList.isEmpty { try container.encode(imageList, forKey: .imageList) }
        if !fileList.isEmpty { try container.encode(fileList, forKey: .fileList) }
        try container.encodeIfPresent(errorMessage, forKey: .errorMessage)
        try container.encodeIfPresent(usage, forKey: .usage)
        try container.encodeIfPresent(activeBranchIndex, forKey: .activeBranchIndex)
        if !children.isEmpty { try container.encode(children, forKey: .children) }
        try container.encodeIfPresent(lastMessageId, forKey: .lastMessageId)
        if !compressedMessages.isEmpty { try container.encode(compressedMessages, forKey: .compressedMessages) }
        if !compressedOmittedIds.isEmpty { try container.encode(compressedOmittedIds, forKey: .compressedOmittedIds) }
        try container.encodeIfPresent(compressedTurnCount, forKey: .compressedTurnCount)
        if !pinnedMessages.isEmpty { try container.encode(pinnedMessages, forKey: .pinnedMessages) }
    }
}

enum ToolExecutionStatus: String, Codable, Hashable, Sendable {
    case running, done, error
}

struct ToolExecution: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var identifier: String
    var apiName: String
    var arguments: String?
    var status: ToolExecutionStatus
    var result: String?

    init(
        id: String,
        identifier: String,
        apiName: String,
        arguments: String? = nil,
        status: ToolExecutionStatus = .running,
        result: String? = nil
    ) {
        self.id = id
        self.identifier = identifier
        self.apiName = apiName
        self.arguments = arguments
        self.status = status
        self.result = result
    }
}

enum LiveRunStatus: String, Codable, Hashable, Sendable {
    case connecting, running, waitingForHuman, completed, error, interrupted
}

struct LiveRunState: Hashable, Sendable, Identifiable {
    var id: String { runKey }
    var runKey: String
    var operationId: String
    var topicId: String
    var agentId: String
    var model: String?
    var promptPreview: String
    var placeholderTitle: String?
    var assistantMessageId: String?
    var branchParentId: String?
    var status: LiveRunStatus
    var deviceId: String?
    var projectId: String?
    var startedAt: Date
    var completedAt: Date?
    var streamingText: String
    var streamingReasoning: String
    var activeTools: [ToolExecution]
    var stepCount: Int
    var errorMessage: String?
    var optimisticImages: [MessageImageItem]
    var optimisticFiles: [MessageFileItem]
    var isSettling: Bool

    init(
        runKey: String,
        operationId: String = "",
        topicId: String = "",
        agentId: String,
        model: String? = nil,
        promptPreview: String = "",
        placeholderTitle: String? = nil,
        assistantMessageId: String? = nil,
        branchParentId: String? = nil,
        status: LiveRunStatus = .connecting,
        deviceId: String? = nil,
        projectId: String? = nil,
        startedAt: Date = Date(),
        completedAt: Date? = nil,
        streamingText: String = "",
        streamingReasoning: String = "",
        activeTools: [ToolExecution] = [],
        stepCount: Int = 0,
        errorMessage: String? = nil,
        optimisticImages: [MessageImageItem] = [],
        optimisticFiles: [MessageFileItem] = [],
        isSettling: Bool = false
    ) {
        self.runKey = runKey
        self.operationId = operationId
        self.topicId = topicId
        self.agentId = agentId
        self.model = model
        self.promptPreview = promptPreview
        self.placeholderTitle = placeholderTitle
        self.assistantMessageId = assistantMessageId
        self.branchParentId = branchParentId
        self.status = status
        self.deviceId = deviceId
        self.projectId = projectId
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.streamingText = streamingText
        self.streamingReasoning = streamingReasoning
        self.activeTools = activeTools
        self.stepCount = stepCount
        self.errorMessage = errorMessage
        self.optimisticImages = optimisticImages
        self.optimisticFiles = optimisticFiles
        self.isSettling = isSettling
    }
}

struct PendingIntervention: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var operationId: String?
    var toolCallId: String?
    var kind: String?
    var title: String?
    var message: String?
    var prompt: String?
    var command: String?
    var options: [String]
    var apiName: String?
    var identifier: String?
    var arguments: String?

    init(
        id: String,
        operationId: String? = nil,
        toolCallId: String? = nil,
        kind: String? = nil,
        title: String? = nil,
        message: String? = nil,
        prompt: String? = nil,
        command: String? = nil,
        options: [String] = [],
        apiName: String? = nil,
        identifier: String? = nil,
        arguments: String? = nil
    ) {
        self.id = id
        self.operationId = operationId
        self.toolCallId = toolCallId
        self.kind = kind
        self.title = title
        self.message = message
        self.prompt = prompt
        self.command = command
        self.options = options
        self.apiName = apiName
        self.identifier = identifier
        self.arguments = arguments
    }

    private enum CodingKeys: String, CodingKey {
        case id, operationId, toolCallId
        case kind, type
        case title, message, prompt, command, options
        case apiName, identifier, arguments
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let operationId = try container.decodeIfPresent(String.self, forKey: .operationId)
        let toolCallId = try container.decodeIfPresent(String.self, forKey: .toolCallId)
        let rawId = try container.decodeIfPresent(String.self, forKey: .id)
        self.id = (rawId?.isEmpty == false ? rawId! : (toolCallId ?? operationId ?? UUID().uuidString))
        self.operationId = operationId
        self.toolCallId = toolCallId
        self.kind = try container.decodeIfPresent(String.self, forKey: .type)
            ?? container.decodeIfPresent(String.self, forKey: .kind)
        self.title = try container.decodeIfPresent(String.self, forKey: .title)
        self.message = try container.decodeIfPresent(String.self, forKey: .message)
        self.prompt = try container.decodeIfPresent(String.self, forKey: .prompt)
        self.command = try container.decodeIfPresent(String.self, forKey: .command)
        if let strOptions = try? container.decodeIfPresent([String].self, forKey: .options) {
            self.options = strOptions
        } else if let rawOptions = try? container.decodeIfPresent([JSONValue].self, forKey: .options) {
            self.options = rawOptions.compactMap { $0.stringValue ?? $0["label"]?.stringValue ?? $0["value"]?.stringValue }
        } else {
            self.options = []
        }
        self.apiName = try container.decodeIfPresent(String.self, forKey: .apiName)
        self.identifier = try container.decodeIfPresent(String.self, forKey: .identifier)
        if let argStr = try? container.decodeIfPresent(String.self, forKey: .arguments) {
            self.arguments = argStr
        } else if let argVal = try? container.decodeIfPresent(JSONValue.self, forKey: .arguments), argVal != .null {
            self.arguments = argVal.jsonString()
        } else {
            self.arguments = nil
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encodeIfPresent(operationId, forKey: .operationId)
        try container.encodeIfPresent(toolCallId, forKey: .toolCallId)
        try container.encodeIfPresent(kind, forKey: .type)
        try container.encodeIfPresent(title, forKey: .title)
        try container.encodeIfPresent(message, forKey: .message)
        try container.encodeIfPresent(prompt, forKey: .prompt)
        try container.encodeIfPresent(command, forKey: .command)
        if !options.isEmpty { try container.encode(options, forKey: .options) }
        try container.encodeIfPresent(apiName, forKey: .apiName)
        try container.encodeIfPresent(identifier, forKey: .identifier)
        try container.encodeIfPresent(arguments, forKey: .arguments)
    }
}

enum AttachmentUploadStatus: Hashable, Sendable {
    case uploading(progress: Double)
    case ready(fileId: String, remoteUrl: String?)
    case failed(String)
}

struct PendingAttachment: Hashable, Sendable, Identifiable {
    var id: UUID
    var filename: String
    var mimeType: String
    var byteSize: Int64
    var thumbnailData: Data?
    var localFileURL: URL?
    var status: AttachmentUploadStatus

    var isImage: Bool {
        if thumbnailData != nil { return true }
        let lowerMime = mimeType.lowercased()
        if lowerMime.hasPrefix("image/") { return true }
        let ext = (filename as NSString).pathExtension.lowercased()
        return ["jpg", "jpeg", "png", "webp", "gif", "heic", "heif", "bmp", "tiff", "tif"].contains(ext)
    }

    init(
        id: UUID = UUID(),
        filename: String,
        mimeType: String,
        byteSize: Int64,
        thumbnailData: Data? = nil,
        localFileURL: URL? = nil,
        status: AttachmentUploadStatus = .uploading(progress: 0)
    ) {
        self.id = id
        self.filename = filename
        self.mimeType = mimeType
        self.byteSize = byteSize
        self.thumbnailData = thumbnailData
        self.localFileURL = localFileURL
        self.status = status
    }
}

struct NormalizedTurn: Hashable, Sendable, Identifiable {
    var id: String
    var role: String
    var content: String
    var reasoning: String?
    var reasoningDuration: Double?
    var tools: [ToolExecution]
    var citations: [SearchCitation]
    var images: [MessageImageItem]
    var files: [MessageFileItem]
    var model: String?
    var provider: String?
    var usage: MessageUsage?
    var lastStepUsage: MessageUsage?
    var errorMessage: String?
    var createdAt: Date?
    var sourceMessageIds: [String]
    var branchHolderId: String?
    var branchIndex: Int
    var branchCount: Int
    var parentId: String?
    var exportedFiles: [MessageFileItem]
    var exportedImages: [MessageImageItem]

    init(
        id: String,
        role: String,
        content: String,
        reasoning: String? = nil,
        reasoningDuration: Double? = nil,
        tools: [ToolExecution] = [],
        citations: [SearchCitation] = [],
        images: [MessageImageItem] = [],
        files: [MessageFileItem] = [],
        model: String? = nil,
        provider: String? = nil,
        usage: MessageUsage? = nil,
        lastStepUsage: MessageUsage? = nil,
        errorMessage: String? = nil,
        createdAt: Date? = nil,
        sourceMessageIds: [String] = [],
        branchHolderId: String? = nil,
        branchIndex: Int = 0,
        branchCount: Int = 1,
        parentId: String? = nil,
        exportedFiles: [MessageFileItem] = [],
        exportedImages: [MessageImageItem] = []
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.reasoning = reasoning
        self.reasoningDuration = reasoningDuration
        self.tools = tools
        self.citations = citations
        self.images = images
        self.files = files
        self.model = model
        self.provider = provider
        self.usage = usage
        self.lastStepUsage = lastStepUsage
        self.errorMessage = errorMessage
        self.createdAt = createdAt
        self.sourceMessageIds = sourceMessageIds
        self.branchHolderId = branchHolderId
        self.branchIndex = branchIndex
        self.branchCount = branchCount
        self.parentId = parentId
        self.exportedFiles = exportedFiles
        self.exportedImages = exportedImages
    }
}

struct MessageSearchHit: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var topicId: String?
    var topicTitle: String?
    var agentId: String?
    var role: String
    var content: String
    var createdAt: Date?
    var isOfflineMatch: Bool

    init(
        id: String,
        topicId: String? = nil,
        topicTitle: String? = nil,
        agentId: String? = nil,
        role: String = "assistant",
        content: String,
        createdAt: Date? = nil,
        isOfflineMatch: Bool = false
    ) {
        self.id = id
        self.topicId = topicId
        self.topicTitle = topicTitle
        self.agentId = agentId
        self.role = role
        self.content = content
        self.createdAt = createdAt
        self.isOfflineMatch = isOfflineMatch
    }

    private enum CodingKeys: String, CodingKey {
        case id, topicId, topicTitle, agentId, role, content, createdAt, isOfflineMatch
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        self.topicId = try container.decodeIfPresent(String.self, forKey: .topicId)
        self.topicTitle = try container.decodeIfPresent(String.self, forKey: .topicTitle)
        self.agentId = try container.decodeIfPresent(String.self, forKey: .agentId)
        self.role = try container.decodeIfPresent(String.self, forKey: .role) ?? "assistant"
        self.content = try container.decodeIfPresent(String.self, forKey: .content) ?? ""
        self.createdAt = try? container.decodeIfPresent(Date.self, forKey: .createdAt)
        self.isOfflineMatch = try container.decodeIfPresent(Bool.self, forKey: .isOfflineMatch) ?? false
    }
}

enum SidebarGroupMode: String, Codable, Hashable, Sendable, CaseIterable, Identifiable {
    case status, project
    var id: String { rawValue }
    var title: String { self == .status ? "状态" : "项目" }
}

enum TopicStatusBucket: String, Codable, Hashable, Sendable, CaseIterable {
    case attention, running, unread, failed, pinned, recent

    var title: String {
        switch self {
        case .attention: return "待确认"
        case .running: return "运行中"
        case .unread: return "新完成"
        case .failed: return "失败"
        case .pinned: return "已置顶"
        case .recent: return "最近对话"
        }
    }
}
