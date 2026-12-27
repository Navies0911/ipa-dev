import Combine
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

    func testRetryPolicyAndNetworkErrorMapping() {
        // Pre-send (DNS / TCP connect / TLS handshake) failures are safe to retry for both GET and POST
        XCTAssertTrue(TRPCClient.isRetryable(error: URLError(.secureConnectionFailed), isIdempotent: true))
        XCTAssertTrue(TRPCClient.isRetryable(error: URLError(.secureConnectionFailed), isIdempotent: false))
        XCTAssertTrue(TRPCClient.isRetryable(error: URLError(.cannotConnectToHost), isIdempotent: true))
        XCTAssertTrue(TRPCClient.isRetryable(error: URLError(.cannotConnectToHost), isIdempotent: false))
        XCTAssertTrue(TRPCClient.isRetryable(error: URLError(.cannotFindHost), isIdempotent: true))
        XCTAssertTrue(TRPCClient.isRetryable(error: URLError(.cannotFindHost), isIdempotent: false))
        XCTAssertTrue(TRPCClient.isRetryable(error: URLError(.dnsLookupFailed), isIdempotent: true))
        XCTAssertTrue(TRPCClient.isRetryable(error: URLError(.dnsLookupFailed), isIdempotent: false))

        // Post-connect -1005 / -1001 retry directly only on idempotent requests (non-idempotent use server-state probe)
        XCTAssertTrue(TRPCClient.isRetryable(error: URLError(.networkConnectionLost), isIdempotent: true))
        XCTAssertFalse(TRPCClient.isRetryable(error: URLError(.networkConnectionLost), isIdempotent: false))
        XCTAssertTrue(TRPCClient.isRetryable(error: URLError(.timedOut), isIdempotent: true))
        XCTAssertFalse(TRPCClient.isRetryable(error: URLError(.timedOut), isIdempotent: false))

        // -1005 wrapping SSL stream domain (3) is treated as a pre-send TLS handshake abort
        let sslLost = URLError(.networkConnectionLost, userInfo: ["_kCFStreamErrorDomainKey": 3])
        XCTAssertTrue(TRPCClient.isHandshakeError(sslLost))
        XCTAssertTrue(TRPCClient.isRetryable(error: sslLost, isIdempotent: false))

        // Ambiguous transport error classifier covers -1005, -1001, and 502/503/504 for deduplicated execAgent retry
        XCTAssertTrue(TRPCClient.isAmbiguousTransportError(URLError(.networkConnectionLost)))
        XCTAssertTrue(TRPCClient.isAmbiguousTransportError(APIError.httpError(statusCode: 502, message: "Bad Gateway")))
        XCTAssertTrue(TRPCClient.isAmbiguousTransportError(APIError.networkError("网络连接已中断（-1005），请重试。")))
        XCTAssertFalse(TRPCClient.isAmbiguousTransportError(APIError.httpError(statusCode: 400, message: "Bad Request")))
        XCTAssertFalse(TRPCClient.isAmbiguousTransportError(APIError.offline))

        // Non-retryable & cancellation
        XCTAssertFalse(TRPCClient.isRetryable(error: URLError(.notConnectedToInternet), isIdempotent: true))
        XCTAssertFalse(TRPCClient.isRetryable(error: URLError(.badURL), isIdempotent: true))
        XCTAssertFalse(TRPCClient.isRetryable(error: CancellationError(), isIdempotent: true))

        // -1005 must NOT map to .offline
        let lostMapped = TRPCClient.mapNetworkError(URLError(.networkConnectionLost))
        if case .networkError(let msg) = lostMapped {
            XCTAssertTrue(msg.contains("-1005"))
        } else {
            XCTFail("Expected .networkError for -1005, got \(lostMapped)")
        }

        // Only true offline codes map to .offline
        if case .offline = TRPCClient.mapNetworkError(URLError(.notConnectedToInternet)) {} else {
            XCTFail("Expected .offline for .notConnectedToInternet")
        }
        if case .offline = TRPCClient.mapNetworkError(URLError(.dataNotAllowed)) {} else {
            XCTFail("Expected .offline for .dataNotAllowed")
        }

        // -1200 gets descriptive Chinese TLS message
        if case .networkError(let tlsMsg) = TRPCClient.mapNetworkError(URLError(.secureConnectionFailed)) {
            XCTAssertTrue(tlsMsg.contains("TLS"))
            XCTAssertTrue(tlsMsg.contains("-1200"))
        } else {
            XCTFail("Expected .networkError for -1200")
        }
    }

    func testPercentEncodeQueryValueEncodesColonsAndCommas() {
        let encoded = TRPCClient.percentEncodeQueryValue(#"{"0":{"json":null},"1":true}"#)
        XCTAssertFalse(encoded.contains(":"))
        XCTAssertFalse(encoded.contains(","))
        XCTAssertTrue(encoded.contains("%3A"))
        XCTAssertTrue(encoded.contains("%2C"))
        XCTAssertTrue(encoded.contains("%7B"))
        XCTAssertTrue(encoded.contains("%7D"))
    }

    func testDefaultURLSessionConfigAndSetCookieMerge() throws {
        let store = SessionStore(keychain: KeychainStore(service: "test.service.config"))
        let client = TRPCClient(sessionStore: store)
        XCTAssertEqual(client.urlSession.configuration.httpMaximumConnectionsPerHost, 2)
        XCTAssertFalse(client.urlSession.configuration.waitsForConnectivity)
        XCTAssertFalse(client.urlSession.configuration.httpShouldSetCookies)
        XCTAssertEqual(client.wsSession.configuration.httpMaximumConnectionsPerHost, 6)
        XCTAssertFalse(client.wsSession.configuration.waitsForConnectivity)

        // Handshake errors get aggressive retry count; transient errors get standard retry count only when idempotent
        XCTAssertTrue(TRPCClient.isHandshakeError(URLError(.secureConnectionFailed)))
        XCTAssertTrue(TRPCClient.isHandshakeError(URLError(.cannotConnectToHost)))
        XCTAssertFalse(TRPCClient.isHandshakeError(URLError(.networkConnectionLost)))
        XCTAssertEqual(
            TRPCClient.retryDelays(for: URLError(.secureConnectionFailed), isIdempotent: false).count,
            TRPCClient.handshakeRetryDelaysSeconds.count
        )
        XCTAssertEqual(
            TRPCClient.retryDelays(for: URLError(.networkConnectionLost), isIdempotent: true).count,
            TRPCClient.transientRetryDelaysSeconds.count
        )
        XCTAssertEqual(
            TRPCClient.retryDelays(for: URLError(.networkConnectionLost), isIdempotent: false).count,
            0
        )

        // Merged parser retains cookies even when a combined header contains Expires commas and extra attributes
        let url = try XCTUnwrap(URL(string: "https://your-lobehub.example.com/api/auth/sign-in/email"))
        let combined = [
            "locale=zh-CN; Path=/; Expires=Thu, 01 Jan 2099 00:00:00 GMT; SameSite=Lax",
            "__Secure-better-auth.session_token=tok_merged; Path=/; Expires=Fri, 02 Jan 2099 12:30:00 GMT; HttpOnly; Secure; SameSite=Lax; Partitioned",
            "__Host-csrf=csrf_val; Path=/; Secure",
        ].joined(separator: ", ")
        let parsed = SessionStore.parseSetCookieHeaders(["Set-Cookie": combined], for: url)
        XCTAssertEqual(parsed.count, 3)
        XCTAssertEqual(parsed.first(where: { $0.name == "locale" })?.value, "zh-CN")
        XCTAssertEqual(parsed.first(where: { $0.name == "__Secure-better-auth.session_token" })?.value, "tok_merged")
        XCTAssertEqual(parsed.first(where: { $0.name == "__Host-csrf" })?.value, "csrf_val")
    }

    @MainActor
    func testModelAccentDistinctFamilies() {
        let darkTheme = AppTheme.resolve(preset: .porcelain, colorScheme: .dark)
        let claude = ModelAccent.resolve(modelId: "group/claude-opus-5-6", theme: darkTheme)
        let gpt = ModelAccent.resolve(modelId: "group/gpt-6.3-astra", theme: darkTheme)
        let gemini = ModelAccent.resolve(modelId: "group/gemini-4-neon", theme: darkTheme)
        let deepseek = ModelAccent.resolve(modelId: "group/deepseek-flash", theme: darkTheme)
        let engineering = ModelAccent.resolve(modelId: "group/engineering", theme: darkTheme)

        XCTAssertEqual(claude.key, "claude")
        XCTAssertEqual(gpt.key, "openai")
        XCTAssertEqual(gemini.key, "gemini")
        XCTAssertEqual(gemini.gradientColors.count, 3)
        XCTAssertEqual(deepseek.key, "deepseek")
        XCTAssertEqual(engineering.key, "engineering")
        XCTAssertEqual(Set([claude.key, gpt.key, gemini.key, deepseek.key, engineering.key]).count, 5)
    }

    func testReasoningEffortIntensityMonotonic() {
        let ordered: [ReasoningEffort] = [.none, .low, .medium, .high, .xhigh, .max]
        for idx in 1..<ordered.count {
            XCTAssertGreaterThan(
                ReasoningEffortSlider.intensity(for: ordered[idx]),
                ReasoningEffortSlider.intensity(for: ordered[idx - 1])
            )
        }
        XCTAssertEqual(ReasoningEffortSlider.barCount(for: .none), 0)
        XCTAssertEqual(ReasoningEffortSlider.barCount(for: .max), 4)
    }

    func testAutoToolRouterOpensAllUsableToolsDeterministically() {
        let connectors = [
            ConnectorItem(id: "c1", identifier: "web-search", name: "Web Search", status: "connected", isEnabled: true),
            ConnectorItem(id: "c2", identifier: "Alpha-Tools", name: "Alpha Tools", status: nil, isEnabled: true),
            ConnectorItem(id: "c3", identifier: "code-workspace", name: "Workspace", status: "ready", isEnabled: true),
            ConnectorItem(id: "c4", identifier: "disabled-tool", name: "Disabled", status: "connected", isEnabled: false),
            ConnectorItem(id: "c5", identifier: "error-tool", name: "Errored", status: "error", isEnabled: true),
            ConnectorItem(id: "c6", identifier: "upper-error", name: "Upper Errored", status: "ERROR", isEnabled: true),
            ConnectorItem(id: "c7", identifier: "web-search", name: "Web Search Dup", status: "connected", isEnabled: true),
        ]

        // Plain greeting with no files still exposes all enabled, non-error connectors sorted by lowercased identifier
        let greetingResolved = AutoToolRouter.resolveToolIds(
            prompt: "hello",
            hasFiles: false,
            pinnedToolIds: [],
            connectors: connectors,
            autoEnabled: true
        )
        XCTAssertEqual(greetingResolved, ["Alpha-Tools", "code-workspace", "web-search"])

        // Pinned tool IDs merge without duplicates and keep deterministic order when autoEnabled is true
        let pinnedAutoResolved = AutoToolRouter.resolveToolIds(
            prompt: "hello",
            hasFiles: false,
            pinnedToolIds: ["web-search", "disabled-tool", "error-tool", "missing-tool"],
            connectors: connectors,
            autoEnabled: true
        )
        XCTAssertEqual(pinnedAutoResolved, ["Alpha-Tools", "code-workspace", "web-search"])

        // Reordered connector input yields identical ordering to preserve prompt cache prefix
        let reversedResolved = AutoToolRouter.resolveToolIds(
            prompt: "anything else",
            hasFiles: true,
            pinnedToolIds: [],
            connectors: Array(connectors.reversed()),
            autoEnabled: true
        )
        XCTAssertEqual(reversedResolved, ["Alpha-Tools", "code-workspace", "web-search"])

        // When autoEnabled is false, returns only pinned usable connectors deduplicated
        let manualResolved = AutoToolRouter.resolveToolIds(
            prompt: "search the web",
            hasFiles: true,
            pinnedToolIds: ["web-search", "disabled-tool", "error-tool", "web-search", "Alpha-Tools", "unknown"],
            connectors: connectors,
            autoEnabled: false
        )
        XCTAssertEqual(manualResolved, ["web-search", "Alpha-Tools"])
    }

    @MainActor
    func testIOS165CompatibilityObservableObjectsAndSymbols() {
        var clockChanges = 0
        let clock = StatusClock()
        let clockSub = clock.objectWillChange.sink { _ in clockChanges += 1 }
        clock.fastTick &+= 1
        clock.slowTick &+= 1
        XCTAssertEqual(clockChanges, 2)
        clockSub.cancel()

        var dictationChanges = 0
        let dictation = SpeechDictationController()
        let dictationSub = dictation.objectWillChange.sink { _ in dictationChanges += 1 }
        dictation.isRecording = true
        dictation.errorMessage = "test"
        XCTAssertEqual(dictationChanges, 2)
        dictationSub.cancel()

        let keyboard = KeyboardObserver()
        XCTAssertFalse(keyboard.isVisible)
        XCTAssertEqual(keyboard.height, 0)

        XCTAssertFalse(OCSymbols.networkSlash.isEmpty)
        XCTAssertFalse(OCSymbols.photoError.isEmpty)
        XCTAssertNotNil(OCMotion.popup(reduceMotion: false))
        XCTAssertNotNil(OCMotion.layout(reduceMotion: false))
    }
}
