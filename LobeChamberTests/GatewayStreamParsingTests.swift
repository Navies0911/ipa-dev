import XCTest
@testable import LobeChamber

final class GatewayStreamParsingTests: XCTestCase {
    func testDeriveWebSocketBaseURL() {
        XCTAssertEqual(
            GatewayStreamClient.deriveWebSocketBaseURL(from: "https://agent.example.com/"),
            "wss://agent.example.com"
        )
        XCTAssertEqual(
            GatewayStreamClient.deriveWebSocketBaseURL(from: "https://agent.example.com///"),
            "wss://agent.example.com"
        )
        XCTAssertEqual(
            GatewayStreamClient.deriveWebSocketBaseURL(from: "http://127.0.0.1:8787/"),
            "ws://127.0.0.1:8787"
        )
        XCTAssertEqual(
            GatewayStreamClient.deriveWebSocketBaseURL(from: "wss://agent.example.com"),
            "wss://agent.example.com"
        )
        XCTAssertNil(GatewayStreamClient.deriveWebSocketBaseURL(from: nil))
        XCTAssertNil(GatewayStreamClient.deriveWebSocketBaseURL(from: "   "))
        XCTAssertNil(GatewayStreamClient.deriveWebSocketBaseURL(from: "agent.example.com"))
    }

