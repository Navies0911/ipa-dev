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
}
