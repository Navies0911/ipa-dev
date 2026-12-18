import Foundation

enum GatewayStreamEvent: Sendable, Equatable {
    case connected(protocolVersion: Int)
    case text(String, replace: Bool)
    case reasoning(String, replace: Bool)
    case toolUpdate(ToolExecution)
    case step(Int)
    case syncNeeded
    case needsHumanInput
    case completed(reason: String)
    case failed(message: String)
    case unauthorized
}

/// Pure, deterministic state machine for Agent Gateway WS frames & status poll snapshots.
/// Separated from `GatewayStreamClient` actor for deterministic unit testing.
struct GatewayStreamParser: Sendable {
    enum ControlAction: Sendable, Equatable {
        case sendSubscribe(lastEventId: String?)
        case sendResume(lastEventId: String?)
        case refreshTokenAndReconnect
        case scheduleQuickPoll
        case closeAndFinish
    }

    struct ParseOutput: Sendable, Equatable {
        var events: [GatewayStreamEvent] = []
        var action: ControlAction?
    }

    let operationId: String
    private(set) var lastEventId: String?
    private(set) var lastStepIndex: Int = -1
    private(set) var lastTextSeq: Int = -1
    private(set) var lastReasonSeq: Int = -1
    private(set) var receivedStreamChunk: Bool = false
    private(set) var waitingForHuman: Bool = false

    init(operationId: String) {
        self.operationId = operationId
    }

    mutating func resetSnapshotSeqs() {
        lastTextSeq = -1
        lastReasonSeq = -1
    }

