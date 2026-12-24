import XCTest
@testable import LobeChamber

final class LocalDatabaseTests: XCTestCase {
    func testTopicsUpsertLoadAndCascadeDelete() async throws {
        let db = try LocalDatabase.makeInMemory()
        let initialSize = await db.databaseSizeBytes()
        XCTAssertEqual(initialSize, 0)

        let now = Date()
        let t1 = TopicItem(id: "t1", title: "First", agentId: "a1", updatedAt: now.addingTimeInterval(-60))
        let t2 = TopicItem(id: "t2", title: "Second", agentId: "a1", updatedAt: now)
        try await db.saveTopics([t1, t2])

        var loaded = try await db.loadTopics()
        XCTAssertEqual(loaded.map(\.id), ["t2", "t1"])

        // Upsert updates existing row
        let t1Updated = TopicItem(id: "t1", title: "First Renamed", agentId: "a1", updatedAt: now.addingTimeInterval(60))
        try await db.saveTopics([t1Updated])
        loaded = try await db.loadTopics()
        XCTAssertEqual(loaded.first?.id, "t1")
        XCTAssertEqual(loaded.first?.title, "First Renamed")

        // Delete cascades messages
        try await db.saveMessages([ChatMessage(id: "m1", role: "user", content: "temp", topicId: "t1")], forTopicId: "t1")
        try await db.deleteTopic(id: "t1")
        let remainingMsgs = try await db.loadMessages(forTopicId: "t1")
        XCTAssertTrue(remainingMsgs.isEmpty)
    }

    func testOfflineSearchSupportsASCIIAndCJKAndClearsCleanly() async throws {
        let db = try LocalDatabase.makeInMemory()
        let now = Date()

        try await db.saveTopics([
            TopicItem(id: "t_swift", title: "Swift Concurrency", updatedAt: now),
            TopicItem(id: "t_zh", title: "部署记录", updatedAt: now),
        ])

        try await db.saveMessages([
            ChatMessage(id: "m1", role: "user", content: "How does GRDB DatabasePool handle WAL mode?", createdAt: now, topicId: "t_swift"),
            ChatMessage(id: "m2", role: "assistant", content: "It allows concurrent readers with a single writer.", createdAt: now.addingTimeInterval(1), topicId: "t_swift"),
        ], forTopicId: "t_swift")

        try await db.saveMessages([
            ChatMessage(id: "m3", role: "user", content: "请帮我排查实时流断线重连时的鉴权刷新问题", createdAt: now, topicId: "t_zh"),
            ChatMessage(id: "m4", role: "assistant", content: "进度已达到 100%_done", createdAt: now.addingTimeInterval(1), topicId: "t_zh"),
        ], forTopicId: "t_zh")

        // ASCII FTS5 prefix match
        let asciiHits = try await db.searchMessagesOffline(query: "DatabasePool")
        XCTAssertEqual(asciiHits.map(\.id), ["m1"])
        XCTAssertEqual(asciiHits.first?.topicTitle, "Swift Concurrency")
        XCTAssertEqual(asciiHits.first?.isOfflineMatch, true)

        // CJK substring LIKE fallback match (mid-sentence without spaces)
        let cjkHits = try await db.searchMessagesOffline(query: "断线重连")
        XCTAssertEqual(cjkHits.map(\.id), ["m3"])
        XCTAssertEqual(cjkHits.first?.topicTitle, "部署记录")

        // Wildcard characters % and _ must be escaped literally
        let wildcardHits = try await db.searchMessagesOffline(query: "100%_done")
        XCTAssertEqual(wildcardHits.map(\.id), ["m4"])

        // Clear removes everything
        try await db.clearAll()
        let afterClearTopics = try await db.loadTopics()
        let afterClearSearch = try await db.searchMessagesOffline(query: "DatabasePool")
        XCTAssertTrue(afterClearTopics.isEmpty)
        XCTAssertTrue(afterClearSearch.isEmpty)
    }

    func testProjectsAndDevicesRoundTrip() async throws {
        let db = try LocalDatabase.makeInMemory()
        let projects = [
            ProjectItem(id: "prj_1", name: "Alpha", status: .active, sortOrder: 1),
            ProjectItem(id: "prj_2", name: "Beta", status: .paused, sortOrder: 0),
        ]
        try await db.saveProjects(projects)
        let loadedProjects = try await db.loadProjects()
        XCTAssertEqual(loadedProjects.map(\.id), ["prj_2", "prj_1"])

        let devices = [
            DeviceItem(deviceId: "dev_offline", hostname: "workstation-a", online: false),
            DeviceItem(deviceId: "dev_online", hostname: "workstation-b", online: true),
        ]
        try await db.saveDevices(devices)
        let loadedDevices = try await db.loadDevices()
        XCTAssertEqual(loadedDevices.first?.deviceId, "dev_online")
    }

    func testCompressedGroupAndEmbeddedToolResultRoundTripInSQLite() async throws {
        let db = try LocalDatabase.makeInMemory()
        let t0 = Date(timeIntervalSince1970: 1_766_510_000)

        let compressedGroup = ChatMessage(
            id: "mg_sql_1",
            role: "compressedGroup",
            content: "Earlier summary",
            createdAt: t0.addingTimeInterval(5),
            topicId: "t_comp",
            lastMessageId: "a1",
            compressedMessages: [
                ChatMessage(id: "u1", role: "user", content: "What is 2+2?", createdAt: t0, topicId: "t_comp"),
                ChatMessage(
                    id: "a1",
                    role: "assistantGroup",
                    content: "",
                    createdAt: t0.addingTimeInterval(1),
                    parentId: "u1",
                    topicId: "t_comp",
                    children: [
                        ChatMessage(
                            id: "a1",
                            role: "assistant",
                            content: "2+2 is 4.",
                            createdAt: t0.addingTimeInterval(1),
                            tools: [
                                MessageToolCall(
                                    id: "tc_sql",
                                    identifier: "workspace",
                                    apiName: "safe_calc",
                                    resultMsgId: "msg_t_sql",
                                    resultContent: "{\"result\":4}",
                                    resultError: nil
                                ),
                            ]
                        ),
                    ]
                ),
            ],
            compressedOmittedIds: [],
            compressedTurnCount: 1
        )
        let followUpUser = ChatMessage(id: "u2", role: "user", content: "Multiply by 3", createdAt: t0.addingTimeInterval(10), parentId: "a1", topicId: "t_comp")
        let followUpAssistant = ChatMessage(id: "a2", role: "assistant", content: "12.", createdAt: t0.addingTimeInterval(11), parentId: "u2", topicId: "t_comp")

        try await db.saveMessages([compressedGroup, followUpUser, followUpAssistant], forTopicId: "t_comp")
        let loaded = try await db.loadMessages(forTopicId: "t_comp")

        XCTAssertEqual(loaded.count, 3)
        XCTAssertEqual(loaded[0].role, "compressedGroup")
        XCTAssertEqual(loaded[0].lastMessageId, "a1")
        XCTAssertEqual(loaded[0].compressedTurnCount, 1)
        XCTAssertEqual(loaded[0].compressedMessages.count, 2)

        let turns = MessageNormalizer.normalize(loaded)
        XCTAssertEqual(turns.map(\.role), ["user", "assistant", "user", "assistant"])
        XCTAssertEqual(turns[0].content, "What is 2+2?")
        XCTAssertEqual(turns[1].content, "2+2 is 4.")
        XCTAssertEqual(turns[1].tools.first?.result, "{\"result\":4}")
        XCTAssertEqual(turns[2].content, "Multiply by 3")
        XCTAssertEqual(turns[3].content, "12.")
    }
}
