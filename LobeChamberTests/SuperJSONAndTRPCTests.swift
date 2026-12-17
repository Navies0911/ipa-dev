import XCTest
@testable import LobeChamber

final class SuperJSONAndTRPCTests: XCTestCase {
    func testSuperJSONRoundTripPrimitivesAndContainers() throws {
        let fixedDate = Date(timeIntervalSince1970: 1_765_965_600.250)
        let exampleURL = try XCTUnwrap(URL(string: "https://your-lobehub.example.com/chat?x=1"))

        let input: SuperJSONValue = .object([
            "createdAt": .date(fixedDate),
            "missing": .undefined,
            "big": .bigInt("900719925474099312345"),
            "tags": .set([.string("swift"), .string("ios")]),
            "mapping": .map([
                (.string("when"), .date(fixedDate)),
                (.int(2), .string("two")),
            ]),
            "pattern": .regExp(pattern: "foo.*bar", flags: "gi"),
            "link": .url(exampleURL),
            "nanVal": .double(.nan),
            "posInf": .double(.infinity),
            "negInf": .double(-.infinity),
            "negZero": .double(-0.0),
            "nested": .array([
                .object(["d.with.dot": .date(fixedDate)]),
            ]),
        ])

        let serialized = SuperJSON.serialize(input)
        XCTAssertNotNil(serialized.meta)

        let decoded = SuperJSON.deserializeToValue(json: serialized.json, meta: serialized.meta)
        XCTAssertEqual(decoded, input)

        // JSON-safe normalization removes undefined object keys and replaces non-finite numbers with null
        let normalized = SuperJSON.deserialize(json: serialized.json, meta: serialized.meta)
        XCTAssertNil(normalized["missing"])
        XCTAssertEqual(normalized["nanVal"], .null)
        XCTAssertEqual(normalized["posInf"], .null)
        XCTAssertEqual(normalized["negInf"], .null)
        XCTAssertEqual(normalized["big"], .string("900719925474099312345"))
        XCTAssertNotNil(DateParser.parse(normalized["createdAt"]?.stringValue))
    }

    func testSuperJSONReferentialEqualities() {
        let json: JSONValue = .object([
            "shared": .object(["id": .string("n1"), "label": .string("alpha")]),
            "copy": .null,
        ])
        let meta: JSONValue = .object([
            "referentialEqualities": .object([
                "shared": .array([.string("copy")]),
            ]),
        ])

        let resolved = SuperJSON.deserialize(json: json, meta: meta)
        XCTAssertEqual(resolved["copy"]?["id"]?.stringValue, "n1")
        XCTAssertEqual(resolved["copy"]?["label"]?.stringValue, "alpha")
    }

