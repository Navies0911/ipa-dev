import XCTest
@testable import LobeChamber

final class MessageNormalizerTests: XCTestCase {
    func testNormalizesTreeWithToolContinuationAndAccumulatesUsage() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        let messages = [
            ChatMessage(id: "u1", role: "user", content: "Run calc", createdAt: t0),
            ChatMessage(
                id: "a1",
                role: "assistant",
                content: "...",
                createdAt: t0.addingTimeInterval(1),
                parentId: "u1",
                tools: [MessageToolCall(id: "tc1", identifier: "workspace", apiName: "safe_calc", arguments: "{\"expr\":\"2+2\"}")],
                usage: MessageUsage(totalInputTokens: 100, totalOutputTokens: 20, totalTokens: 120, cost: 0.001)
            ),
            ChatMessage(
                id: "tool1",
                role: "tool",
                content: "{\"result\":4,\"download_url\":\"https://s3.example.com/bucket/exports/report.pdf?X-Amz-Signature=abc\"}",
                createdAt: t0.addingTimeInterval(2),
                parentId: "a1",
                toolCallId: "tc1"
            ),
            ChatMessage(
                id: "a2",
                role: "assistant",
                content: "The answer is 4.",
                createdAt: t0.addingTimeInterval(3),
                parentId: "tool1",
                usage: MessageUsage(totalInputTokens: 150, totalOutputTokens: 10, totalTokens: 160, cost: 0.002)
            ),
        ]

        let turns = MessageNormalizer.normalize(messages)
        XCTAssertEqual(turns.count, 2)
        XCTAssertEqual(turns[0].role, "user")
        XCTAssertEqual(turns[1].role, "assistant")
        XCTAssertEqual(turns[1].content, "The answer is 4.")
        XCTAssertEqual(turns[1].tools.count, 1)
        XCTAssertEqual(turns[1].tools[0].status, .done)
        XCTAssertEqual(turns[1].usage?.totalTokens, 280)
        XCTAssertEqual(turns[1].sourceMessageIds, ["a1", "tool1", "a2"])

