import XCTest
@testable import LobeChamber

final class TopicNamingAndGroupingTests: XCTestCase {
    func testPlaceholderTitleStripsMarkdownAndNestedPrefixes() {
        XCTAssertEqual(TopicNaming.placeholderTitle(from: ""), "新对话")
        XCTAssertEqual(TopicNaming.placeholderTitle(from: "> - **修复** [登录](https://example.com) 问题"), "修复 登录 问题")
        XCTAssertEqual(TopicNaming.placeholderTitle(from: "帮我看下\n```swift\nlet a = 1\n```\n报错"), "帮我看下 [代码] 报错")
        XCTAssertEqual(TopicNaming.placeholderTitle(from: "This is a very long English prompt that exceeds the limit", maxLength: 15), "This is a very…")
    }

    func testGreetingOrFillerDetection() {
        XCTAssertTrue(TopicNaming.isGreetingOrFiller(""))
        XCTAssertTrue(TopicNaming.isGreetingOrFiller("你好！"))
        XCTAssertTrue(TopicNaming.isGreetingOrFiller("Hi!!!"))
        XCTAssertTrue(TopicNaming.isGreetingOrFiller("ok"))
        XCTAssertTrue(TopicNaming.isGreetingOrFiller("继续"))
        XCTAssertTrue(TopicNaming.isGreetingOrFiller("123"))
        XCTAssertTrue(TopicNaming.isGreetingOrFiller("👍"))

        XCTAssertFalse(TopicNaming.isGreetingOrFiller("帮我写一个 Swift 排序函数"))
        XCTAssertFalse(TopicNaming.isGreetingOrFiller("Explain SQLite WAL mode"))
    }

    func testCleanGeneratedTitle() {
        let raw = "<think>internal reasoning</think>\n标题：「Swift 并发排查指南」。"
        XCTAssertEqual(TopicNaming.cleanGeneratedTitle(raw), "Swift 并发排查指南")
        XCTAssertEqual(TopicNaming.cleanGeneratedTitle("新对话"), "")
        XCTAssertEqual(TopicNaming.cleanGeneratedTitle("  \"Fix auth cookie rotation\"! "), "Fix auth cookie rotation")
    }

    func testUploadPathnameSanitization() {
        XCTAssertEqual(TopicNaming.sanitizeUploadExtension("photo.HEIC"), "heic")
        XCTAssertEqual(TopicNaming.sanitizeUploadExtension("report.tar.gz"), "gz")
        XCTAssertEqual(TopicNaming.sanitizeUploadExtension("weird.p!@#df"), "pdf")
        XCTAssertEqual(TopicNaming.sanitizeUploadExtension("noext"), "bin")
        XCTAssertEqual(TopicNaming.sanitizeUploadExtension(".hidden"), "bin")
        XCTAssertEqual(TopicNaming.sanitizeUploadExtension("a.abcdefghijklmnopqrstuvwxyz"), "abcdefghijklmnop")

        let hex = String(repeating: "a1", count: 32)
        let date = Date(timeIntervalSince1970: 1_797_465_600) // 2026-12-17T00:00:00Z
        let path = TopicNaming.makeUploadPathname(sha256Hex: hex, filename: "my doc.PDF", date: date)
        XCTAssertEqual(path, "files/2026-12-17/\(hex).pdf")
    }

    func testResolveFastHelperModelPriority() {
        let models = [
            ModelItem(id: "pro-model", displayName: "Pro", providerId: "prov-a"),
            ModelItem(id: "mini-model", displayName: "Mini Fast", providerId: "prov-a"),
        ]
        let userState = UserState(topicSystemModel: "sys-topic", topicSystemProvider: "prov-sys")

        // 1. User settings override wins
        let overrideSettings = AppSettings(fastModelOverrideId: "custom-fast", fastProviderOverrideId: "prov-custom")
        let r1 = TopicNaming.resolveFastHelperModel(userState: userState, settings: overrideSettings, models: models)
        XCTAssertEqual(r1?.provider, "prov-custom")
        XCTAssertEqual(r1?.model, "custom-fast")

        // 2. Otherwise userState.systemAgent.topic
        let defaultSettings = AppSettings()
        let r2 = TopicNaming.resolveFastHelperModel(userState: userState, settings: defaultSettings, models: models)
        XCTAssertEqual(r2?.provider, "prov-sys")
        XCTAssertEqual(r2?.model, "sys-topic")

        // 3. Otherwise first enabled flash/mini/fast chat model
        let r3 = TopicNaming.resolveFastHelperModel(userState: nil, settings: defaultSettings, models: models)
        XCTAssertEqual(r3?.provider, "prov-a")
        XCTAssertEqual(r3?.model, "mini-model")
    }

