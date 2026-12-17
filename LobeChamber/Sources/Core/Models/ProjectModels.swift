import Foundation

enum ProjectStatus: String, Codable, Hashable, Sendable, CaseIterable {
    case backlog, active, paused, reviewing, completed, canceled, archived
}

struct ProjectItem: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var description: String?
    var avatar: String?
    var slug: String?
    var identifier: String?
    var status: ProjectStatus
    var visibility: String?
    var sortOrder: Int?
    var coordinatorAgentId: String?
    var createdAt: Date?
    var updatedAt: Date?

    init(
        id: String,
        name: String,
        description: String? = nil,
        avatar: String? = nil,
        slug: String? = nil,
        identifier: String? = nil,
        status: ProjectStatus = .active,
        visibility: String? = nil,
        sortOrder: Int? = nil,
        coordinatorAgentId: String? = nil,
        createdAt: Date? = nil,
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.avatar = avatar
        self.slug = slug
        self.identifier = identifier
        self.status = status
        self.visibility = visibility
        self.sortOrder = sortOrder
        self.coordinatorAgentId = coordinatorAgentId
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, description, avatar, slug, identifier
        case status, visibility, sortOrder, coordinatorAgentId
        case createdAt, updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(String.self, forKey: .id) ?? ""
        self.name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.description = try container.decodeIfPresent(String.self, forKey: .description)
        self.avatar = try container.decodeIfPresent(String.self, forKey: .avatar)
        self.slug = try container.decodeIfPresent(String.self, forKey: .slug)
        self.identifier = try container.decodeIfPresent(String.self, forKey: .identifier)
        self.status = (try? container.decodeIfPresent(ProjectStatus.self, forKey: .status)) ?? .active
        self.visibility = try container.decodeIfPresent(String.self, forKey: .visibility)
        self.sortOrder = try? container.decodeIfPresent(Int.self, forKey: .sortOrder)
        self.coordinatorAgentId = try container.decodeIfPresent(String.self, forKey: .coordinatorAgentId)
        self.createdAt = try? container.decodeIfPresent(Date.self, forKey: .createdAt)
        self.updatedAt = try? container.decodeIfPresent(Date.self, forKey: .updatedAt)
    }
}

struct ProjectWorkingDirectory: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var projectId: String
    var deviceId: String?
    var path: String
    var name: String?
    var repositoryUrl: String?

    init(
        id: String,
        projectId: String,
        deviceId: String? = nil,
        path: String,
        name: String? = nil,
        repositoryUrl: String? = nil
    ) {
        self.id = id
        self.projectId = projectId
        self.deviceId = deviceId
        self.path = path
        self.name = name
        self.repositoryUrl = repositoryUrl
    }

    private enum CodingKeys: String, CodingKey {
        case id, projectId, deviceId, path, name, repositoryUrl
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(String.self, forKey: .id) ?? ""
        self.projectId = try container.decodeIfPresent(String.self, forKey: .projectId) ?? ""
        self.deviceId = try container.decodeIfPresent(String.self, forKey: .deviceId)
        self.path = try container.decodeIfPresent(String.self, forKey: .path) ?? ""
        self.name = try container.decodeIfPresent(String.self, forKey: .name)
        self.repositoryUrl = try container.decodeIfPresent(String.self, forKey: .repositoryUrl)
    }
}
