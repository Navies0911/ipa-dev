import Foundation
import GRDB

actor LocalDatabase {
    private let dbWriter: any DatabaseWriter
    private let filePath: String?

    private init(dbWriter: any DatabaseWriter, filePath: String?) throws {
        self.dbWriter = dbWriter
        self.filePath = filePath
        try Self.migrator.migrate(dbWriter)
    }

    static func makeDefault() throws -> LocalDatabase {
        let fm = FileManager.default
        let appSupport = try fm.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let dir = appSupport.appendingPathComponent("LobeChamber", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let dbURL = dir.appendingPathComponent("cache.sqlite", isDirectory: false)
        var config = Configuration()
        config.prepareDatabase { db in
            try db.execute(sql: "PRAGMA foreign_keys = ON")
        }
        let pool = try DatabasePool(path: dbURL.path, configuration: config)
        return try LocalDatabase(dbWriter: pool, filePath: dbURL.path)
    }

    static func makeInMemory() throws -> LocalDatabase {
        var config = Configuration()
        config.prepareDatabase { db in
            try db.execute(sql: "PRAGMA foreign_keys = ON")
        }
        let queue = try DatabaseQueue(configuration: config)
        return try LocalDatabase(dbWriter: queue, filePath: nil)
    }

    private static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()

        migrator.registerMigration("v1_initial_cache") { db in
            try db.create(table: "cached_topics") { t in
                t.column("id", .text).primaryKey()
                t.column("title", .text)
                t.column("agentId", .text)
                t.column("projectId", .text)
                t.column("updatedAt", .double).notNull().defaults(to: 0)
                t.column("payload", .text).notNull()
            }
            try db.create(index: "idx_cached_topics_updated", on: "cached_topics", columns: ["updatedAt"])

            try db.create(table: "cached_messages") { t in
                t.column("id", .text).primaryKey()
                t.column("topicId", .text).notNull()
                t.column("agentId", .text)
                t.column("role", .text).notNull()
                t.column("content", .text).notNull()
                t.column("createdAt", .double).notNull().defaults(to: 0)
                t.column("sortOrder", .integer).notNull().defaults(to: 0)
                t.column("payload", .text).notNull()
            }
            try db.create(index: "idx_cached_messages_topic", on: "cached_messages", columns: ["topicId", "sortOrder"])
            try db.create(index: "idx_cached_messages_created", on: "cached_messages", columns: ["createdAt"])

            try db.create(virtualTable: "cached_messages_fts", using: FTS5()) { t in
                t.synchronize(withTable: "cached_messages")
                t.tokenizer = .unicode61()
                t.column("content")
            }

            try db.create(table: "cached_projects") { t in
                t.column("id", .text).primaryKey()
                t.column("name", .text).notNull()
                t.column("sortOrder", .integer).notNull().defaults(to: 0)
                t.column("updatedAt", .double).notNull().defaults(to: 0)
                t.column("payload", .text).notNull()
            }

            try db.create(table: "cached_devices") { t in
                t.column("deviceId", .text).primaryKey()
                t.column("online", .boolean).notNull().defaults(to: false)
                t.column("lastSeen", .double).notNull().defaults(to: 0)
                t.column("payload", .text).notNull()
            }
        }

        return migrator
    }

    private func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            if let date = DateParser.decodeFlexibleDate(from: decoder) {
                return date
            }
            throw DecodingError.dataCorrupted(
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Invalid cached date")
            )
        }
        return decoder
    }

    // MARK: - Topics

    func saveTopics(_ topics: [TopicItem]) throws {
        let encoder = makeEncoder()
        let records = try topics.map { try CachedTopicRecord.from($0, encoder: encoder) }
        try dbWriter.write { db in
            for record in records {
                if try record.exists(db) {
                    try record.update(db)
                } else {
                    try record.insert(db)
                }
            }
        }
    }

    func loadTopics() throws -> [TopicItem] {
        let decoder = makeDecoder()
        return try dbWriter.read { db in
            let records = try CachedTopicRecord
                .order(Column("updatedAt").desc)
                .fetchAll(db)
            return records.compactMap { $0.toModel(decoder: decoder) }
        }
    }

    func deleteTopic(id: String) throws {
        try dbWriter.write { db in
            _ = try CachedTopicRecord.deleteOne(db, key: id)
            _ = try CachedMessageRecord
                .filter(Column("topicId") == id)
                .deleteAll(db)
        }
    }

    // MARK: - Messages

    func saveMessages(_ messages: [ChatMessage], forTopicId topicId: String) throws {
        let encoder = makeEncoder()
        var records: [CachedMessageRecord] = []
        records.reserveCapacity(messages.count)
        var seenIds = Set<String>()
        for (index, message) in messages.enumerated() {
            guard seenIds.insert(message.id).inserted else { continue }
            records.append(try CachedMessageRecord.from(message, topicId: topicId, sortOrder: index, encoder: encoder))
        }
        try dbWriter.write { db in
            _ = try CachedMessageRecord
                .filter(Column("topicId") == topicId)
                .deleteAll(db)
            for record in records {
                if try record.exists(db) {
                    try record.update(db)
                } else {
                    try record.insert(db)
                }
            }
        }
    }

    func loadMessages(forTopicId topicId: String) throws -> [ChatMessage] {
        let decoder = makeDecoder()
        return try dbWriter.read { db in
            let records = try CachedMessageRecord
                .filter(Column("topicId") == topicId)
                .order(Column("sortOrder").asc, Column("createdAt").asc)
                .fetchAll(db)
            return records.compactMap { $0.toModel(decoder: decoder) }
        }
    }

    // MARK: - Projects

    func saveProjects(_ projects: [ProjectItem]) throws {
        let encoder = makeEncoder()
        let records = try projects.enumerated().map { idx, project in
            try CachedProjectRecord.from(project, index: idx, encoder: encoder)
        }
        try dbWriter.write { db in
            _ = try CachedProjectRecord.deleteAll(db)
            for record in records {
                if try record.exists(db) {
                    try record.update(db)
                } else {
                    try record.insert(db)
                }
            }
        }
    }

    func loadProjects() throws -> [ProjectItem] {
        let decoder = makeDecoder()
        return try dbWriter.read { db in
            let records = try CachedProjectRecord
                .order(Column("sortOrder").asc, Column("updatedAt").desc)
                .fetchAll(db)
            return records.compactMap { $0.toModel(decoder: decoder) }
        }
    }

    // MARK: - Devices

    func saveDevices(_ devices: [DeviceItem]) throws {
        let encoder = makeEncoder()
        let records = try devices.map { try CachedDeviceRecord.from($0, encoder: encoder) }
        try dbWriter.write { db in
            _ = try CachedDeviceRecord.deleteAll(db)
            for record in records {
                if try record.exists(db) {
                    try record.update(db)
                } else {
                    try record.insert(db)
                }
            }
        }
    }

    func loadDevices() throws -> [DeviceItem] {
        let decoder = makeDecoder()
        return try dbWriter.read { db in
            let records = try CachedDeviceRecord
                .order(Column("online").desc, Column("lastSeen").desc)
                .fetchAll(db)
            return records.compactMap { $0.toModel(decoder: decoder) }
        }
    }

    // MARK: - Offline Search (FTS5 unicode61 + LIKE fallback for CJK substrings)

    func searchMessagesOffline(query: String, limit: Int = 30) throws -> [MessageSearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, limit > 0 else { return [] }
        let safeLimit = min(200, max(1, limit))

        return try dbWriter.read { db in
            var matched: [CachedMessageRecord] = []
            var seenIds = Set<String>()

            // 1. Primary FTS5 prefix search (fast & BM25-ranked for tokenized ASCII/words)
            if let pattern = FTS5Pattern(matchingAllPrefixesIn: trimmed) {
                let ftsSQL = """
                    SELECT cached_messages.*
                    FROM cached_messages
                    JOIN cached_messages_fts
                      ON cached_messages_fts.rowid = cached_messages.rowid
                     AND cached_messages_fts MATCH ?
                    ORDER BY bm25(cached_messages_fts), cached_messages.createdAt DESC
                    LIMIT ?
                    """
                if let ftsRows = try? CachedMessageRecord.fetchAll(db, sql: ftsSQL, arguments: [pattern, safeLimit]) {
                    for row in ftsRows where seenIds.insert(row.id).inserted {
                        matched.append(row)
                    }
                }
            }

            // 2. Fallback LIKE substring search (handles unsegmented CJK substrings & punctuation)
            if matched.count < safeLimit {
                let escaped = Self.escapeLikePattern(trimmed)
                let likeArg = "%\(escaped)%"
                let remaining = safeLimit - matched.count
                let likeSQL = """
                    SELECT *
                    FROM cached_messages
                    WHERE content LIKE ? ESCAPE '\\'
                    ORDER BY createdAt DESC
                    LIMIT ?
                    """
                let likeRows = try CachedMessageRecord.fetchAll(
                    db,
                    sql: likeSQL,
                    arguments: [likeArg, remaining + matched.count]
                )
                for row in likeRows {
                    if matched.count >= safeLimit { break }
                    if seenIds.insert(row.id).inserted {
                        matched.append(row)
                    }
                }
            }

            // Attach topic titles in a single lookup
            let topicIds = Array(Set(matched.map(\.topicId)))
            var titleByTopicId: [String: String] = [:]
            if !topicIds.isEmpty {
                let topics = try CachedTopicRecord
                    .filter(topicIds.contains(Column("id")))
                    .fetchAll(db)
                for topic in topics {
                    if let title = topic.title, !title.isEmpty {
                        titleByTopicId[topic.id] = title
                    }
                }
            }

            return matched.map { row in
                MessageSearchHit(
                    id: row.id,
                    topicId: row.topicId,
                    topicTitle: titleByTopicId[row.topicId],
                    agentId: row.agentId,
                    role: row.role,
                    content: row.content,
                    createdAt: row.createdAt > 0 ? Date(timeIntervalSince1970: row.createdAt) : nil,
                    isOfflineMatch: true
                )
            }
        }
    }

    private static func escapeLikePattern(_ input: String) -> String {
        input
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }

    // MARK: - Maintenance

    func databaseSizeBytes() -> Int64 {
        guard let filePath else { return 0 }
        let fm = FileManager.default
        let paths = [filePath, "\(filePath)-wal", "\(filePath)-shm"]
        var total: Int64 = 0
        for path in paths {
            if let attrs = try? fm.attributesOfItem(atPath: path),
               let size = attrs[.size] as? NSNumber {
                total += size.int64Value
            }
        }
        return total
    }

    func clearAll() throws {
        try dbWriter.write { db in
            _ = try CachedMessageRecord.deleteAll(db)
            _ = try CachedTopicRecord.deleteAll(db)
            _ = try CachedProjectRecord.deleteAll(db)
            _ = try CachedDeviceRecord.deleteAll(db)
        }
    }
}