    func testFiltersByOperationIdAndSubagent() {
        var parser = GatewayStreamParser(operationId: "op_mine")

        let otherOp = parser.parseFrame(#"{"type":"agent_event","operationId":"op_other","event":{"type":"stream_chunk","data":{"chunkType":"text","content":"nope"}}}"#)
        XCTAssertTrue(otherOp.events.isEmpty)

        let subagent = parser.parseFrame(#"{"type":"agent_event","operationId":"op_mine","event":{"type":"stream_chunk","data":{"subagent":true,"chunkType":"text","content":"hidden"}}}"#)
        XCTAssertTrue(subagent.events.isEmpty)
    }

    func testHandshakeAndAuthRefreshActions() {
        var parser = GatewayStreamParser(operationId: "op_1")

        let ready = parser.parseFrame(#"{"type":"ready"}"#)
        XCTAssertEqual(ready.events, [.connected(protocolVersion: 2)])
        XCTAssertEqual(ready.action, .sendSubscribe(lastEventId: nil))

        _ = parser.parseFrame(#"{"type":"agent_event","id":"1700-1","event":{"type":"stream_chunk","data":{"chunkType":"text","content":"hi"}}}"#)

        let expired = parser.parseFrame(#"{"type":"auth_expired"}"#)
        XCTAssertEqual(expired.action, .refreshTokenAndReconnect)

        let unauthErr = parser.parseFrame(#"{"type":"error","code":"UNAUTHORIZED"}"#)
        XCTAssertEqual(unauthErr.action, .refreshTokenAndReconnect)

        let v1Ready = parser.parseFrame(#"{"type":"auth_success"}"#)
        XCTAssertEqual(v1Ready.events, [.connected(protocolVersion: 1)])
        XCTAssertEqual(v1Ready.action, .sendResume(lastEventId: "1700-1"))
    }

    func testSnapshotSeqOrderingAndResetAcrossStepsAndReconnect() {
        var parser = GatewayStreamParser(operationId: "op_seq")

        // Step 0: accept seq 1, ignore stale seq 0? Wait: seq 0 after seq 1 resets; stale seq 1 after seq 2 is ignored!
        let c1 = parser.parseFrame(#"{"type":"agent_event","event":{"type":"stream_chunk","stepIndex":0,"data":{"chunkType":"text","content":"Hel","snapshotMode":"replace","snapshotSeq":2}}}"#)
        XCTAssertEqual(c1.events, [.step(0), .text("Hel", replace: true)])

        let stale = parser.parseFrame(#"{"type":"agent_event","event":{"type":"stream_chunk","stepIndex":0,"data":{"chunkType":"text","content":"He","snapshotMode":"replace","snapshotSeq":1}}}"#)
        XCTAssertEqual(stale.events, [.step(0)])

        // Step 1 starts: snapshotSeq resets so seq 1 is accepted again
        let step1 = parser.parseFrame(#"{"type":"agent_event","event":{"type":"stream_chunk","stepIndex":1,"data":{"chunkType":"text","content":"Next","snapshotMode":"replace","snapshotSeq":1}}}"#)
        XCTAssertEqual(step1.events, [.step(1), .text("Next", replace: true)])

        // Advance to seq 5 then reconnect ('ready') -> resets snapshotSeq so seq 1 is accepted
        _ = parser.parseFrame(#"{"type":"agent_event","event":{"type":"stream_chunk","stepIndex":1,"data":{"chunkType":"text","content":"Next step","snapshotMode":"replace","snapshotSeq":5}}}"#)
        _ = parser.parseFrame(#"{"type":"ready"}"#)
        let afterReconnect = parser.parseFrame(#"{"type":"agent_event","event":{"type":"stream_chunk","stepIndex":1,"data":{"chunkType":"text","content":"Recovered","snapshotMode":"replace","snapshotSeq":1}}}"#)
        XCTAssertEqual(afterReconnect.events, [.step(1), .text("Recovered", replace: true)])
    }

    func testToolLifecycleAndRuntimeEnd() {
        var parser = GatewayStreamParser(operationId: "op_tool")

        let start = parser.parseFrame(#"{"type":"agent_event","event":{"type":"tool_start","data":{"toolCallId":"tc_1","toolCalling":{"id":"tc_1","identifier":"workspace","apiName":"run_python","arguments":"{\"code\":\"1+1\"}"}}}}"#)
        XCTAssertEqual(start.events.count, 1)
        if case .toolUpdate(let tool) = start.events[0] {
            XCTAssertEqual(tool.id, "tc_1")
            XCTAssertEqual(tool.apiName, "run_python")
            XCTAssertEqual(tool.status, .running)
        } else {
            XCTFail("Expected toolUpdate")
        }

        let end = parser.parseFrame(#"{"type":"agent_event","event":{"type":"tool_end","data":{"toolCallId":"tc_1","isSuccess":false,"result":"SyntaxError"}}}"#)
        XCTAssertEqual(end.events.count, 2)
        if case .toolUpdate(let tool) = end.events[0] {
            XCTAssertEqual(tool.status, .error)
            XCTAssertEqual(tool.result, "SyntaxError")
        } else {
            XCTFail("Expected toolUpdate")
        }
        XCTAssertEqual(end.events[1], .syncNeeded)

        let done = parser.parseFrame(#"{"type":"agent_event","event":{"type":"agent_runtime_end","data":{"reason":"finished"}}}"#)
        XCTAssertEqual(done.events, [.completed(reason: "finished")])
        XCTAssertEqual(done.action, .closeAndFinish)
    }

    func testOperationStatusNeverCompletesOnIdleAndDeduplicatesWaitingForHuman() {
        var parser = GatewayStreamParser(operationId: "op_poll")

        for initial in ["idle", "pending", "created"] {
            let out = parser.evaluateOperationStatus(
                OperationStatusResponse(isCompleted: false, hasError: false, isActive: false, stateStatus: initial)
            )
            XCTAssertNil(out.action, "Status '\(initial)' must not complete the stream")
        }

        // First waiting_for_human emits .needsHumanInput
        let wait1 = parser.evaluateOperationStatus(
            OperationStatusResponse(isActive: false, needsHumanInput: true, stateStatus: "waiting_for_human")
        )
        XCTAssertEqual(wait1.events, [.needsHumanInput])
        XCTAssertNil(wait1.action)

        // Repeated polls while still waiting must NOT spam .needsHumanInput
        let wait2 = parser.evaluateOperationStatus(
            OperationStatusResponse(isActive: false, needsHumanInput: true, stateStatus: "waiting_for_human")
        )
        XCTAssertTrue(wait2.events.isEmpty)

        // Transition back to running, then done
        _ = parser.evaluateOperationStatus(
            OperationStatusResponse(isActive: true, needsHumanInput: false, stateStatus: "running")
        )
        let done = parser.evaluateOperationStatus(
            OperationStatusResponse(isCompleted: true, isActive: false, stateStatus: "done")
        )
        XCTAssertEqual(done.events, [.completed(reason: "done")])
        XCTAssertEqual(done.action, .closeAndFinish)
    }

    func testRuntimeEndErrorCanceledAndQuickPoll() {
        var parser = GatewayStreamParser(operationId: "op_err")
        let errEnd = parser.parseFrame(#"{"type":"agent_event","event":{"type":"agent_runtime_end","data":{"reason":"error","reasonDetail":"Request timed out."}}}"#)
        XCTAssertEqual(errEnd.events, [.failed(message: "Request timed out.")])
        XCTAssertEqual(errEnd.action, .closeAndFinish)

        var cancelParser = GatewayStreamParser(operationId: "op_cancel")
        let c1 = cancelParser.evaluateOperationStatus(
            OperationStatusResponse(isCompleted: false, isActive: false, stateStatus: "canceled")
        )
        XCTAssertEqual(c1.events, [.completed(reason: "canceled")])
        XCTAssertEqual(c1.action, .closeAndFinish)

        let c2 = cancelParser.parseFrame(#"{"type":"status_change","status":"cancelled"}"#)
        XCTAssertEqual(c2.events, [.completed(reason: "cancelled")])
        XCTAssertEqual(c2.action, .closeAndFinish)

        var stepParser = GatewayStreamParser(operationId: "op_step")
        let finalStep = stepParser.parseFrame(#"{"type":"agent_event","event":{"type":"step_complete","data":{"nextStepScheduled":false,"phase":"execution_complete"}}}"#)
        XCTAssertEqual(finalStep.events, [.syncNeeded])
        XCTAssertEqual(finalStep.action, .scheduleQuickPoll)

        let midStep = stepParser.parseFrame(#"{"type":"agent_event","event":{"type":"step_complete","data":{"nextStepScheduled":true,"phase":"tool_call"}}}"#)
        XCTAssertEqual(midStep.events, [.syncNeeded])
        XCTAssertNil(midStep.action)
    }

    func testStreamingTimingConstants() {
        XCTAssertEqual(GatewayStreamClient.heartbeatIntervalSeconds, 7.5, accuracy: 0.001)
        XCTAssertLessThan(GatewayStreamClient.heartbeatIntervalSeconds, 10.0)
        XCTAssertLessThanOrEqual(GatewayStreamClient.connectWatchdogSeconds, 3.0)
        XCTAssertLessThanOrEqual(GatewayStreamClient.pingTimeoutSeconds, 4.0)
    }

    func testPreferredRecognitionLocales() {
        let normalize: (Locale) -> String = {
            $0.identifier.replacingOccurrences(of: "_", with: "-").lowercased()
        }
        let supported: Set<String> = ["zh-CN", "en-US", "zh-TW", "zh-HK", "en-GB"]

        let zhFirst = SpeechDictationController.preferredRecognitionLocales(
            preferredLanguages: ["zh-Hans-CN", "en-US"],
            supportedIdentifiers: supported
        )
        XCTAssertEqual(zhFirst.map(normalize), ["zh-cn", "en-us"])

        let enFirst = SpeechDictationController.preferredRecognitionLocales(
            preferredLanguages: ["en-US"],
            supportedIdentifiers: supported
        )
        XCTAssertEqual(enFirst.map(normalize), ["en-us", "zh-cn"])

        let underscoreSupported: Set<String> = ["zh_CN", "en_US"]
        let normalized = SpeechDictationController.preferredRecognitionLocales(
            preferredLanguages: ["zh_Hans_CN", "en_GB"],
            supportedIdentifiers: underscoreSupported
        )
        XCTAssertEqual(normalized.map(normalize), ["zh-cn", "en-us"])

        let hant = SpeechDictationController.preferredRecognitionLocales(
            preferredLanguages: ["zh-Hant-HK", "zh-Hant-TW"],
            supportedIdentifiers: supported
        )
        XCTAssertEqual(Array(hant.prefix(2)).map(normalize), ["zh-hk", "zh-tw"])
        XCTAssertTrue(hant.map(normalize).contains("zh-cn"))
        XCTAssertTrue(hant.map(normalize).contains("en-us"))
    }

    func testPickBestTranscription() {
        let picked = SpeechDictationController.pickBestTranscription([
            (localeId: "zh-CN", text: "   ", averageConfidence: 0.99),
            (localeId: "en-US", text: "hello", averageConfidence: 0.62),
            (localeId: "zh-CN", text: " 你好世界 ", averageConfidence: 0.91),
        ])
        XCTAssertEqual(picked?.localeId, "zh-CN")
        XCTAssertEqual(picked?.text, "你好世界")

        let tieLength = SpeechDictationController.pickBestTranscription([
            (localeId: "en-US", text: "hi", averageConfidence: 0.8),
            (localeId: "zh-CN", text: "hello world", averageConfidence: 0.8),
        ])
        XCTAssertEqual(tieLength?.localeId, "zh-CN")
        XCTAssertEqual(tieLength?.text, "hello world")

        let tieOrder = SpeechDictationController.pickBestTranscription([
            (localeId: "zh-CN", text: "abc", averageConfidence: 0.7),
            (localeId: "en-US", text: "xyz", averageConfidence: 0.7),
        ])
        XCTAssertEqual(tieOrder?.localeId, "zh-CN")
        XCTAssertEqual(tieOrder?.text, "abc")

        let empty = SpeechDictationController.pickBestTranscription([
            (localeId: "zh-CN", text: "", averageConfidence: 0.9),
            (localeId: "en-US", text: "\n  ", averageConfidence: 0.5),
        ])
        XCTAssertNil(empty)
    }
}
