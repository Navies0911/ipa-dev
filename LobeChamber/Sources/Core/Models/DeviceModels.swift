import Foundation

struct DeviceWorkingDir: Codable, Hashable, Sendable, Identifiable {
    var id: String { path }
    var path: String
    var name: String?

    var displayName: String {
        if let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        let normalized = path.replacingOccurrences(of: "\\", with: "/")
        let last = (normalized as NSString).lastPathComponent
        return last.isEmpty ? path : last
    }

    init(path: String, name: String? = nil) {
        self.path = path
        self.name = name
    }

    private enum CodingKeys: String, CodingKey {
        case path, name
    }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let str = try? single.decode(String.self) {
            self.path = str
            self.name = nil
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.path = try container.decodeIfPresent(String.self, forKey: .path) ?? ""
        self.name = try container.decodeIfPresent(String.self, forKey: .name)
    }
}

struct DeviceItem: Codable, Hashable, Sendable, Identifiable {
    var id: String { deviceId }
    var deviceId: String
    var userId: String?
    var scope: String?
    var hostname: String?
    var friendlyName: String?
    var platform: String?
    var architecture: String?
    var defaultCwd: String?
    var workingDirs: [DeviceWorkingDir]
    var online: Bool
    var lastSeen: Date?
    var appVersion: String?

    var displayName: String {
        if let friendly = friendlyName?.trimmingCharacters(in: .whitespacesAndNewlines), !friendly.isEmpty {
            return friendly
        }
        if let host = hostname?.trimmingCharacters(in: .whitespacesAndNewlines), !host.isEmpty {
            return host
        }
        return String(deviceId.prefix(8))
    }

    init(
        deviceId: String,
        userId: String? = nil,
        scope: String? = nil,
        hostname: String? = nil,
        friendlyName: String? = nil,
        platform: String? = nil,
        architecture: String? = nil,
        defaultCwd: String? = nil,
        workingDirs: [DeviceWorkingDir] = [],
        online: Bool = false,
        lastSeen: Date? = nil,
        appVersion: String? = nil
    ) {
        self.deviceId = deviceId
        self.userId = userId
        self.scope = scope
        self.hostname = hostname
        self.friendlyName = friendlyName
        self.platform = platform
        self.architecture = architecture
        self.defaultCwd = defaultCwd
        self.workingDirs = workingDirs
        self.online = online
        self.lastSeen = lastSeen
        self.appVersion = appVersion
    }

    private enum CodingKeys: String, CodingKey {
        case deviceId, id, userId, scope, hostname, friendlyName, platform, architecture
        case defaultCwd, workingDirs, online
        case lastSeen, lastSeenAt
        case appVersion, metadata
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.deviceId = try container.decodeIfPresent(String.self, forKey: .deviceId)
            ?? container.decodeIfPresent(String.self, forKey: .id)
            ?? ""
        self.userId = try? container.decodeIfPresent(String.self, forKey: .userId)
        self.scope = try? container.decodeIfPresent(String.self, forKey: .scope)
        self.hostname = try container.decodeIfPresent(String.self, forKey: .hostname)
        self.friendlyName = try container.decodeIfPresent(String.self, forKey: .friendlyName)
        self.platform = try container.decodeIfPresent(String.self, forKey: .platform)
        self.architecture = try container.decodeIfPresent(String.self, forKey: .architecture)
        self.defaultCwd = try container.decodeIfPresent(String.self, forKey: .defaultCwd)
        self.workingDirs = (try? container.decodeIfPresent([DeviceWorkingDir].self, forKey: .workingDirs)) ?? []
        self.online = try container.decodeIfPresent(Bool.self, forKey: .online) ?? false
        self.lastSeen = (try? container.decodeIfPresent(Date.self, forKey: .lastSeen))
            ?? (try? container.decodeIfPresent(Date.self, forKey: .lastSeenAt))
        let metadata = try? container.decodeIfPresent(JSONValue.self, forKey: .metadata)
        self.appVersion = try container.decodeIfPresent(String.self, forKey: .appVersion)
            ?? metadata?["appVersion"]?.stringValue
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(deviceId, forKey: .deviceId)
        try container.encodeIfPresent(userId, forKey: .userId)
        try container.encodeIfPresent(scope, forKey: .scope)
        try container.encodeIfPresent(hostname, forKey: .hostname)
        try container.encodeIfPresent(friendlyName, forKey: .friendlyName)
        try container.encodeIfPresent(platform, forKey: .platform)
        try container.encodeIfPresent(architecture, forKey: .architecture)
        try container.encodeIfPresent(defaultCwd, forKey: .defaultCwd)
        try container.encode(workingDirs, forKey: .workingDirs)
        try container.encode(online, forKey: .online)
        try container.encodeIfPresent(lastSeen, forKey: .lastSeen)
        try container.encodeIfPresent(appVersion, forKey: .appVersion)
    }
}

