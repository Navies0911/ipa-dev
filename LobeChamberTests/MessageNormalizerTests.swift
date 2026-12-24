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

    func testUnpacksCompressedGroupWithRolelessAssistantGroupChildrenAndEmbeddedToolResults() throws {
        // Reproduces exact LobeHub 2.3.6 compressedGroup payload where:
        // - Top-level user question remains outside compressedGroup
        // - compressedGroup holds assistantGroup whose children omit `role` and embed `tools[].result`
        // - Next child links parentId to the folded tool's `result.id`
        // - Post-compression final assistant reply links parentId to `lastMessageId`
        let json = #"""
        [
          {
            "id": "u1",
            "role": "user",
            "content": "Generate quarterly report PDF",
            "createdAt": "2026-12-23T10:00:00Z"
          },
          {
            "id": "mg_comp_1",
            "role": "compressedGroup",
            "content": "Summary of earlier tool calls",
            "lastMessageId": "a1_step2",
            "compressedTurnCount": 1,
            "compressedOmittedIds": [],
            "createdAt": "2026-12-23T10:00:02Z",
            "compressedMessages": [
              {
                "id": "a1_step1",
                "role": "assistantGroup",
                "parentId": "u1",
                "model": "group/claude-opus-5-6",
                "provider": "magpie",
                "createdAt": "2026-12-23T10:00:01Z",
                "children": [
                  {
                    "id": "a1_step1",
                    "content": "Running report generator...",
                    "tools": [
                      {
                        "id": "call_pdf_1",
                        "identifier": "workspace",
                        "apiName": "generate_pdf",
                        "arguments": "{\"title\":\"Q4\"}",
                        "result": {
                          "id": "msg_tool_folded_1",
                          "content": "{\"filename\":\"q4.pdf\",\"download_url\":\"https://cdn.example.com/exports/q4.pdf\",\"size_bytes\":2048}",
                          "error": null
                        }
                      }
                    ]
                  },
                  {
                    "id": "a1_step2",
                    "parentId": "msg_tool_folded_1",
                    "content": "Intermediate check complete."
                  }
                ]
              }
            ]
          },
          {
            "id": "a1_final",
            "role": "assistant",
            "parentId": "a1_step2",
            "content": "Here is your Q4 report.",
            "createdAt": "2026-12-23T10:00:05Z"
          }
        ]
        """#

        let decoded = try TRPCClient.makeDecoder().decode([ChatMessage].self, from: Data(json.utf8))
        let turns = MessageNormalizer.normalize(decoded)

        XCTAssertEqual(turns.count, 2)
        XCTAssertEqual(turns[0].id, "u1")
        XCTAssertEqual(turns[0].role, "user")
        XCTAssertEqual(turns[0].content, "Generate quarterly report PDF")

        XCTAssertEqual(turns[1].role, "assistant")
        XCTAssertEqual(turns[1].model, "group/claude-opus-5-6")
        XCTAssertEqual(turns[1].tools.count, 1)
        XCTAssertEqual(turns[1].tools[0].id, "call_pdf_1")
        XCTAssertEqual(turns[1].tools[0].status, .done)
        XCTAssertTrue(turns[1].tools[0].result?.contains("q4.pdf") == true)
        XCTAssertTrue(turns[1].content.contains("Running report generator..."))
        XCTAssertTrue(turns[1].content.contains("Intermediate check complete."))
        XCTAssertTrue(turns[1].content.contains("Here is your Q4 report."))
        XCTAssertEqual(turns[1].exportedFiles.map(\.name), ["q4.pdf"])
    }

    func testStitchesMidTurnNullParentAssistantOrphansAndPreservesAllTurns() {
        // Reproduces live topic pattern where LobeHub runtime writes `parentId = nil`
        // on mid-turn assistant continuation steps before a subsequent user turn.
        let t0 = Date(timeIntervalSince1970: 1_766_500_000)

        let compressed = ChatMessage(
            id: "mg_1",
            role: "compressedGroup",
            content: "Compressed history",
            createdAt: t0.addingTimeInterval(20),
            lastMessageId: "a2_part1",
            compressedMessages: [
                ChatMessage(id: "u1", role: "user", content: "Question 1", createdAt: t0),
                ChatMessage(id: "a1", role: "assistant", content: "Answer 1", createdAt: t0.addingTimeInterval(1), parentId: "u1"),
                ChatMessage(id: "u2", role: "user", content: "Question 2", createdAt: t0.addingTimeInterval(10), parentId: "a1"),
                ChatMessage(id: "a2_part1", role: "assistant", content: "Step 1", createdAt: t0.addingTimeInterval(11), parentId: "u2"),
            ]
        )

        let messages: [ChatMessage] = [
            compressed,
            // Mid-turn assistant steps with parentId == nil (orphaned roots!)
            ChatMessage(
                id: "a2_orphan_86",
                role: "assistant",
                content: "Step 2",
                createdAt: t0.addingTimeInterval(30),
                parentId: nil,
                tools: [MessageToolCall(id: "tc_86", identifier: "workspace", apiName: "run_python", resultContent: "ok")]
            ),
            ChatMessage(
                id: "a2_orphan_96",
                role: "assistant",
                content: "Final Answer 2",
                createdAt: t0.addingTimeInterval(35),
                parentId: nil
            ),
            // Turn 3 linked to the last orphan assistant step
            ChatMessage(id: "u3", role: "user", content: "Question 3", createdAt: t0.addingTimeInterval(50), parentId: "a2_orphan_96"),
            ChatMessage(id: "a3", role: "assistant", content: "Answer 3", createdAt: t0.addingTimeInterval(51), parentId: "u3"),
        ]

        let turns = MessageNormalizer.normalize(messages)
        XCTAssertEqual(turns.map(\.role), ["user", "assistant", "user", "assistant", "user", "assistant"])
        XCTAssertEqual(turns[0].content, "Question 1")
        XCTAssertEqual(turns[1].content, "Answer 1")
        XCTAssertEqual(turns[2].content, "Question 2")
        XCTAssertTrue(turns[3].content.contains("Step 1"))
        XCTAssertTrue(turns[3].content.contains("Step 2"))
        XCTAssertTrue(turns[3].content.contains("Final Answer 2"))
        XCTAssertEqual(turns[3].tools.map(\.id), ["tc_86"])
        XCTAssertEqual(turns[3].tools.first?.result, "ok")
        XCTAssertEqual(turns[3].sourceMessageIds, ["a2_part1", "a2_orphan_86", "a2_orphan_96"])
        XCTAssertEqual(turns[4].content, "Question 3")
        XCTAssertEqual(turns[5].content, "Answer 3")
    }

    func testEmbeddedToolErrorThreadFilteringAndRecursiveTreeMutationHelpers() throws {
        let json = #"""
        [
          {
            "id": "mg_err",
            "role": "compressedGroup",
            "content": "summary",
            "compressedMessages": [
              { "id": "u1", "role": "user", "content": "Original Q", "createdAt": "2026-12-23T11:00:00Z" },
              {
                "id": "a1",
                "role": "assistantGroup",
                "parentId": "u1",
                "createdAt": "2026-12-23T11:00:01Z",
                "children": [
                  {
                    "id": "a1",
                    "content": "Tool failed",
                    "tools": [
                      {
                        "id": "tc_err",
                        "identifier": "workspace",
                        "apiName": "run_python",
                        "result": { "id": "t_err", "content": "", "error": { "message": "ZeroDivisionError" } }
                      }
                    ]
                  }
                ]
              },
              { "id": "thr_msg", "role": "user", "content": "Thread side note", "threadId": "thd_123", "parentId": "a1" }
            ]
          }
        ]
        """#

        let decoded = try TRPCClient.makeDecoder().decode([ChatMessage].self, from: Data(json.utf8))
        let turns = MessageNormalizer.normalize(decoded)
        XCTAssertEqual(turns.count, 2)
        XCTAssertEqual(turns[1].tools.first?.status, .error)
        XCTAssertEqual(turns[1].tools.first?.result, "ZeroDivisionError")

        // Thread-scoped message must be filtered out
        XCTAssertFalse(turns.contains(where: { $0.id == "thr_msg" }))

        // Recursive find / update / remove inside compressedMessages
        XCTAssertEqual(MessageNormalizer.findMessage(id: "u1", in: decoded)?.content, "Original Q")
        let edited = MessageNormalizer.updatingMessage(id: "u1", in: decoded) {
            $0.content = "Edited Q"
            $0.activeBranchIndex = 1
        }
        XCTAssertEqual(MessageNormalizer.findMessage(id: "u1", in: edited)?.content, "Edited Q")
        XCTAssertEqual(MessageNormalizer.findMessage(id: "u1", in: edited)?.activeBranchIndex, 1)

        let removed = MessageNormalizer.removingMessages(ids: ["a1"], in: edited)
        XCTAssertNil(MessageNormalizer.findMessage(id: "a1", in: removed))
        XCTAssertNotNil(MessageNormalizer.findMessage(id: "u1", in: removed))
    }
}