        let exports = MessageNormalizer.extractExportedFiles(from: turns)
        XCTAssertEqual(exports.count, 1)
        XCTAssertEqual(exports[0].name, "report.pdf")
        XCTAssertFalse(exports[0].url?.hasSuffix("\\") ?? true)
    }

    func testBranchSelectionRespectsActiveBranchIndex() {
        let t0 = Date(timeIntervalSince1970: 2_000)
        let messages = [
            ChatMessage(id: "u1", role: "user", content: "Hello", createdAt: t0, activeBranchIndex: 0),
            ChatMessage(id: "a1", role: "assistant", content: "First reply", createdAt: t0.addingTimeInterval(1), parentId: "u1"),
            ChatMessage(id: "a2", role: "assistant", content: "Second reply", createdAt: t0.addingTimeInterval(2), parentId: "u1"),
        ]

        let turns = MessageNormalizer.normalize(messages)
        XCTAssertEqual(turns.count, 2)
        XCTAssertEqual(turns[1].content, "First reply")
        XCTAssertEqual(turns[1].branchHolderId, "u1")
        XCTAssertEqual(turns[1].branchIndex, 0)
        XCTAssertEqual(turns[1].branchCount, 2)
    }

    func testFlattensAssistantGroup() {
        let group = ChatMessage(
            id: "g1",
            role: "assistantGroup",
            content: "",
            children: [
                ChatMessage(id: "c1", role: "assistant", content: "Part 1"),
                ChatMessage(id: "c2", role: "assistant", content: "Part 2"),
            ]
        )
        let turns = MessageNormalizer.normalize([group])
        XCTAssertEqual(turns.count, 1)
        XCTAssertEqual(turns[0].content, "Part 1\n\nPart 2")
    }

    func testDefaultsRootBranchToLatestAndSupportsAllowPendingBranch() {
        let t0 = Date(timeIntervalSince1970: 3_000)
        let roots = [
            ChatMessage(id: "u1", role: "user", content: "Old root", createdAt: t0),
            ChatMessage(id: "a1", role: "assistant", content: "Old reply", createdAt: t0.addingTimeInterval(1), parentId: "u1"),
            ChatMessage(id: "u2", role: "user", content: "Latest root", createdAt: t0.addingTimeInterval(10), activeBranchIndex: 1),
            ChatMessage(id: "a2", role: "assistant", content: "First reply on latest", createdAt: t0.addingTimeInterval(11), parentId: "u2"),
        ]

        // Default rootBranchIndex picks the latest root (index 1)
        let latest = MessageNormalizer.normalize(roots)
        XCTAssertEqual(latest.count, 2)
        XCTAssertEqual(latest[0].id, "u2")
        XCTAssertEqual(latest[0].branchIndex, 1)
        XCTAssertEqual(latest[0].branchCount, 2)
        XCTAssertEqual(latest[1].id, "a2")

        // Explicit rootBranchIndex 0 selects the older root
        let older = MessageNormalizer.normalize(roots, rootBranchIndex: 0)
        XCTAssertEqual(older.first?.id, "u1")

        // allowPendingBranch hides existing reply when activeBranchIndex >= children.count
        let pending = MessageNormalizer.normalize(roots, allowPendingBranch: true)
        XCTAssertEqual(pending.count, 1)
        XCTAssertEqual(pending[0].id, "u2")
    }

    func testExtractsSizeBytesDownloadURLAndMCPImagesIntoTurn() {
        let t0 = Date(timeIntervalSince1970: 4_000)
        let messages = [
            ChatMessage(id: "u1", role: "user", content: "Generate assets", createdAt: t0),
            ChatMessage(
                id: "a1",
                role: "assistant",
                content: "Done.",
                createdAt: t0.addingTimeInterval(1),
                parentId: "u1",
                tools: [
                    MessageToolCall(id: "tc1", identifier: "workspace", apiName: "generate_chart"),
                    MessageToolCall(id: "tc2", identifier: "workspace", apiName: "export_deck"),
                    MessageToolCall(id: "tc3", identifier: "gen", apiName: "draw"),
                ]
            ),
            ChatMessage(
                id: "tool1",
                role: "tool",
                content: #"{"filename":"chart.png","download_url":"https://cdn.example.com/out/chart.png","size_bytes":4096,"content_type":"image/png"}"#,
                createdAt: t0.addingTimeInterval(2),
                parentId: "a1",
                toolCallId: "tc1"
            ),
            ChatMessage(
                id: "tool2",
                role: "tool",
                content: #"{"filename":"deck.pptx","download_url":"https://cdn.example.com/out/deck.pptx","size_bytes":98765}"#,
                createdAt: t0.addingTimeInterval(3),
                parentId: "a1",
                toolCallId: "tc2"
            ),
            ChatMessage(
                id: "tool3",
                role: "tool",
                content: "Generated https://api.example.com/mcp/gen/image/files/a.png?sig=123 and /mcp/gen/image/files/b.webp",
                createdAt: t0.addingTimeInterval(4),
                parentId: "a1",
                toolCallId: "tc3"
            ),
        ]

        let turns = MessageNormalizer.normalize(messages)
        XCTAssertEqual(turns.count, 2)
        let assistant = turns[1]

        // Raster images extracted & deduplicated (no duplicate relative /mcp/... from full URL)
        let imageURLs = assistant.exportedImages.map(\.url)
        XCTAssertEqual(imageURLs.count, 3)
        XCTAssertTrue(imageURLs.contains("https://cdn.example.com/out/chart.png"))
        XCTAssertTrue(imageURLs.contains("https://api.example.com/mcp/gen/image/files/a.png?sig=123"))
        XCTAssertTrue(imageURLs.contains("/mcp/gen/image/files/b.webp"))

        // Non-image files carry size_bytes and exclude raster images
        XCTAssertEqual(assistant.exportedFiles.count, 1)
        XCTAssertEqual(assistant.exportedFiles[0].name, "deck.pptx")
        XCTAssertEqual(assistant.exportedFiles[0].size, 98_765)

        // Aggregate extractExportedFiles preserves size_bytes on both
        let allExports = MessageNormalizer.extractExportedFiles(from: turns)
        XCTAssertEqual(allExports.first(where: { $0.name == "chart.png" })?.size, 4_096)
        XCTAssertEqual(allExports.first(where: { $0.name == "deck.pptx" })?.size, 98_765)
    }
}