struct DeviceRunningSummary: Codable, Hashable, Sendable, Identifiable {
    var id: String { deviceId }
    var deviceId: String
    var count: Int

    init(deviceId: String, count: Int) {
        self.deviceId = deviceId
        self.count = count
    }
}

struct DeviceActivity: Codable, Hashable, Sendable {
    var runningTopics: [TopicItem]
    var scannedAgentNames: [String]

    init(runningTopics: [TopicItem] = [], scannedAgentNames: [String] = []) {
        self.runningTopics = runningTopics
        self.scannedAgentNames = scannedAgentNames
    }

    private enum CodingKeys: String, CodingKey {
        case runningTopics, scannedAgentNames, agents
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.runningTopics = (try? container.decodeIfPresent([TopicItem].self, forKey: .runningTopics)) ?? []
        if let names = try? container.decodeIfPresent([String].self, forKey: .scannedAgentNames) {
            self.scannedAgentNames = names
        } else if let agents = try? container.decodeIfPresent([JSONValue].self, forKey: .agents) {
            self.scannedAgentNames = agents.compactMap {
                $0.stringValue ?? $0["title"]?.stringValue ?? $0["name"]?.stringValue ?? $0["agentName"]?.stringValue
            }
        } else {
            self.scannedAgentNames = []
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(runningTopics, forKey: .runningTopics)
        try container.encode(scannedAgentNames, forKey: .scannedAgentNames)
    }
}

struct GitFileChange: Codable, Hashable, Sendable, Identifiable {
    var id: String { path }
    var path: String
    var status: String
    var additions: Int
    var deletions: Int
    var staged: Bool

    var fileName: String {
        (path as NSString).lastPathComponent
    }

    var directoryPath: String {
        let d = (path as NSString).deletingLastPathComponent
        return d == "." ? "" : d
    }

    init(
        path: String,
        status: String = "M",
        additions: Int = 0,
        deletions: Int = 0,
        staged: Bool = false
    ) {
        self.path = path
        self.status = status
        self.additions = additions
        self.deletions = deletions
        self.staged = staged
    }

    private enum CodingKeys: String, CodingKey {
        case path, file, status, code, additions, deletions, staged
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.path = try container.decodeIfPresent(String.self, forKey: .path)
            ?? container.decodeIfPresent(String.self, forKey: .file)
            ?? ""
        self.status = try container.decodeIfPresent(String.self, forKey: .status)
            ?? container.decodeIfPresent(String.self, forKey: .code)
            ?? "M"
        self.additions = (try? container.decodeIfPresent(Int.self, forKey: .additions)) ?? 0
        self.deletions = (try? container.decodeIfPresent(Int.self, forKey: .deletions)) ?? 0
        self.staged = (try? container.decodeIfPresent(Bool.self, forKey: .staged)) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(path, forKey: .path)
        try container.encode(status, forKey: .status)
        try container.encode(additions, forKey: .additions)
        try container.encode(deletions, forKey: .deletions)
        try container.encode(staged, forKey: .staged)
    }
}

struct GitStatusSummary: Codable, Hashable, Sendable {
    var branch: String?
    var isClean: Bool
    var ahead: Int
    var behind: Int
    var files: [GitFileChange]