    mutating func parseFrame(_ rawText: String) -> ParseOutput {
        guard let data = rawText.data(using: .utf8),
              let msg = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            return ParseOutput()
        }
        return parseMessage(msg)
    }

    mutating func parseMessage(_ msg: JSONValue) -> ParseOutput {
        // Filter multiplexed /v2/ws events by operationId (gateway may ignore unsubscribe)
        if let msgOpId = msg["operationId"]?.stringValue,
           !msgOpId.isEmpty,
           msgOpId != operationId {
            return ParseOutput()
        }

        guard let type = msg["type"]?.stringValue else {
            return ParseOutput()
        }

        switch type {
        case "ready":
            resetSnapshotSeqs()
            return ParseOutput(
                events: [.connected(protocolVersion: 2)],
                action: .sendSubscribe(lastEventId: lastEventId)
            )

        case "auth_success":
            resetSnapshotSeqs()
            return ParseOutput(
                events: [.connected(protocolVersion: 1)],
                action: .sendResume(lastEventId: lastEventId)
            )

        case "auth_failed", "auth_expired":
            return ParseOutput(events: [], action: .refreshTokenAndReconnect)

        case "resume_complete":
            let status = msg["status"]?.stringValue ?? ""
            let pending = msg["pending"]?.boolValue ?? false
            if status == "error" || status == "failed" {
                let err = Self.extractErrorMessage(msg["error"]) ?? "Agent execution failed"
                return ParseOutput(events: [.failed(message: err)], action: .closeAndFinish)
            }
            if !pending && (status == "completed" || status == "done" || status == "interrupted" || status == "canceled" || status == "cancelled") {
                return ParseOutput(events: [.completed(reason: status)], action: .closeAndFinish)
            }
            return ParseOutput()

        case "session_complete":
            let status = msg["status"]?.stringValue ?? "completed"
            return ParseOutput(events: [.completed(reason: status)], action: .closeAndFinish)

        case "status_change":
            let status = msg["status"]?.stringValue ?? ""
            return handleLifecycleStatus(status, errorValue: msg["error"])

        case "op_lifecycle":
            let phase = msg["phase"]?.stringValue ?? msg["status"]?.stringValue ?? ""
            if phase == "ended" {
                return ParseOutput(events: [.completed(reason: "ended")], action: .closeAndFinish)
            }
            return handleLifecycleStatus(phase, errorValue: msg["error"])

        case "agent_event":
            if let eid = msg["id"]?.stringValue ?? msg["eventId"]?.stringValue, !eid.isEmpty {
                lastEventId = eid
            }
            if let event = msg["event"], event != .null {
                return handleAgentEvent(event)
            }
            return ParseOutput()

        case "error":
            let code = msg["code"]?.stringValue ?? ""
            if code == "UNAUTHORIZED" || code == "AUTH_FAILED" || code == "TOKEN_EXPIRED" {
                return ParseOutput(events: [], action: .refreshTokenAndReconnect)
            }
            return ParseOutput()

        default:
            return ParseOutput()
        }
    }

    mutating func evaluateOperationStatus(_ status: OperationStatusResponse) -> ParseOutput {
        var events: [GatewayStreamEvent] = []
        if let stepCount = status.stepCount, stepCount != lastStepIndex {
            if stepCount > lastStepIndex {
                lastStepIndex = stepCount
                resetSnapshotSeqs()
            }
            events.append(.step(stepCount))
        }

        let state = status.stateStatus ?? ""

        if status.hasError || state == "error" || state == "failed" {
            let err = status.errorMessage ?? "Agent execution failed"
            events.append(.failed(message: err))
            return ParseOutput(events: events, action: .closeAndFinish)
        }

        if status.needsHumanInput || state == "waiting_for_human" || state == "waitingForHuman" {
            if !waitingForHuman {
                waitingForHuman = true
                events.append(.needsHumanInput)
            }
            return ParseOutput(events: events, action: nil)
        } else if waitingForHuman && (status.isActive || state == "running") {
            waitingForHuman = false
        }

        // Never treat initial idle/pending/created or isActive == false as complete!
        if status.isCompleted
            || state == "done"
            || state == "completed"
            || state == "interrupted"
            || state == "canceled"
            || state == "cancelled" {
            let reason = state.isEmpty ? "completed" : state
            events.append(.completed(reason: reason))
            return ParseOutput(events: events, action: .closeAndFinish)
        }

        return ParseOutput(events: events, action: nil)
    }

    private mutating func handleLifecycleStatus(_ status: String, errorValue: JSONValue?) -> ParseOutput {
        switch status {
        case "waiting_for_human", "waitingForHuman":
            if !waitingForHuman {
                waitingForHuman = true
                return ParseOutput(events: [.needsHumanInput], action: nil)
            }
            return ParseOutput()
        case "running":
            if waitingForHuman {
                waitingForHuman = false
            }
            return ParseOutput()
        case "completed", "done", "interrupted", "canceled", "cancelled":
            return ParseOutput(events: [.completed(reason: status)], action: .closeAndFinish)
        case "error", "failed":
            let err = Self.extractErrorMessage(errorValue) ?? "Agent execution failed"
            return ParseOutput(events: [.failed(message: err)], action: .closeAndFinish)
        default:
            return ParseOutput()
        }
    }

    private mutating func handleAgentEvent(_ ev: JSONValue) -> ParseOutput {
        let data = ev["data"] ?? .object([:])
        if data["subagent"] != nil && data["subagent"] != .null && data["subagent"]?.boolValue != false {
            return ParseOutput()
        }

        var events: [GatewayStreamEvent] = []

        if let stepIndex = ev["stepIndex"]?.intValue {
            if stepIndex != lastStepIndex {
                lastStepIndex = stepIndex
                resetSnapshotSeqs()
            }
            events.append(.step(stepIndex))
        }

        let evType = ev["type"]?.stringValue ?? ""
        if waitingForHuman && evType != "error" {
            waitingForHuman = false
        }

        switch evType {
        case "stream_chunk":
            let chunkType = data["chunkType"]?.stringValue ?? ""
            if chunkType == "text" {
                let content = data["content"]?.stringValue ?? data["delta"]?.stringValue
                if let content {
                    receivedStreamChunk = true
                    if data["snapshotMode"]?.stringValue == "replace",
                       let seq = data["snapshotSeq"]?.intValue {
                        if seq > lastTextSeq || (seq == 0 && lastTextSeq > 0) {
                            lastTextSeq = seq
                            events.append(.text(content, replace: true))
                        }
                    } else {
                        events.append(.text(content, replace: false))
                    }
                }
            } else if chunkType == "reasoning" {
                let reasoning = data["reasoning"]?.stringValue
                    ?? data["content"]?.stringValue
                    ?? data["delta"]?.stringValue
                if let reasoning {
                    receivedStreamChunk = true
                    if data["snapshotMode"]?.stringValue == "replace",
                       let seq = data["snapshotSeq"]?.intValue {
                        if seq > lastReasonSeq || (seq == 0 && lastReasonSeq > 0) {
                            lastReasonSeq = seq
                            events.append(.reasoning(reasoning, replace: true))
                        }
                    } else {
                        events.append(.reasoning(reasoning, replace: false))
                    }
                }
            } else if chunkType == "tools_calling", let arr = data["toolsCalling"]?.arrayValue {
                for tc in arr {
                    let identifier = tc["identifier"]?.stringValue ?? "tool"
                    let apiName = tc["apiName"]?.stringValue ?? "call"
                    let id = tc["id"]?.stringValue ?? "\(identifier):\(apiName)"
                    let args = tc["arguments"]?.stringValue ?? tc["arguments"]?.jsonString()
                    events.append(.toolUpdate(ToolExecution(
                        id: id,
                        identifier: identifier,
                        apiName: apiName,
                        arguments: args,
                        status: .running
                    )))
                }
            }
            return ParseOutput(events: events, action: nil)

        case "tool_start":
            let tc = data["toolCalling"] ?? data
            let identifier = tc["identifier"]?.stringValue ?? "tool"
            let apiName = tc["apiName"]?.stringValue ?? "execute"
            let id = tc["id"]?.stringValue
                ?? data["toolCallId"]?.stringValue
                ?? "\(identifier):\(apiName)"
            let args = tc["arguments"]?.stringValue ?? tc["arguments"]?.jsonString()
            events.append(.toolUpdate(ToolExecution(
                id: id,
                identifier: identifier,
                apiName: apiName,
                arguments: args,
                status: .running
            )))
            return ParseOutput(events: events, action: nil)

        case "tool_end":
            let tc = data["payload"]?["toolCalling"] ?? data["payload"] ?? data
            let identifier = tc["identifier"]?.stringValue ?? "tool"
            let apiName = tc["apiName"]?.stringValue ?? "execute"
            let id = tc["id"]?.stringValue
                ?? data["toolCallId"]?.stringValue
                ?? "\(identifier):\(apiName)"
            let resultVal = data["result"]
            let resultStr: String
            if case .string(let s)? = resultVal {
                resultStr = s
            } else if let content = resultVal?["content"]?.stringValue {
                resultStr = content
            } else if let resultVal, resultVal != .null {
                resultStr = resultVal.jsonString() ?? ""
            } else {
                resultStr = ""
            }
            let isSuccess = data["isSuccess"]?.boolValue ?? true
            events.append(.toolUpdate(ToolExecution(
                id: id,
                identifier: identifier,
                apiName: apiName,
                status: isSuccess ? .done : .error,
                result: resultStr
            )))
            resetSnapshotSeqs()
            events.append(.syncNeeded)
            return ParseOutput(events: events, action: nil)

        case "step_complete", "stream_end", "visible_output_end":
            resetSnapshotSeqs()
            events.append(.syncNeeded)
            let nextScheduled = data["nextStepScheduled"]?.boolValue ?? true
            let phase = (data["phase"]?.stringValue ?? "").lowercased()
            let shouldQuickPoll = !nextScheduled
                || phase == "execution_complete"
                || evType == "visible_output_end"
                || evType == "stream_end"
            return ParseOutput(events: events, action: shouldQuickPoll ? .scheduleQuickPoll : nil)

        case "agent_runtime_end", "member_runtime_end":
            let rawReason = data["reason"]?.stringValue ?? "completed"
            let lowerReason = rawReason.lowercased()
            if lowerReason == "error" || lowerReason == "failed" {
                let err = Self.extractErrorMessage(data["reasonDetail"])
                    ?? Self.extractErrorMessage(data["error"])
                    ?? Self.extractErrorMessage(data["message"])
                    ?? "Agent execution failed"
                events.append(.failed(message: err))
                return ParseOutput(events: events, action: .closeAndFinish)
            }
            events.append(.completed(reason: rawReason))
            return ParseOutput(events: events, action: .closeAndFinish)

        case "error":
            let err = Self.extractErrorMessage(data["message"])
                ?? Self.extractErrorMessage(data["error"])
                ?? "Agent execution failed"
            events.append(.failed(message: err))
            return ParseOutput(events: events, action: .closeAndFinish)

        default:
            return ParseOutput(events: events, action: nil)
        }
    }

    static func extractErrorMessage(_ value: JSONValue?) -> String? {
        guard let value, value != .null else { return nil }
        if case .string(let s) = value {
            return s.isEmpty ? nil : s
        }
        if let msg = value["message"]?.stringValue, !msg.isEmpty { return msg }
        if let err = value["error"]?.stringValue, !err.isEmpty { return err }
        if let body = value["body"]?.stringValue, !body.isEmpty { return body }
        if let bodyMsg = value["body"]?["message"]?.stringValue, !bodyMsg.isEmpty { return bodyMsg }
        return value.jsonString()
    }
}

