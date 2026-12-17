import Foundation

struct ConnectorToolItem: Codable, Hashable, Sendable, Identifiable {
    var id: String { toolName }
    var toolName: String
    var displayName: String?
    var description: String?
    var permission: String?

    init(
        toolName: String,
        displayName: String? = nil,
        description: String? = nil,
        permission: String? = nil
    ) {
        self.toolName = toolName
        self.displayName = displayName
        self.description = description
        self.permission = permission
    }

    private enum CodingKeys: String, CodingKey {
        case toolName, name, displayName, description, permission
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.toolName = try container.decodeIfPresent(String.self, forKey: .toolName)
            ?? container.decodeIfPresent(String.self, forKey: .name)
            ?? ""
        self.displayName = try container.decodeIfPresent(String.self, forKey: .displayName)
        self.description = try container.decodeIfPresent(String.self, forKey: .description)
        self.permission = try container.decodeIfPresent(String.self, forKey: .permission)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(toolName, forKey: .toolName)
        try container.encodeIfPresent(displayName, forKey: .displayName)
        try container.encodeIfPresent(description, forKey: .description)
        try container.encodeIfPresent(permission, forKey: .permission)
    }
}

struct ConnectorItem: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var identifier: String
    var name: String
    var mcpServerUrl: String?
    var status: String?
    var isEnabled: Bool
    var tools: [ConnectorToolItem]

    var toolCount: Int { tools.count }

    init(
        id: String,
        identifier: String,
        name: String,
        mcpServerUrl: String? = nil,
        status: String? = nil,
        isEnabled: Bool = true,
        tools: [ConnectorToolItem] = []
    ) {
        self.id = id
        self.identifier = identifier
        self.name = name
        self.mcpServerUrl = mcpServerUrl
        self.status = status
        self.isEnabled = isEnabled
        self.tools = tools
    }

    private enum CodingKeys: String, CodingKey {
        case id, identifier, name, mcpServerUrl, status, isEnabled, tools
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let id = try container.decodeIfPresent(String.self, forKey: .id) ?? ""
        let identifier = try container.decodeIfPresent(String.self, forKey: .identifier) ?? id
        let name = try container.decodeIfPresent(String.self, forKey: .name) ?? identifier
        self.id = id.isEmpty ? identifier : id
        self.identifier = identifier
        self.name = name
        self.mcpServerUrl = try container.decodeIfPresent(String.self, forKey: .mcpServerUrl)
        self.status = try container.decodeIfPresent(String.self, forKey: .status)
        self.isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        self.tools = (try? container.decodeIfPresent([ConnectorToolItem].self, forKey: .tools)) ?? []
    }
}

struct KnowledgeBaseItem: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var description: String?
    var avatar: String?
    var updatedAt: Date?

    init(
        id: String,
        name: String,
        description: String? = nil,
        avatar: String? = nil,
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.avatar = avatar
        self.updatedAt = updatedAt
    }
}

struct FileRecord: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var fileType: String?
    var size: Int64?
    var url: String?
    var createdAt: Date?

    init(
        id: String,
        name: String,
        fileType: String? = nil,
        size: Int64? = nil,
        url: String? = nil,
        createdAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.fileType = fileType
        self.size = size
        self.url = url
        self.createdAt = createdAt
    }
}

struct MemoryItem: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var kind: String
    var title: String?
    var summary: String?
    var memoryCategory: String?
    var createdAt: Date?

    init(
        id: String,
        kind: String,
        title: String? = nil,
        summary: String? = nil,
        memoryCategory: String? = nil,
        createdAt: Date? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.summary = summary
        self.memoryCategory = memoryCategory
        self.createdAt = createdAt
    }
}
