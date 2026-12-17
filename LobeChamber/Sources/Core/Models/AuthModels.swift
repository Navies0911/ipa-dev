import Foundation

struct ServerConfig: Codable, Hashable, Sendable {
    var agentGatewayUrl: String?
    var deviceGatewayUrl: String?
    var deviceGatewayConfigured: Bool
    var agentGatewayProtocol: Int
    var enableGatewayMode: Bool

    init(
        agentGatewayUrl: String? = nil,
        deviceGatewayUrl: String? = nil,
        deviceGatewayConfigured: Bool = false,
        agentGatewayProtocol: Int = 2,
        enableGatewayMode: Bool = true
    ) {
        self.agentGatewayUrl = agentGatewayUrl
        self.deviceGatewayUrl = deviceGatewayUrl
        self.deviceGatewayConfigured = deviceGatewayConfigured
        self.agentGatewayProtocol = agentGatewayProtocol
        self.enableGatewayMode = enableGatewayMode
    }

    private enum CodingKeys: String, CodingKey {
        case agentGatewayUrl
        case deviceGatewayUrl
        case deviceGatewayConfigured
        case agentGatewayProtocol
        case enableGatewayMode
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.agentGatewayUrl = try container.decodeIfPresent(String.self, forKey: .agentGatewayUrl)
        self.deviceGatewayUrl = try container.decodeIfPresent(String.self, forKey: .deviceGatewayUrl)
        self.deviceGatewayConfigured = try container.decodeIfPresent(Bool.self, forKey: .deviceGatewayConfigured) ?? false
        self.agentGatewayProtocol = try container.decodeIfPresent(Int.self, forKey: .agentGatewayProtocol) ?? 2
        self.enableGatewayMode = try container.decodeIfPresent(Bool.self, forKey: .enableGatewayMode) ?? true
    }
}

struct AuthUser: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var email: String?
    var name: String?
    var username: String?
    var fullName: String?
    var image: String?

    var displayName: String {
        let candidates = [fullName, name, username, email]
        for candidate in candidates {
            if let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
                return trimmed
            }
        }
        return "User"
    }

    init(
        id: String,
        email: String? = nil,
        name: String? = nil,
        username: String? = nil,
        fullName: String? = nil,
        image: String? = nil
    ) {
        self.id = id
        self.email = email
        self.name = name
        self.username = username
        self.fullName = fullName
        self.image = image
    }

    private enum CodingKeys: String, CodingKey {
        case id, email, name, username, fullName, image, avatar
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(String.self, forKey: .id) ?? ""
        self.email = try container.decodeIfPresent(String.self, forKey: .email)
        self.name = try container.decodeIfPresent(String.self, forKey: .name)
        self.username = try container.decodeIfPresent(String.self, forKey: .username)
        self.fullName = try container.decodeIfPresent(String.self, forKey: .fullName)
        self.image = try container.decodeIfPresent(String.self, forKey: .image)
            ?? container.decodeIfPresent(String.self, forKey: .avatar)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encodeIfPresent(email, forKey: .email)
        try container.encodeIfPresent(name, forKey: .name)
        try container.encodeIfPresent(username, forKey: .username)
        try container.encodeIfPresent(fullName, forKey: .fullName)
        try container.encodeIfPresent(image, forKey: .image)
    }
}

struct UserState: Codable, Hashable, Sendable {
    var userId: String?
    var avatar: String?
    var fullName: String?
    var username: String?
    var email: String?
    var topicSystemModel: String?
    var topicSystemProvider: String?

    init(
        userId: String? = nil,
        avatar: String? = nil,
        fullName: String? = nil,
        username: String? = nil,
        email: String? = nil,
        topicSystemModel: String? = nil,
        topicSystemProvider: String? = nil
    ) {
        self.userId = userId
        self.avatar = avatar
        self.fullName = fullName
        self.username = username
        self.email = email
        self.topicSystemModel = topicSystemModel
        self.topicSystemProvider = topicSystemProvider
    }

    private enum CodingKeys: String, CodingKey {
        case userId, avatar, fullName, username, email
        case topicSystemModel, topicSystemProvider
        case settings
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.userId = try container.decodeIfPresent(String.self, forKey: .userId)
        self.avatar = try container.decodeIfPresent(String.self, forKey: .avatar)
        self.fullName = try container.decodeIfPresent(String.self, forKey: .fullName)
        self.username = try container.decodeIfPresent(String.self, forKey: .username)
        self.email = try container.decodeIfPresent(String.self, forKey: .email)

        var extractedModel = try container.decodeIfPresent(String.self, forKey: .topicSystemModel)
        var extractedProvider = try container.decodeIfPresent(String.self, forKey: .topicSystemProvider)
        if let settings = try container.decodeIfPresent(JSONValue.self, forKey: .settings),
           let topicAgent = settings["systemAgent"]?["topic"] {
            if extractedModel == nil, let m = topicAgent["model"]?.stringValue, !m.isEmpty {
                extractedModel = m
            }
            if extractedProvider == nil, let p = topicAgent["provider"]?.stringValue, !p.isEmpty {
                extractedProvider = p
            }
        }
        self.topicSystemModel = extractedModel
        self.topicSystemProvider = extractedProvider
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(userId, forKey: .userId)
        try container.encodeIfPresent(avatar, forKey: .avatar)
        try container.encodeIfPresent(fullName, forKey: .fullName)
        try container.encodeIfPresent(username, forKey: .username)
        try container.encodeIfPresent(email, forKey: .email)
        try container.encodeIfPresent(topicSystemModel, forKey: .topicSystemModel)
        try container.encodeIfPresent(topicSystemProvider, forKey: .topicSystemProvider)
    }
}

struct StoredCookie: Codable, Hashable, Sendable {
    var name: String
    var value: String
    var domain: String
    var path: String
    var expiresDate: Date?
    var isSecure: Bool
    var isHTTPOnly: Bool

    init(
        name: String,
        value: String,
        domain: String,
        path: String = "/",
        expiresDate: Date? = nil,
        isSecure: Bool = true,
        isHTTPOnly: Bool = true
    ) {
        self.name = name
        self.value = value
        self.domain = domain
        self.path = path
        self.expiresDate = expiresDate
        self.isSecure = isSecure
        self.isHTTPOnly = isHTTPOnly
    }
}

struct SavedSession: Codable, Hashable, Sendable {
    var serverURL: String
    var cookies: [StoredCookie]
    var user: AuthUser?
    var updatedAt: Date

    init(
        serverURL: String,
        cookies: [StoredCookie],
        user: AuthUser? = nil,
        updatedAt: Date = Date()
    ) {
        self.serverURL = serverURL
        self.cookies = cookies
        self.user = user
        self.updatedAt = updatedAt
    }
}