actor GatewayStreamClient {
    private static let maxMessageBytes = 4 * 1024 * 1024
    private static let maxReconnectAttempts = 24
    private static let maxAuthRetries = 3
    private static let heartbeatIntervalNs: UInt64 = 18_000_000_000
    private static let pollFastIntervalNs: UInt64 = 2_000_000_000
    private static let pollStaleWsIntervalNs: UInt64 = 2_000_000_000
    private static let pollHealthyIntervalNs: UInt64 = 3_500_000_000
    private static let pollQuickIntervalNs: UInt64 = 450_000_000

    private let gatewayUrl: String?
    private let operationId: String
    private let topicId: String
    private let api: LobeAPIClient
    private let urlSession: URLSession
    private let clientId: String

    private var token: String?
    private var parser: GatewayStreamParser
    private var continuation: AsyncStream<GatewayStreamEvent>.Continuation?
    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?

    private var isStopped = false
    private var startedAt = Date()
    private var lastWsActivityAt = Date()
    private var wsReady = false
    private var wsEverReady = false
    private var protocolVersion = 2
    private var triedV1Fallback = false
    private var preReadyV2Failures = 0
    private var reconnectAttempts = 0
    private var authRetryAttempts = 0
    private var needsTokenRefresh = false
    private var pollCount = 0
    private var nullPollCount = 0

    init(
        gatewayUrl: String?,
        operationId: String,
        topicId: String,
        initialToken: String?,
        api: LobeAPIClient,
        urlSession: URLSession = .shared
    ) {
        self.gatewayUrl = gatewayUrl
        self.operationId = operationId
        self.topicId = topicId
        self.token = initialToken
        self.api = api
        self.urlSession = urlSession
        self.clientId = "ios-\(UUID().uuidString.lowercased().prefix(12))"
        self.parser = GatewayStreamParser(operationId: operationId)
    }

    static func deriveWebSocketBaseURL(from gatewayUrl: String?) -> String? {
        guard let raw = gatewayUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        var clean = raw
        while clean.hasSuffix("/") {
            clean.removeLast()
        }
        let lower = clean.lowercased()
        if lower.hasPrefix("wss://") || lower.hasPrefix("ws://") {
            return clean
        }
        if lower.hasPrefix("https://") {
            return "wss://" + clean.dropFirst("https://".count)
        }
        if lower.hasPrefix("http://") {
            return "ws://" + clean.dropFirst("http://".count)
        }
        return nil
    }

    func start() -> AsyncStream<GatewayStreamEvent> {
        stopInternal(sendUnsubscribe: false)
        isStopped = false
        startedAt = Date()
        lastWsActivityAt = Date()
        wsReady = false
        wsEverReady = false
        protocolVersion = 2
        triedV1Fallback = false
        preReadyV2Failures = 0
        reconnectAttempts = 0
        authRetryAttempts = 0
        needsTokenRefresh = false
        pollCount = 0
        nullPollCount = 0
        parser = GatewayStreamParser(operationId: operationId)

        return AsyncStream { continuation in
            self.continuation = continuation
            continuation.onTermination = { [weak self] _ in
                Task { await self?.stop() }
            }
            Task { self.beginStreaming() }
        }
    }

    func stop() {
        stopInternal(sendUnsubscribe: true)
    }

    func nudge() {
        guard !isStopped else { return }
        reconnectAttempts = 0
        scheduleNextPoll(delayNs: 0)
        if !wsReady || webSocketTask == nil || Date().timeIntervalSince(lastWsActivityAt) > 15 {
            reconnectTask?.cancel()
            reconnectTask = nil
            if Self.deriveWebSocketBaseURL(from: gatewayUrl) != nil {
                connectWebSocket()
            }
        }
    }

    private func beginStreaming() {
        guard !isStopped else { return }
        if Self.deriveWebSocketBaseURL(from: gatewayUrl) != nil {
            connectWebSocket()
        }
        scheduleNextPoll(delayNs: Self.pollFastIntervalNs)
    }

    private func stopInternal(sendUnsubscribe: Bool) {
        isStopped = true
        wsReady = false
        receiveTask?.cancel()
        receiveTask = nil
        heartbeatTask?.cancel()
        heartbeatTask = nil
        pollTask?.cancel()
        pollTask = nil
        reconnectTask?.cancel()
        reconnectTask = nil

        if let task = webSocketTask {
            if sendUnsubscribe && protocolVersion == 2 {
                let payload = "{\"type\":\"unsubscribe\",\"operationId\":\"\(operationId)\"}"
                task.send(.string(payload)) { _ in }
            }
            task.cancel(with: .goingAway, reason: nil)
            webSocketTask = nil
        }

        continuation?.finish()
        continuation = nil
    }

    private func buildWebSocketURL(base: String, token: String) -> URL? {
        if protocolVersion == 2 {
            let encodedToken = TRPCClient.percentEncodeQueryValue(token)
            let encodedClient = TRPCClient.percentEncodeQueryValue(clientId)
            return URL(string: "\(base)/v2/ws?token=\(encodedToken)&clientId=\(encodedClient)")
        }
        let encodedOp = TRPCClient.percentEncodeQueryValue(operationId)
        return URL(string: "\(base)/ws?operationId=\(encodedOp)")
    }

    private func connectWebSocket() {
        guard !isStopped else { return }
        guard let wsBase = Self.deriveWebSocketBaseURL(from: gatewayUrl) else { return }

        guard let currentToken = token, !currentToken.isEmpty else {
            needsTokenRefresh = true
            scheduleReconnect()
            return
        }

        guard let wsURL = buildWebSocketURL(base: wsBase, token: currentToken) else {
            return
        }

        receiveTask?.cancel()
        heartbeatTask?.cancel()
        webSocketTask?.cancel(with: .goingAway, reason: nil)

        var request = URLRequest(url: wsURL)
        request.timeoutInterval = 30
        request.assumesHTTP3Capable = false
        let task = urlSession.webSocketTask(with: request)
        task.maximumMessageSize = Self.maxMessageBytes
        webSocketTask = task
        wsReady = false
        lastWsActivityAt = Date()

        let connProtocol = protocolVersion
        task.resume()

        if connProtocol == 1 {
            sendJSON(["type": "auth", "token": currentToken], on: task)
        }

        receiveTask = Task { [weak self] in
            await self?.runReceiveLoop(task: task, connProtocol: connProtocol)
        }
    }

    private func runReceiveLoop(task: URLSessionWebSocketTask, connProtocol: Int) async {
        var readyInThisConn = false
        while !Task.isCancelled && !isStopped && webSocketTask === task {
            do {
                let message = try await task.receive()
                if isStopped || webSocketTask !== task { break }
                lastWsActivityAt = Date()
                let text: String
                switch message {
                case .string(let s):
                    text = s
                case .data(let d):
                    text = String(data: d, encoding: .utf8) ?? ""
                @unknown default:
                    continue
                }
                guard !text.isEmpty else { continue }

                let output = parser.parseFrame(text)
                for event in output.events {
                    if case .connected = event {
                        readyInThisConn = true
                        wsReady = true
                        wsEverReady = true
                        preReadyV2Failures = 0
                        reconnectAttempts = 0
                        authRetryAttempts = 0
                        startHeartbeat(for: task)
                    }
                    continuation?.yield(event)
                }

                switch output.action {
                case .sendSubscribe(let lastId):
                    var payload: [String: Any] = [
                        "type": "subscribe",
                        "operationId": operationId,
                    ]
                    if let lastId, !lastId.isEmpty {
                        payload["lastEventId"] = lastId
                    }
                    sendJSON(payload, on: task)

                case .sendResume(let lastId):
                    var payload: [String: Any] = [
                        "type": "resume",
                        "wantStatus": true,
                    ]
                    if let lastId, !lastId.isEmpty {
                        payload["lastEventId"] = lastId
                    }
                    sendJSON(payload, on: task)

                case .refreshTokenAndReconnect:
                    needsTokenRefresh = true
                    task.cancel(with: .normalClosure, reason: nil)
                    handleDisconnect(readyInThisConn: readyInThisConn, connProtocol: connProtocol)
                    return

                case .scheduleQuickPoll:
                    scheduleNextPoll(delayNs: Self.pollQuickIntervalNs)

                case .closeAndFinish:
                    stopInternal(sendUnsubscribe: false)
                    return

                case nil:
                    break
                }
            } catch {
                if !isStopped && webSocketTask === task {
                    handleDisconnect(readyInThisConn: readyInThisConn, connProtocol: connProtocol)
                }
                return
            }
        }
    }

    private func handleDisconnect(readyInThisConn: Bool, connProtocol: Int) {
        wsReady = false
        heartbeatTask?.cancel()
        heartbeatTask = nil
        webSocketTask = nil
        guard !isStopped else { return }

        // Try v1 once only after 2 consecutive pre-ready v2 failures so a single transient
        // TLS handshake reset does not immediately downgrade `/v2/ws` to `/ws`.
        if !needsTokenRefresh && connProtocol == 2 && !readyInThisConn && !wsEverReady {
            preReadyV2Failures += 1
            if !triedV1Fallback && preReadyV2Failures >= 2 {
                triedV1Fallback = true
                protocolVersion = 1
                connectWebSocket()
                return
            }
        }
        if connProtocol == 1 && !readyInThisConn && !wsEverReady {
            protocolVersion = 2
            triedV1Fallback = false
            preReadyV2Failures = 0
        }

        scheduleNextPoll(delayNs: Self.pollFastIntervalNs)
        scheduleReconnect()
    }

    private func startHeartbeat(for task: URLSessionWebSocketTask) {
        heartbeatTask?.cancel()
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: Self.heartbeatIntervalNs)
                if Task.isCancelled { break }
                guard let self else { break }
                let stillActive = await self.isActiveSocket(task)
                guard stillActive else { break }
                let pingOk = await self.sendPing(on: task)
                guard !Task.isCancelled else { break }
                if !pingOk {
                    await self.handleHeartbeatFailure(for: task)
                    break
                }
                let jsonOk = await self.sendJSONChecked(["type": "heartbeat"], on: task)
                guard !Task.isCancelled else { break }
                if !jsonOk {
                    await self.handleHeartbeatFailure(for: task)
                    break
                }
            }
        }
    }

    private func sendPing(on task: URLSessionWebSocketTask) async -> Bool {
        await withCheckedContinuation { continuation in
            task.sendPing { error in
                continuation.resume(returning: error == nil)
            }
        }
    }

    private func handleHeartbeatFailure(for task: URLSessionWebSocketTask) {
        guard !isStopped, webSocketTask === task else { return }
        task.cancel(with: .goingAway, reason: nil)
        handleDisconnect(readyInThisConn: true, connProtocol: protocolVersion)
    }

    private func isActiveSocket(_ task: URLSessionWebSocketTask) -> Bool {
        !isStopped && webSocketTask === task && wsReady
    }

    private func scheduleReconnect() {
        guard !isStopped, reconnectTask == nil else { return }

        if needsTokenRefresh && authRetryAttempts >= Self.maxAuthRetries {
            continuation?.yield(.unauthorized)
            continuation?.yield(.failed(message: "Stream authentication failed. Please sign in again."))
            stopInternal(sendUnsubscribe: false)
            return
        }
        if !needsTokenRefresh && reconnectAttempts >= Self.maxReconnectAttempts {
            return
        }

        let attempt = needsTokenRefresh ? authRetryAttempts : reconnectAttempts
        let baseDelaySec: Double
        if !needsTokenRefresh && !wsEverReady {
            // Fast jittered retries before the stream first connects (recovers quickly from handshake resets)
            let fastDelays: [Double] = [0.18, 0.30, 0.48, 0.72, 1.0, 1.35, 1.8, 2.4, 3.0]
            baseDelaySec = attempt < fastDelays.count ? fastDelays[attempt] : (attempt < 12 ? 3.5 : 5.0)
        } else {
            baseDelaySec = min(8.0, 0.8 * pow(2.0, Double(attempt)))
        }
        let delaySec = baseDelaySec + Double.random(in: 0...(min(0.25, baseDelaySec * 0.25)))
        let delayNs = UInt64(delaySec * 1_000_000_000)

        if needsTokenRefresh {
            authRetryAttempts += 1
        } else {
            reconnectAttempts += 1
        }

        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled else { return }
            await self?.performReconnect()
        }
    }

    private func performReconnect() async {
        reconnectTask = nil
        guard !isStopped else { return }

        if needsTokenRefresh {
            do {
                let fresh = try await api.issueGatewayToken(topicId: topicId)
                guard !isStopped else { return }
                guard let fresh, !fresh.isEmpty else {
                    scheduleReconnect()
                    return
                }
                token = fresh
                needsTokenRefresh = false
                protocolVersion = 2
                triedV1Fallback = false
            } catch let error as APIError where error.isUnauthorized {
                guard !isStopped else { return }
                continuation?.yield(.unauthorized)
                continuation?.yield(.failed(message: "Session expired. Please sign in again."))
                stopInternal(sendUnsubscribe: false)
                return
            } catch {
                guard !isStopped else { return }
                scheduleReconnect()
                return
            }
        }

        connectWebSocket()
    }

    private func scheduleNextPoll(delayNs: UInt64? = nil) {
        guard !isStopped else { return }
        pollTask?.cancel()
        let isStale = wsReady && Date().timeIntervalSince(lastWsActivityAt) > 4.0
        let isHealthy = wsReady && parser.receivedStreamChunk && !isStale
        let wait: UInt64
        if let delayNs {
            wait = delayNs
        } else if isHealthy {
            wait = Self.pollHealthyIntervalNs
        } else if isStale {
            wait = Self.pollStaleWsIntervalNs
        } else {
            wait = Self.pollFastIntervalNs
        }
        pollTask = Task { [weak self] in
            if wait > 0 {
                try? await Task.sleep(nanoseconds: wait)
            }
            guard !Task.isCancelled else { return }
            await self?.pollStatusOnce()
        }
    }

    private func pollStatusOnce() async {
        pollTask = nil
        guard !isStopped else { return }
        pollCount += 1

        do {
            let status = try await api.getOperationStatus(operationId: operationId)
            guard !isStopped else { return }

            guard let status else {
                nullPollCount += 1
                if nullPollCount >= 5 && Date().timeIntervalSince(startedAt) > 15 {
                    continuation?.yield(.completed(reason: "completed"))
                    stopInternal(sendUnsubscribe: false)
                    return
                }
                scheduleNextPoll()
                return
            }
            nullPollCount = 0

            let output = parser.evaluateOperationStatus(status)
            for event in output.events {
                continuation?.yield(event)
            }
            if output.action == .closeAndFinish {
                stopInternal(sendUnsubscribe: false)
                return
            }

            let wsQuiet = Date().timeIntervalSince(lastWsActivityAt) > 8.0
            if (!parser.receivedStreamChunk || !wsReady || wsQuiet) && pollCount >= 2 && pollCount % 2 == 0 {
                continuation?.yield(.syncNeeded)
            }
        } catch let error as APIError where error.isUnauthorized {
            guard !isStopped else { return }
            continuation?.yield(.unauthorized)
            continuation?.yield(.failed(message: "Session expired. Please sign in again."))
            stopInternal(sendUnsubscribe: false)
            return
        } catch {
            // Ignore transient network poll errors; retry on schedule
        }

        scheduleNextPoll()
    }

    private func sendJSON(_ object: [String: Any], on task: URLSessionWebSocketTask) {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else {
            return
        }
        task.send(.string(text)) { _ in }
    }

    private func sendJSONChecked(_ object: [String: Any], on task: URLSessionWebSocketTask) async -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else {
            return false
        }
        return await withCheckedContinuation { continuation in
            task.send(.string(text)) { error in
                continuation.resume(returning: error == nil)
            }
        }
    }
}