    func testSuperJSONRootUndefinedAndBatchEnvelope() throws {
        let batchData = try SuperJSON.encodeBatchInput(.object(["limit": .int(50)]))
        let encoded = try JSONDecoder().decode(JSONValue.self, from: batchData)
        XCTAssertEqual(encoded["0"]?["json"]?["limit"]?.intValue, 50)

        let response = Data(#"[{"result":{"data":{"json":null,"meta":{"values":["undefined"]}}}}]"#.utf8)
        let unwrapped = try SuperJSON.decodeBatchResponse(response, statusCode: 200, procedure: "topic.markTopicRead")
        XCTAssertEqual(unwrapped, .null)
    }

    func testSuperJSONBatchErrorParsing() {
        // 1. Standard tRPC UNAUTHORIZED
        let unauth = Data(#"[{"error":{"json":{"message":"Auth required","data":{"code":"UNAUTHORIZED","httpStatus":401}}}}]"#.utf8)
        XCTAssertThrowsError(try SuperJSON.decodeBatchResponse(unauth, statusCode: 200, procedure: "topic.getTopics")) { err in
            guard let apiErr = err as? APIError else { return XCTFail("Expected APIError") }
            XCTAssertTrue(apiErr.isUnauthorized)
        }

        // 2. HTTP 401
        XCTAssertThrowsError(try SuperJSON.decodeBatchResponse(Data(), statusCode: 401, procedure: "user.getUserState")) { err in
            guard let apiErr = err as? APIError else { return XCTFail("Expected APIError") }
            XCTAssertTrue(apiErr.isUnauthorized)
        }

        // 3. Non-tRPC JSON 502 error (must throw structured httpError, never return null)
        let badGateway = Data(#"{"error":"Bad Gateway","detail":"upstream timeout"}"#.utf8)
        XCTAssertThrowsError(try SuperJSON.decodeBatchResponse(badGateway, statusCode: 502, procedure: "project.list")) { err in
            guard case APIError.httpError(let status, let msg) = err else {
                return XCTFail("Expected APIError.httpError, got \(err)")
            }
            XCTAssertEqual(status, 502)
            XCTAssertTrue(msg.contains("Bad Gateway"))
        }

        // 4. PRECONDITION_FAILED
        let precond = Data(#"[{"error":{"json":{"message":"Device offline","data":{"code":"PRECONDITION_FAILED","httpStatus":412}}}}]"#.utf8)
        XCTAssertThrowsError(try SuperJSON.decodeBatchResponse(precond, statusCode: 412, procedure: "device.scanAgents")) { err in
            guard case APIError.preconditionFailed(let msg) = err else {
                return XCTFail("Expected preconditionFailed")
            }
            XCTAssertEqual(msg, "Device offline")
        }
    }

    func testCookieParsingRotationAndHostIsolation() throws {
        let baseURL = try XCTUnwrap(URL(string: "https://your-lobehub.example.com/api/auth/sign-in/email"))
        let header = "__Secure-better-auth.session_token=tok_first; Path=/; Expires=Thu, 01 Jan 2099 00:00:00 GMT; HttpOnly; Secure, __Secure-better-auth.session_data=cache_v1; Path=/; Secure"
        let parsed = SessionStore.parseSetCookieHeaders(["set-cookie": header], for: baseURL)
        XCTAssertEqual(parsed.count, 2)
        XCTAssertTrue(parsed.contains(where: { $0.name == "__Secure-better-auth.session_token" && $0.value == "tok_first" }))
        XCTAssertTrue(parsed.contains(where: { $0.name == "__Secure-better-auth.session_data" && $0.value == "cache_v1" }))

        // Rotate session token and expire session_data via Max-Age=0
        let rotateHeader = "__Secure-better-auth.session_token=tok_second; Path=/; Secure, __Secure-better-auth.session_data=; Path=/; Max-Age=0; Secure"
        let updates = SessionStore.parseSetCookieHeaders(["Set-Cookie": rotateHeader], for: baseURL)
        let merged = SessionStore.applyCookieUpdates(existing: parsed, updates: updates)
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged.first?.value, "tok_second")

        // Attached on same HTTPS host
        let trpcURL = try XCTUnwrap(URL(string: "https://your-lobehub.example.com/trpc/lambda/topic.recentTopics"))
        XCTAssertEqual(
            SessionStore.buildCookieHeader(from: merged, for: trpcURL),
            "__Secure-better-auth.session_token=tok_second"
        )

        // Never attached on insecure HTTP for Secure cookie
        let httpURL = try XCTUnwrap(URL(string: "http://your-lobehub.example.com/trpc/lambda/topic.recentTopics"))
        XCTAssertNil(SessionStore.buildCookieHeader(from: merged, for: httpURL))

        // Same-origin guard prevents leaking cookies to S3 host
        let serverURL = try XCTUnwrap(URL(string: "https://your-lobehub.example.com"))
        let s3URL = try XCTUnwrap(URL(string: "https://s3.example.com/bucket/file.png"))
        XCTAssertTrue(SessionStore.isSameOriginHost(trpcURL, serverURL: serverURL))
        XCTAssertFalse(SessionStore.isSameOriginHost(s3URL, serverURL: serverURL))
    }

    func testNormalizeServerURL() throws {
        let auth = AuthService(sessionStore: SessionStore(keychain: KeychainStore(service: "test.service")))
        XCTAssertEqual(try auth.normalizeServerURL("your-lobehub.example.com/"), "https://your-lobehub.example.com")
        XCTAssertEqual(try auth.normalizeServerURL("https://YOUR-LOBEHUB.EXAMPLE.COM///"), "https://your-lobehub.example.com")
        XCTAssertEqual(try auth.normalizeServerURL("http://127.0.0.1:3210/"), "http://127.0.0.1:3210")
        XCTAssertThrowsError(try auth.normalizeServerURL("   "))
        XCTAssertThrowsError(try auth.normalizeServerURL("ftp://example.com"))
    }

    func testInterventionResolutionPayloadRouting() {
        // Strict v2 schema when reviewToken + expectedBatchVersion + expectedRequestRevisions exist
        let v2Raw: JSONValue = .object([
            "id": .string("item_1"),
            "reviewToken": .string("rev_tok_123"),
            "expectedBatchVersion": .int(2),
            "expectedRequestRevisions": .object(["req_1": .int(0)]),
        ])
        let v2Approve = LobeAPIClient.buildInterventionResolutionPayload(
            operationId: "op_1",
            toolCallId: "tc_1",
            approved: true,
            responseText: nil,
            rawItem: v2Raw
        )
        XCTAssertEqual(v2Approve.procedure, "aiAgent.resolveAgentIntervention")
        XCTAssertEqual(v2Approve.input["reviewToken"]?.stringValue, "rev_tok_123")
        XCTAssertEqual(v2Approve.input["expectedBatchVersion"]?.intValue, 2)
        XCTAssertEqual(v2Approve.input["action"]?["type"]?.stringValue, "approve_tool")
        XCTAssertEqual(v2Approve.input["action"]?["scope"]?.stringValue, "once")

        // Legacy/direct processHumanIntervention when v2 fields are absent
        let legacyRaw: JSONValue = .object([
            "toolCallId": .string("tc_9"),
            "approvedToolCall": .object(["id": .string("tc_9"), "apiName": .string("run_python")]),
            "stepIndex": .int(1),
        ])
        let legacyApprove = LobeAPIClient.buildInterventionResolutionPayload(
            operationId: "op_2",
            toolCallId: "tc_9",
            approved: true,
            responseText: nil,
            rawItem: legacyRaw
        )
        XCTAssertEqual(legacyApprove.procedure, "aiAgent.processHumanIntervention")
        XCTAssertEqual(legacyApprove.input["action"]?.stringValue, "approve")
        XCTAssertEqual(legacyApprove.input["data"]?["approvedToolCall"]?["apiName"]?.stringValue, "run_python")
        XCTAssertEqual(legacyApprove.input["stepIndex"]?.intValue, 1)
    }

    func testDiagnosticsLoggerRedactsSecrets() {
        let raw = "Authorization: Bearer tok_secret123 Cookie: __Secure-better-auth.session_token=abc.def; url=https://example.com?token=xyz&X-Amz-Signature=deadbeef {\"password\":\"hunter2\"}"
        let redacted = DiagnosticsLogger.redact(raw)
        XCTAssertFalse(redacted.contains("tok_secret123"))
        XCTAssertFalse(redacted.contains("abc.def"))
        XCTAssertFalse(redacted.contains("xyz"))
        XCTAssertFalse(redacted.contains("deadbeef"))
        XCTAssertFalse(redacted.contains("hunter2"))
    }
}