    func testGroupByStatusBucketsDraftsAndDeduplication() {
        let now = Date()
        let topics = [
            TopicItem(id: "t_wait", title: "Wait", status: .waitingForHuman, updatedAt: now),
            TopicItem(id: "t_run", title: "Run", status: .active, updatedAt: now),
            TopicItem(id: "t_unread", title: "Unread", status: .unread, updatedAt: now),
            TopicItem(id: "t_fail", title: "Fail", status: .failed, updatedAt: now),
            TopicItem(id: "t_pin", title: "Pin", favorite: true, status: .completed, updatedAt: now),
            TopicItem(id: "t_recent", title: "Recent", status: .completed, updatedAt: now.addingTimeInterval(-60)),
            TopicItem(id: "t_recent", title: "Duplicate", status: .completed, updatedAt: now),
        ]

        let liveRuns: [String: LiveRunState] = [
            "t_run": LiveRunState(runKey: "t_run", operationId: "op_1", topicId: "t_run", agentId: "a1", status: .running, startedAt: now),
            "draft-1": LiveRunState(runKey: "draft-1", agentId: "a1", promptPreview: "新建一个测试任务", status: .connecting, startedAt: now.addingTimeInterval(10)),
            "draft-done": LiveRunState(runKey: "draft-done", agentId: "a1", promptPreview: "Finished", status: .completed, startedAt: now),
        ]

        let sections = TopicGrouping.groupByStatus(topics: topics, liveRuns: liveRuns)
        XCTAssertEqual(sections.map(\.bucket), [.attention, .running, .unread, .failed, .pinned, .recent])

        let runningIds = sections.first(where: { $0.bucket == .running })?.items.map(\.id) ?? []
        XCTAssertEqual(runningIds, ["draft-1", "t_run"])

        let recentIds = sections.first(where: { $0.bucket == .recent })?.items.map(\.id) ?? []
        XCTAssertEqual(recentIds, ["t_recent"])
    }

    func testActivityDotsAndMergeTopicLists() {
        let now = Date()
        let topics = [
            TopicItem(id: "t1", title: "A", status: .unread, updatedAt: now),
            TopicItem(id: "t2", title: "B", status: .failed, updatedAt: now),
        ]
        let dots = TopicGrouping.activityDots(
            for: topics,
            liveRuns: ["t3": LiveRunState(runKey: "t3", topicId: "t3", agentId: "a1", status: .running)]
        )
        XCTAssertFalse(dots.hasAttention)
        XCTAssertFalse(dots.hasRunning)
        XCTAssertTrue(dots.hasUnread)
        XCTAssertTrue(dots.hasFailed)
        XCTAssertFalse(dots.isEmpty)

        // mergeTopicLists keeps runningOperation & agentId & protected title
        let agentTopics = [
            TopicItem(id: "t1", title: "Old", agentId: "a1", metadata: TopicMetadata(runningOperation: nil)),
        ]
        let recentTopics = [
            TopicItem(
                id: "t1",
                title: "Stale",
                agentId: nil,
                metadata: TopicMetadata(runningOperation: RunningOperationMeta(operationId: "op_9", status: "running"))
            ),
        ]
        let merged = TopicGrouping.mergeTopicLists(
            agentTopics: agentTopics,
            recentTopics: recentTopics,
            protectedTitles: ["t1": (title: "Fresh AI Title", expiresAt: now.addingTimeInterval(20))],
            now: now
        )
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].title, "Fresh AI Title")
        XCTAssertEqual(merged[0].agentId, "a1")
        XCTAssertEqual(merged[0].metadata?.runningOperation?.operationId, "op_9")
    }
}