    init(
        branch: String? = nil,
        isClean: Bool = true,
        ahead: Int = 0,
        behind: Int = 0,
        files: [GitFileChange] = []
    ) {
        self.branch = branch
        self.isClean = isClean
        self.ahead = ahead
        self.behind = behind
        self.files = files
    }
}

struct RemoteDirectoryEntry: Codable, Hashable, Sendable, Identifiable {
    var id: String { relativePath }
    var name: String
    var relativePath: String
    var isDirectory: Bool
    var size: Int64?
    var modifiedAt: Date?

    init(
        name: String,
        relativePath: String,
        isDirectory: Bool,
        size: Int64? = nil,
        modifiedAt: Date? = nil
    ) {
        self.name = name
        self.relativePath = relativePath
        self.isDirectory = isDirectory
        self.size = size
        self.modifiedAt = modifiedAt
    }

    private enum CodingKeys: String, CodingKey {
        case name, relativePath, path, isDirectory, type, kind, size, modifiedAt, mtime
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rel = try container.decodeIfPresent(String.self, forKey: .relativePath)
            ?? container.decodeIfPresent(String.self, forKey: .path)
            ?? ""
        let rawName = try container.decodeIfPresent(String.self, forKey: .name)
        let derivedName = rawName?.isEmpty == false ? rawName! : (rel as NSString).lastPathComponent
        self.name = derivedName
        self.relativePath = rel.isEmpty ? derivedName : rel
        if let dir = try? container.decodeIfPresent(Bool.self, forKey: .isDirectory) {
            self.isDirectory = dir
        } else {
            let kind = (try? container.decodeIfPresent(String.self, forKey: .type))
                ?? (try? container.decodeIfPresent(String.self, forKey: .kind))
                ?? ""
            self.isDirectory = kind == "directory" || kind == "dir"
        }
        self.size = try? container.decodeIfPresent(Int64.self, forKey: .size)
        self.modifiedAt = (try? container.decodeIfPresent(Date.self, forKey: .modifiedAt))
            ?? (try? container.decodeIfPresent(Date.self, forKey: .mtime))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(relativePath, forKey: .relativePath)
        try container.encode(isDirectory, forKey: .isDirectory)
        try container.encodeIfPresent(size, forKey: .size)
        try container.encodeIfPresent(modifiedAt, forKey: .modifiedAt)
    }
}

struct RemoteFilePreview: Codable, Hashable, Sendable {
    var path: String
    var content: String?
    var isBinary: Bool
    var truncated: Bool
    var mimeType: String?
    var base64Data: String?

    init(
        path: String,
        content: String? = nil,
        isBinary: Bool = false,
        truncated: Bool = false,
        mimeType: String? = nil,
        base64Data: String? = nil
    ) {
        self.path = path
        self.content = content
        self.isBinary = isBinary
        self.truncated = truncated
        self.mimeType = mimeType
        self.base64Data = base64Data
    }
}

struct RemoteTerminalSession: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var deviceId: String
    var cwd: String?
    var cols: Int
    var rows: Int

    init(
        id: String,
        deviceId: String,
        cwd: String? = nil,
        cols: Int = 80,
        rows: Int = 24
    ) {
        self.id = id
        self.deviceId = deviceId
        self.cwd = cwd
        self.cols = cols
        self.rows = rows
    }
}

struct TerminalReadResult: Codable, Hashable, Sendable {
    var output: String
    var cursor: Int
    var closed: Bool

    init(output: String = "", cursor: Int = 0, closed: Bool = false) {
        self.output = output
        self.cursor = cursor
        self.closed = closed
    }
}

struct RemoteTunnelInfo: Codable, Hashable, Sendable, Identifiable {
    var id: String { slug }
    var slug: String
    var port: Int
    var url: String?

    init(slug: String, port: Int, url: String? = nil) {
        self.slug = slug
        self.port = port
        self.url = url
    }
}
