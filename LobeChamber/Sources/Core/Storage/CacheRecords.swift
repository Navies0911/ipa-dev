import Foundation
import GRDB

struct CachedTopicRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "cached_topics"

    var id: String
    var title: String?
    var agentId: String?
    var projectId: String?
    var updatedAt: Double
    var payload: String

    static func from(_ topic: TopicItem, encoder: JSONEncoder) throws -> CachedTopicRecord {
        let data = try encoder.encode(topic)
        let json = String(data: data, encoding: .utf8) ?? "{}"
        let ts = (topic.updatedAt ?? topic.createdAt)?.timeIntervalSince1970 ?? 0
        return CachedTopicRecord(
            id: topic.id,
            title: topic.title,
            agentId: topic.agentId,
            projectId: topic.projectId,
            updatedAt: ts,
            payload: json
        )
    }

    func toModel(decoder: JSONDecoder) -> TopicItem? {
        guard let data = payload.data(using: .utf8) else { return nil }
        return try? decoder.decode(TopicItem.self, from: data)
    }
}

struct CachedMessageRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "cached_messages"

    var id: String
    var topicId: String
    var agentId: String?
    var role: String
    var content: String
    var createdAt: Double
    var sortOrder: Int
    var payload: String

    static func from(
        _ message: ChatMessage,
        topicId: String,
        sortOrder: Int,
        encoder: JSONEncoder
    ) throws -> CachedMessageRecord {
        let data = try encoder.encode(message)
        let json = String(data: data, encoding: .utf8) ?? "{}"
        let ts = (message.createdAt ?? message.updatedAt)?.timeIntervalSince1970 ?? 0
        return CachedMessageRecord(
            id: message.id,
            topicId: topicId,
            agentId: message.agentId,
            role: message.role,
            content: message.content,
            createdAt: ts,
            sortOrder: sortOrder,
            payload: json
        )
    }

    func toModel(decoder: JSONDecoder) -> ChatMessage? {
        guard let data = payload.data(using: .utf8) else { return nil }
        return try? decoder.decode(ChatMessage.self, from: data)
    }
}

struct CachedProjectRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "cached_projects"

    var id: String
    var name: String
    var sortOrder: Int
    var updatedAt: Double
    var payload: String

    static func from(_ project: ProjectItem, index: Int, encoder: JSONEncoder) throws -> CachedProjectRecord {
        let data = try encoder.encode(project)
        let json = String(data: data, encoding: .utf8) ?? "{}"
        let ts = (project.updatedAt ?? project.createdAt)?.timeIntervalSince1970 ?? 0
        return CachedProjectRecord(
            id: project.id,
            name: project.name,
            sortOrder: project.sortOrder ?? index,
            updatedAt: ts,
            payload: json
        )
    }

    func toModel(decoder: JSONDecoder) -> ProjectItem? {
        guard let data = payload.data(using: .utf8) else { return nil }
        return try? decoder.decode(ProjectItem.self, from: data)
    }
}

struct CachedDeviceRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "cached_devices"

    var deviceId: String
    var online: Bool
    var lastSeen: Double
    var payload: String

    static func from(_ device: DeviceItem, encoder: JSONEncoder) throws -> CachedDeviceRecord {
        let data = try encoder.encode(device)
        let json = String(data: data, encoding: .utf8) ?? "{}"
        let ts = device.lastSeen?.timeIntervalSince1970 ?? 0
        return CachedDeviceRecord(
            deviceId: device.deviceId,
            online: device.online,
            lastSeen: ts,
            payload: json
        )
    }

    func toModel(decoder: JSONDecoder) -> DeviceItem? {
        guard let data = payload.data(using: .utf8) else { return nil }
        return try? decoder.decode(DeviceItem.self, from: data)
    }
}
