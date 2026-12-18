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

private final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func tryClaim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}

private func wsDecodeMessage(_ message: URLSessionWebSocketTask.Message) -> String? {
    switch message {
    case .string(let text):
        return text
    case .data(let data):
        return String(data: data, encoding: .utf8)
    @unknown default:
        return nil
    }
}

private func wsSendJSON(_ object: [String: Any], on task: URLSessionWebSocketTask) {
    guard let data = try? JSONSerialization.data(withJSONObject: object),
          let text = String(data: data, encoding: .utf8) else {
        return
    }
    task.send(.string(text)) { _ in }
}

private func wsSendPingWithTimeout(
    on task: URLSessionWebSocketTask,
    timeoutNs: UInt64 = GatewayStreamClient.pingTimeoutNs
) async -> Bool {
    await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
        let once = OnceFlag()
        let timeoutTask = Task {
            try? await Task.sleep(nanoseconds: timeoutNs)
            if once.tryClaim() {
                continuation.resume(returning: false)
            }
        }
        task.sendPing { error in
            timeoutTask.cancel()
            if once.tryClaim() {
                continuation.resume(returning: error == nil)
            }
        }
    }
}

private func wsSendJSONCheckedWithTimeout(
    _ object: [String: Any],
    on task: URLSessionWebSocketTask,
    timeoutNs: UInt64 = GatewayStreamClient.pingTimeoutNs
) async -> Bool {
    guard let data = try? JSONSerialization.data(withJSONObject: object),
          let text = String(data: data, encoding: .utf8) else {
        return false
    }
    return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
        let once = OnceFlag()
        let timeoutTask = Task {
            try? await Task.sleep(nanoseconds: timeoutNs)
            if once.tryClaim() {
                continuation.resume(returning: false)
            }
        }
        task.send(.string(text)) { error in
            timeoutTask.cancel()
            if once.tryClaim() {
                continuation.resume(returning: error == nil)
            }
        }
    }
}

actor GatewayConnectionHub {
    private struct Subscriber {
        let id: UUID
        let operationId: String
        var lastEventId: String?
        let onFrame: @Sendable (String) -> Void
        let onState: @Sendable (Bool, Date) -> Void
        let onUnauthorized: @Sendable () -> Void
    }

    private struct HedgeCandidate {
        let id: Int
        let task: URLSessionWebSocketTask
        let receiveTask: Task<Void, Never>
        let watchdogTask: Task<Void, Never>
    }

    private struct FrameMetadata {
        let type: String
        let operationId: String?
        let eventId: String?
        let code: String?

        var isAuthFailure: Bool {
            if type == "auth_failed" || type == "auth_expired" {
                return true
            }
            if type == "error", let code {
                return code == "UNAUTHORIZED" || code == "AUTH_FAILED" || code == "TOKEN_EXPIRED"
            }
            return false
        }
    }

    private static let hedgeDelaysNs: [UInt64] = [0, 180_000_000, 420_000_000]
    private static let fastRetryDelaysSeconds: [Double] = [0.18, 0.30, 0.48, 0.72, 1.0, 1.35, 1.8, 2.4, 3.0]
    private static let maxAuthRetries = 3
    private static let requestTimeoutSeconds: TimeInterval = 8

    private let api: LobeAPIClient
    private let urlSession: URLSession
    private let clientId: String

    private var gatewayUrl: String?
    private var token: String?
    private var activeTask: URLSessionWebSocketTask?
    private var isReady = false
    private var isConnecting = false
    private var isHedging = false
    private var keepWarm = false
    private var lastActivityAt = Date()
    private var lastConnectAttemptAt = Date.distantPast

    private var subscribers: [String: Subscriber] = [:]

    private var connectionGeneration: UInt64 = 0
    private var tokenFetchTask: Task<Void, Never>?
    private var hedgeSchedulerTask: Task<Void, Never>?
    private var hedgeCandidates: [Int: HedgeCandidate] = [:]
    private var hedgeFinishedCount = 0
    private var hedgeTotalCount = 0
    private var receiveTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private var quickPingTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?

    private var reconnectAttempts = 0
    private var authRetryAttempts = 0
    private var needsTokenRefresh = false
    private var isUnauthorized = false

    init(api: LobeAPIClient, urlSession: URLSession) {
        self.api = api
        self.urlSession = urlSession
        self.clientId = "ios-hub-\(UUID().uuidString.lowercased().prefix(12))"
    }

    func prewarm(gatewayUrl: String?, token: String? = nil) {
        updateGatewayAndToken(gatewayUrl: gatewayUrl, token: token)
        guard !isUnauthorized else { return }
        guard GatewayStreamClient.deriveWebSocketBaseURL(from: self.gatewayUrl) != nil else { return }
        keepWarm = true

        if isReady, let task = activeTask {
            if Date().timeIntervalSince(lastActivityAt) >= 6.5 {
                sendQuickPing(on: task, generation: connectionGeneration)
            }
            return
        }

        if !isConnecting && !isHedging {
            reconnectTask?.cancel()
            reconnectTask = nil
            startConnectIfNeeded()
        }
    }

    func nudge(gatewayUrl: String?, token: String? = nil) {
        updateGatewayAndToken(gatewayUrl: gatewayUrl, token: token)
        guard !isUnauthorized else { return }
        guard GatewayStreamClient.deriveWebSocketBaseURL(from: self.gatewayUrl) != nil else { return }
        keepWarm = true
        reconnectAttempts = 0

        if isReady, let task = activeTask, Date().timeIntervalSince(lastActivityAt) <= 10.0 {
            sendQuickPing(on: task, generation: connectionGeneration)
            return
        }

        // Avoid tearing down a hedged wave that just started (e.g. when foregrounding nudges hub + clients together).
        if (isConnecting || isHedging), Date().timeIntervalSince(lastConnectAttemptAt) < 0.8 {
            return
        }

        reconnectTask?.cancel()
        reconnectTask = nil
        tearDownTransport(notifySubscribers: isReady)
        startConnectIfNeeded()
    }

    func updateToken(_ token: String?) {
        if let raw = token?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            let changed = (self.token != raw)
            self.token = raw
            self.needsTokenRefresh = false
            self.isUnauthorized = false
            if changed {
                self.authRetryAttempts = 0
            }
            if tokenFetchTask != nil {
                tokenFetchTask?.cancel()
                tokenFetchTask = nil
                isConnecting = false
                if keepWarm || !subscribers.isEmpty {
                    startConnectIfNeeded()
                }
            } else if !isReady && !isConnecting && !isHedging && (keepWarm || !subscribers.isEmpty) {
                reconnectTask?.cancel()
                reconnectTask = nil
                startConnectIfNeeded()
            }
        } else {
            self.token = nil
        }
    }

    func disconnectIfIdle() {
        keepWarm = false
        guard subscribers.isEmpty else { return }
        reconnectTask?.cancel()
        reconnectTask = nil
        tearDownTransport(notifySubscribers: false)
    }

    func disconnectAll() {
        keepWarm = false
        subscribers.removeAll()
        reconnectTask?.cancel()
        reconnectTask = nil
        reconnectAttempts = 0
        authRetryAttempts = 0
        needsTokenRefresh = false
        isUnauthorized = false
        token = nil
        tearDownTransport(notifySubscribers: false)
    }

    func register(
        operationId: String,
        lastEventId: String?,
        gatewayUrl: String?,
        token: String?,
        onFrame: @escaping @Sendable (String) -> Void,
        onState: @escaping @Sendable (Bool, Date) -> Void,
        onUnauthorized: @escaping @Sendable () -> Void
    ) -> UUID {
        let subId = UUID()
        subscribers[operationId] = Subscriber(
            id: subId,
            operationId: operationId,
            lastEventId: lastEventId,
            onFrame: onFrame,
            onState: onState,
            onUnauthorized: onUnauthorized
        )
        updateGatewayAndToken(gatewayUrl: gatewayUrl, token: token)
        isUnauthorized = false
        keepWarm = true

        if isReady, let task = activeTask {
            onState(true, lastActivityAt)
            sendSubscribe(operationId: operationId, lastEventId: lastEventId, on: task)
        } else if !isConnecting && !isHedging,
                  GatewayStreamClient.deriveWebSocketBaseURL(from: self.gatewayUrl) != nil {
            reconnectTask?.cancel()
            reconnectTask = nil
            startConnectIfNeeded()
        }
        return subId
    }

    func unregister(operationId: String, id: UUID) {
        guard let existing = subscribers[operationId], existing.id == id else { return }
        subscribers.removeValue(forKey: operationId)
        if isReady, let task = activeTask {
            wsSendJSON(["type": "unsubscribe", "operationId": operationId], on: task)
        }
        if subscribers.isEmpty && !keepWarm {
            reconnectTask?.cancel()
            reconnectTask = nil
            tearDownTransport(notifySubscribers: false)
        }
    }

    private func updateGatewayAndToken(gatewayUrl: String?, token: String?) {
        if let rawGw = gatewayUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !rawGw.isEmpty {
            if self.gatewayUrl != rawGw {
                self.gatewayUrl = rawGw
                if activeTask != nil || isConnecting || isHedging {
                    reconnectTask?.cancel()
                    reconnectTask = nil
                    tearDownTransport(notifySubscribers: true)
                }
            }
        }
        if let rawTok = token?.trimmingCharacters(in: .whitespacesAndNewlines), !rawTok.isEmpty {
            let changed = (self.token != rawTok)
            self.token = rawTok
            self.needsTokenRefresh = false
            self.isUnauthorized = false
            if changed {
                self.authRetryAttempts = 0
            }
            if tokenFetchTask != nil {
                tokenFetchTask?.cancel()
                tokenFetchTask = nil
                isConnecting = false
            }
        }
    }

    private func buildV2WebSocketURL(base: String, token: String) -> URL? {
        let encodedToken = TRPCClient.percentEncodeQueryValue(token)
        let encodedClient = TRPCClient.percentEncodeQueryValue(clientId)
        return URL(string: "\(base)/v2/ws?token=\(encodedToken)&clientId=\(encodedClient)")
    }

    private func sendSubscribe(operationId: String, lastEventId: String?, on task: URLSessionWebSocketTask) {
        var payload: [String: Any] = [
            "type": "subscribe",
            "operationId": operationId,
        ]
        if let lastEventId, !lastEventId.isEmpty {
            payload["lastEventId"] = lastEventId
        }
        wsSendJSON(payload, on: task)
    }

    private func startConnectIfNeeded() {
        guard !isReady, !isConnecting, !isHedging, !isUnauthorized else { return }
        guard keepWarm || !subscribers.isEmpty else { return }
        guard let wsBase = GatewayStreamClient.deriveWebSocketBaseURL(from: gatewayUrl) else { return }

        if needsTokenRefresh || (token?.isEmpty ?? true) {
            isConnecting = true
            lastConnectAttemptAt = Date()
            connectionGeneration &+= 1
            let gen = connectionGeneration
            tokenFetchTask?.cancel()
            tokenFetchTask = Task { [weak self] in
                await self?.fetchTokenAndLaunchHedge(generation: gen)
            }
            return
        }

        guard let currentToken = token, !currentToken.isEmpty else { return }
        launchHedgeWave(wsBase: wsBase, token: currentToken)
    }

    private func fetchTokenAndLaunchHedge(generation: UInt64) async {
        defer {
            if connectionGeneration == generation {
                tokenFetchTask = nil
            }
        }
        do {
            let fresh = try await api.issueGatewayToken(topicId: nil)
            guard !Task.isCancelled, connectionGeneration == generation else { return }
            isConnecting = false
            guard let fresh, !fresh.isEmpty else {
                if token?.isEmpty ?? true {
                    needsTokenRefresh = true
                }
                scheduleReconnect(flushFirst: false)
                return
            }
            token = fresh
            needsTokenRefresh = false
            guard keepWarm || !subscribers.isEmpty,
                  let wsBase = GatewayStreamClient.deriveWebSocketBaseURL(from: gatewayUrl) else {
                return
            }
            launchHedgeWave(wsBase: wsBase, token: fresh)
        } catch let error as APIError where error.isUnauthorized {
            guard !Task.isCancelled, connectionGeneration == generation else { return }
            isConnecting = false
            handleTerminalUnauthorized()
        } catch {
            guard !Task.isCancelled, connectionGeneration == generation else { return }
            isConnecting = false
            if token?.isEmpty ?? true {
                needsTokenRefresh = true
            }
            scheduleReconnect(flushFirst: false)
        }
    }

    private func launchHedgeWave(wsBase: String, token: String) {
        guard let wsURL = buildV2WebSocketURL(base: wsBase, token: token) else { return }

        cancelHedgeWave()
        connectionGeneration &+= 1
        let gen = connectionGeneration

        isConnecting = true
        isHedging = true
        lastConnectAttemptAt = Date()
        hedgeFinishedCount = 0
        hedgeTotalCount = Self.hedgeDelaysNs.count

        startHedgeCandidate(id: 0, url: wsURL, generation: gen)

        hedgeSchedulerTask = Task { [weak self] in
            var elapsedNs: UInt64 = 0
            for index in 1..<Self.hedgeDelaysNs.count {
                let targetNs = Self.hedgeDelaysNs[index]
                let deltaNs = targetNs > elapsedNs ? (targetNs - elapsedNs) : 0
                elapsedNs = targetNs
                if deltaNs > 0 {
                    try? await Task.sleep(nanoseconds: deltaNs)
                }
                guard !Task.isCancelled else { return }
                await self?.spawnHedgeCandidateIfActive(id: index, url: wsURL, generation: gen)
            }
        }
    }

    private func spawnHedgeCandidateIfActive(id: Int, url: URL, generation: UInt64) {
        guard connectionGeneration == generation, isHedging, !isReady, (keepWarm || !subscribers.isEmpty) else {
            return
        }
        startHedgeCandidate(id: id, url: url, generation: generation)
    }

    private func startHedgeCandidate(id: Int, url: URL, generation: UInt64) {
        var request = URLRequest(url: url)
        request.timeoutInterval = Self.requestTimeoutSeconds
        request.assumesHTTP3Capable = false
        let task = urlSession.webSocketTask(with: request)
        task.maximumMessageSize = GatewayStreamClient.maxMessageBytes

        let candidateReceive: Task<Void, Never> = Task { [weak self] in
            guard let self else { return }
            await self.runHedgeCandidateLoop(id: id, task: task, generation: generation)
        }
        let candidateWatchdog: Task<Void, Never> = Task { [weak self] in
            try? await Task.sleep(nanoseconds: GatewayStreamClient.connectWatchdogNs)
            guard !Task.isCancelled, let self else { return }
            await self.handleHedgeCandidateFailed(id: id, generation: generation)
        }

        hedgeCandidates[id] = HedgeCandidate(
            id: id,
            task: task,
            receiveTask: candidateReceive,
            watchdogTask: candidateWatchdog
        )
        task.resume()
    }

    private func runHedgeCandidateLoop(id: Int, task: URLSessionWebSocketTask, generation: UInt64) async {
        while !Task.isCancelled && connectionGeneration == generation && isHedging && hedgeCandidates[id] != nil {
            do {
                let message = try await task.receive()
                guard !Task.isCancelled, connectionGeneration == generation else {
                    task.cancel(with: .goingAway, reason: nil)
                    return
                }
                guard let text = wsDecodeMessage(message), !text.isEmpty else {
                    continue
                }
                let meta = Self.inspectFrameMetadata(text)
                if meta.type == "ready" {
                    if promoteHedgeWinner(id: id, generation: generation) {
                        await runActiveReceiveLoop(task: task, generation: generation)
                    } else {
                        task.cancel(with: .goingAway, reason: nil)
                    }
                    return
                }
                if meta.isAuthFailure {
                    handleHedgeAuthFailure(id: id, generation: generation)
                    return
                }
            } catch {
                if connectionGeneration == generation {
                    handleHedgeCandidateFailed(id: id, generation: generation)
                }
                return
            }
        }
    }

    private func promoteHedgeWinner(id: Int, generation: UInt64) -> Bool {
        guard connectionGeneration == generation, isHedging,
              let winner = hedgeCandidates.removeValue(forKey: id) else {
            return false
        }

        winner.watchdogTask.cancel()
        hedgeSchedulerTask?.cancel()
        hedgeSchedulerTask = nil
        for (_, loser) in hedgeCandidates {
            loser.watchdogTask.cancel()
            loser.receiveTask.cancel()
            loser.task.cancel(with: .goingAway, reason: nil)
        }
        hedgeCandidates.removeAll()

        isHedging = false
        isConnecting = false
        isReady = true
        activeTask = winner.task
        receiveTask = winner.receiveTask
        reconnectAttempts = 0
        authRetryAttempts = 0
        needsTokenRefresh = false
        let now = Date()
        lastActivityAt = now

        startHeartbeat(for: winner.task, generation: generation)
        for sub in subscribers.values {
            sub.onState(true, now)
            sendSubscribe(operationId: sub.operationId, lastEventId: sub.lastEventId, on: winner.task)
        }
        return true
    }

    private func handleHedgeAuthFailure(id: Int, generation: UInt64) {
        guard connectionGeneration == generation, isHedging, hedgeCandidates[id] != nil else { return }
        handleAuthFailure()
    }

    private func handleHedgeCandidateFailed(id: Int, generation: UInt64) {
        guard connectionGeneration == generation, isHedging,
              let candidate = hedgeCandidates.removeValue(forKey: id) else {
            return
        }
        candidate.watchdogTask.cancel()
        candidate.receiveTask.cancel()
        candidate.task.cancel(with: .goingAway, reason: nil)
        hedgeFinishedCount += 1

        if hedgeFinishedCount >= hedgeTotalCount {
            hedgeSchedulerTask?.cancel()
            hedgeSchedulerTask = nil
            isHedging = false
            isConnecting = false
            if !isUnauthorized && (keepWarm || !subscribers.isEmpty) {
                scheduleReconnect(flushFirst: true)
            }
        }
    }

    private func cancelHedgeWave() {
        hedgeSchedulerTask?.cancel()
        hedgeSchedulerTask = nil
        for (_, candidate) in hedgeCandidates {
            candidate.watchdogTask.cancel()
            candidate.receiveTask.cancel()
            candidate.task.cancel(with: .goingAway, reason: nil)
        }
        hedgeCandidates.removeAll()
        hedgeFinishedCount = 0
        hedgeTotalCount = 0
    }

    private func runActiveReceiveLoop(task: URLSessionWebSocketTask, generation: UInt64) async {
        while !Task.isCancelled && connectionGeneration == generation && activeTask === task {
            do {
                let message = try await task.receive()
                guard !Task.isCancelled, connectionGeneration == generation, activeTask === task else {
                    break
                }
                lastActivityAt = Date()
                guard let text = wsDecodeMessage(message), !text.isEmpty else {
                    continue
                }
                let meta = Self.inspectFrameMetadata(text)
                if meta.isAuthFailure {
                    task.cancel(with: .normalClosure, reason: nil)
                    handleActiveAuthFailure(generation: generation)
                    return
                }
                if let opId = meta.operationId, !opId.isEmpty, var sub = subscribers[opId] {
                    if meta.type == "agent_event", let eid = meta.eventId, !eid.isEmpty {
                        sub.lastEventId = eid
                        subscribers[opId] = sub
                    }
                    sub.onFrame(text)
                }
            } catch {
                if connectionGeneration == generation && activeTask === task {
                    handleActiveDisconnect(generation: generation, flushFirst: true)
                }
                return
            }
        }
    }

    private func startHeartbeat(for task: URLSessionWebSocketTask, generation: UInt64) {
        heartbeatTask?.cancel()
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: GatewayStreamClient.heartbeatIntervalNs)
                guard !Task.isCancelled, let self else { break }
                let ok = await self.probeSocketHealth(task: task, generation: generation, sendHeartbeatJSON: true)
                if !ok { break }
            }
        }
    }

    private func sendQuickPing(on task: URLSessionWebSocketTask, generation: UInt64) {
        guard quickPingTask == nil else { return }
        quickPingTask = Task { [weak self] in
            await self?.runQuickPing(task: task, generation: generation)
        }
    }

    private func runQuickPing(task: URLSessionWebSocketTask, generation: UInt64) async {
        defer {
            if connectionGeneration == generation {
                quickPingTask = nil
            }
        }
        _ = await probeSocketHealth(task: task, generation: generation, sendHeartbeatJSON: false)
    }

    private func probeSocketHealth(
        task: URLSessionWebSocketTask,
        generation: UInt64,
        sendHeartbeatJSON: Bool
    ) async -> Bool {
        guard !Task.isCancelled, connectionGeneration == generation, isReady, activeTask === task else {
            return false
        }
        let pingOk = await wsSendPingWithTimeout(on: task, timeoutNs: GatewayStreamClient.pingTimeoutNs)
        guard !Task.isCancelled, connectionGeneration == generation, isReady, activeTask === task else {
            return false
        }
        if !pingOk {
            handleActiveDisconnect(generation: generation, flushFirst: true)
            return false
        }
        lastActivityAt = Date()
        if sendHeartbeatJSON {
            let jsonOk = await wsSendJSONCheckedWithTimeout(
                ["type": "heartbeat"],
                on: task,
                timeoutNs: GatewayStreamClient.pingTimeoutNs
            )
            guard !Task.isCancelled, connectionGeneration == generation, isReady, activeTask === task else {
                return false
            }
            if !jsonOk {
                handleActiveDisconnect(generation: generation, flushFirst: true)
                return false
            }
        }
        return true
    }

    private func handleActiveAuthFailure(generation: UInt64) {
        guard connectionGeneration == generation else { return }
        handleAuthFailure()
    }

    private func handleAuthFailure() {
        tearDownTransport(notifySubscribers: true)
        reconnectTask?.cancel()
        reconnectTask = nil
        if authRetryAttempts >= Self.maxAuthRetries {
            handleTerminalUnauthorized()
            return
        }
        authRetryAttempts += 1
        needsTokenRefresh = true
        token = nil
        if keepWarm || !subscribers.isEmpty {
            startConnectIfNeeded()
        }
    }

    private func handleTerminalUnauthorized() {
        isUnauthorized = true
        keepWarm = false
        needsTokenRefresh = false
        token = nil
        reconnectTask?.cancel()
        reconnectTask = nil
        let callbacks = subscribers.values.map(\.onUnauthorized)
        tearDownTransport(notifySubscribers: false)
        for callback in callbacks {
            callback()
        }
    }

    private func handleActiveDisconnect(generation: UInt64, flushFirst: Bool) {
        guard connectionGeneration == generation else { return }
        tearDownTransport(notifySubscribers: true)
        if !isUnauthorized && (keepWarm || !subscribers.isEmpty) {
            scheduleReconnect(flushFirst: flushFirst)
        }
    }

    private func tearDownTransport(notifySubscribers: Bool) {
        let wasReady = isReady
        connectionGeneration &+= 1
        isReady = false
        isConnecting = false
        isHedging = false

        tokenFetchTask?.cancel()
        tokenFetchTask = nil
        cancelHedgeWave()
        heartbeatTask?.cancel()
        heartbeatTask = nil
        quickPingTask?.cancel()
        quickPingTask = nil
        receiveTask?.cancel()
        receiveTask = nil

        if let task = activeTask {
            task.cancel(with: .goingAway, reason: nil)
            activeTask = nil
        }

        if notifySubscribers && wasReady {
            let now = Date()
            for sub in subscribers.values {
                sub.onState(false, now)
            }
        }
    }

    private func scheduleReconnect(flushFirst: Bool) {
        guard !isReady, !isConnecting, !isHedging, !isUnauthorized else { return }
        guard keepWarm || !subscribers.isEmpty else { return }
        guard reconnectTask == nil else { return }

        let attempt = reconnectAttempts
        let baseDelaySec: Double
        if attempt < Self.fastRetryDelaysSeconds.count {
            baseDelaySec = Self.fastRetryDelaysSeconds[attempt]
        } else {
            baseDelaySec = min(5.0, attempt < 12 ? 3.5 : 5.0)
        }
        let jitter = Double.random(in: 0...(min(0.25, baseDelaySec * 0.25)))
        let delaySec = min(5.0, baseDelaySec + jitter)
        let delayNs = UInt64(delaySec * 1_000_000_000)
        reconnectAttempts = min(reconnectAttempts + 1, 100)

        let gen = connectionGeneration
        let session = urlSession
        reconnectTask = Task { [weak self] in
            if flushFirst {
                await TRPCClient.flushSession(session)
            }
            guard !Task.isCancelled else { return }
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled else { return }
            await self?.performScheduledReconnect(generation: gen)
        }
    }

    private func performScheduledReconnect(generation: UInt64) {
        guard connectionGeneration == generation else { return }
        reconnectTask = nil
        startConnectIfNeeded()
    }

    private static func inspectFrameMetadata(_ text: String) -> FrameMetadata {
        guard let data = text.data(using: .utf8),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return FrameMetadata(type: "", operationId: nil, eventId: nil, code: nil)
        }
        let type = dict["type"] as? String ?? ""
        let operationId = dict["operationId"] as? String
        let eventId = (dict["id"] as? String) ?? (dict["eventId"] as? String)
        let code = dict["code"] as? String
        return FrameMetadata(type: type, operationId: operationId, eventId: eventId, code: code)
    }
}

actor GatewayStreamClient {
    static let heartbeatIntervalSeconds: Double = 7.5
    static let connectWatchdogSeconds: Double = 2.8
    static let pingTimeoutSeconds: Double = 3.5

    fileprivate static let maxMessageBytes = 4 * 1024 * 1024
    private static let maxReconnectAttempts = 24
    private static let maxAuthRetries = 3
    fileprivate static let heartbeatIntervalNs: UInt64 = 7_500_000_000
    fileprivate static let connectWatchdogNs: UInt64 = 2_800_000_000
    fileprivate static let pingTimeoutNs: UInt64 = 3_500_000_000
    private static let pollFastIntervalNs: UInt64 = 1_500_000_000
    private static let pollStaleWsIntervalNs: UInt64 = 2_000_000_000
    private static let pollHealthyIntervalNs: UInt64 = 3_500_000_000
    private static let pollQuickIntervalNs: UInt64 = 450_000_000

    private enum HubEvent: Sendable {
        case frame(String)
        case state(ready: Bool, activityAt: Date)
        case unauthorized
    }

    private let gatewayUrl: String?
    private let operationId: String
    private let topicId: String
    private let api: LobeAPIClient
    private let urlSession: URLSession
    private let hub: GatewayConnectionHub?
    private let clientId: String

    private var token: String?
    private var parser: GatewayStreamParser
    private var continuation: AsyncStream<GatewayStreamEvent>.Continuation?
    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var connectWatchdogTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var hubSubscriptionId: UUID?
    private var hubEventContinuation: AsyncStream<HubEvent>.Continuation?
    private var hubConsumeTask: Task<Void, Never>?

    private var isStopped = false
    private var isPolling = false
    private var streamGeneration: UInt64 = 0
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
        urlSession: URLSession = .shared,
        hub: GatewayConnectionHub? = nil
    ) {
        self.gatewayUrl = gatewayUrl
        self.operationId = operationId
        self.topicId = topicId
        self.token = initialToken
        self.api = api
        self.urlSession = urlSession
        self.hub = hub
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
        isPolling = false
        streamGeneration &+= 1
        let gen = streamGeneration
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
            Task { await self.beginStreaming(generation: gen) }
        }
    }

    func stop() {
        stopInternal(sendUnsubscribe: true)
    }

    func nudge() async {
        guard !isStopped else { return }
        reconnectAttempts = 0
        scheduleNextPoll(delayNs: 0)
        if let hub {
            await hub.nudge(gatewayUrl: gatewayUrl, token: token)
            return
        }
        if !wsReady || webSocketTask == nil || Date().timeIntervalSince(lastWsActivityAt) > 10 {
            reconnectTask?.cancel()
            reconnectTask = nil
            if Self.deriveWebSocketBaseURL(from: gatewayUrl) != nil {
                connectWebSocket()
            }
        }
    }

    private func beginStreaming(generation: UInt64) async {
        guard !isStopped, streamGeneration == generation else { return }
        let hasGateway = Self.deriveWebSocketBaseURL(from: gatewayUrl) != nil
        if hasGateway, let hub {
            await attachToHub(hub, generation: generation)
        } else if hasGateway {
            connectWebSocket()
        }
        guard !isStopped, streamGeneration == generation else { return }
        scheduleNextPoll(delayNs: Self.pollFastIntervalNs)
    }

    private func attachToHub(_ hub: GatewayConnectionHub, generation: UInt64) async {
        var capturedContinuation: AsyncStream<HubEvent>.Continuation?
        let hubStream = AsyncStream<HubEvent> { cont in
            capturedContinuation = cont
        }
        guard let streamCont = capturedContinuation else { return }
        hubEventContinuation = streamCont
        hubConsumeTask?.cancel()
        hubConsumeTask = Task { [weak self] in
            for await event in hubStream {
                guard !Task.isCancelled, let self else { break }
                await self.handleHubEvent(event, generation: generation)
            }
        }

        let initialToken = (token?.isEmpty == false) ? token : nil
        let subId = await hub.register(
            operationId: operationId,
            lastEventId: parser.lastEventId,
            gatewayUrl: gatewayUrl,
            token: initialToken,
            onFrame: { frame in
                streamCont.yield(.frame(frame))
            },
            onState: { ready, activityAt in
                streamCont.yield(.state(ready: ready, activityAt: activityAt))
            },
            onUnauthorized: {
                streamCont.yield(.unauthorized)
            }
        )

        if isStopped || streamGeneration != generation {
            await hub.unregister(operationId: operationId, id: subId)
            return
        }
        hubSubscriptionId = subId
    }

    private func handleHubEvent(_ event: HubEvent, generation: UInt64) {
        guard !isStopped, streamGeneration == generation else { return }
        switch event {
        case .state(let ready, let activityAt):
            let wasReady = wsReady
            wsReady = ready
            lastWsActivityAt = activityAt
            if ready {
                wsEverReady = true
                reconnectAttempts = 0
                authRetryAttempts = 0
                if !wasReady {
                    parser.resetSnapshotSeqs()
                    continuation?.yield(.connected(protocolVersion: 2))
                }
            } else if wasReady {
                scheduleNextPoll(delayNs: Self.pollFastIntervalNs)
            }

        case .unauthorized:
            continuation?.yield(.unauthorized)
            continuation?.yield(.failed(message: "Session expired. Please sign in again."))
            stopInternal(sendUnsubscribe: false)

        case .frame(let text):
            lastWsActivityAt = Date()
            let output = parser.parseFrame(text)
            for streamEvent in output.events {
                if case .connected = streamEvent {
                    wsReady = true
                    wsEverReady = true
                }
                continuation?.yield(streamEvent)
            }
            switch output.action {
            case .scheduleQuickPoll:
                scheduleNextPoll(delayNs: Self.pollQuickIntervalNs)
            case .closeAndFinish:
                stopInternal(sendUnsubscribe: false)
            case .sendSubscribe, .sendResume, .refreshTokenAndReconnect, nil:
                break
            }
        }
    }

    private func stopInternal(sendUnsubscribe: Bool) {
        isStopped = true
        wsReady = false
        streamGeneration &+= 1
        receiveTask?.cancel()
        receiveTask = nil
        connectWatchdogTask?.cancel()
        connectWatchdogTask = nil
        heartbeatTask?.cancel()
        heartbeatTask = nil
        pollTask?.cancel()
        pollTask = nil
        reconnectTask?.cancel()
        reconnectTask = nil
        hubConsumeTask?.cancel()
        hubConsumeTask = nil
        hubEventContinuation?.finish()
        hubEventContinuation = nil

        if let hub, let subId = hubSubscriptionId {
            hubSubscriptionId = nil
            let opId = operationId
            Task { await hub.unregister(operationId: opId, id: subId) }
        }

        if let task = webSocketTask {
            if sendUnsubscribe && protocolVersion == 2 {
                wsSendJSON(["type": "unsubscribe", "operationId": operationId], on: task)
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
        guard !isStopped, hub == nil else { return }
        guard let wsBase = Self.deriveWebSocketBaseURL(from: gatewayUrl) else { return }

        guard let currentToken = token, !currentToken.isEmpty else {
            needsTokenRefresh = true
            scheduleReconnect(flushFirst: false)
            return
        }

        guard let wsURL = buildWebSocketURL(base: wsBase, token: currentToken) else {
            return
        }

        receiveTask?.cancel()
        connectWatchdogTask?.cancel()
        heartbeatTask?.cancel()
        webSocketTask?.cancel(with: .goingAway, reason: nil)

        var request = URLRequest(url: wsURL)
        request.timeoutInterval = 8
        request.assumesHTTP3Capable = false
        let task = urlSession.webSocketTask(with: request)
        task.maximumMessageSize = Self.maxMessageBytes
        webSocketTask = task
        wsReady = false
        lastWsActivityAt = Date()

        let connProtocol = protocolVersion
        task.resume()

        if connProtocol == 1 {
            wsSendJSON(["type": "auth", "token": currentToken], on: task)
        }

        connectWatchdogTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.connectWatchdogNs)
            guard !Task.isCancelled else { return }
            await self?.handleConnectWatchdogTimeout(for: task, connProtocol: connProtocol)
        }

        receiveTask = Task { [weak self] in
            await self?.runReceiveLoop(task: task, connProtocol: connProtocol)
        }
    }

    private func handleConnectWatchdogTimeout(for task: URLSessionWebSocketTask, connProtocol: Int) {
        guard !isStopped, webSocketTask === task, !wsReady else { return }
        task.cancel(with: .goingAway, reason: nil)
        handleDisconnect(readyInThisConn: false, connProtocol: connProtocol)
    }

    private func runReceiveLoop(task: URLSessionWebSocketTask, connProtocol: Int) async {
        var readyInThisConn = false
        while !Task.isCancelled && !isStopped && webSocketTask === task {
            do {
                let message = try await task.receive()
                if isStopped || webSocketTask !== task { break }
                lastWsActivityAt = Date()
                guard let text = wsDecodeMessage(message), !text.isEmpty else { continue }

                let output = parser.parseFrame(text)
                for event in output.events {
                    if case .connected = event {
                        readyInThisConn = true
                        wsReady = true
                        wsEverReady = true
                        preReadyV2Failures = 0
                        reconnectAttempts = 0
                        authRetryAttempts = 0
                        connectWatchdogTask?.cancel()
                        connectWatchdogTask = nil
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
                    wsSendJSON(payload, on: task)

                case .sendResume(let lastId):
                    var payload: [String: Any] = [
                        "type": "resume",
                        "wantStatus": true,
                    ]
                    if let lastId, !lastId.isEmpty {
                        payload["lastEventId"] = lastId
                    }
                    wsSendJSON(payload, on: task)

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
        connectWatchdogTask?.cancel()
        connectWatchdogTask = nil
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
                let session = urlSession
                Task { await TRPCClient.flushSession(session) }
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
        scheduleReconnect(flushFirst: true)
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
                let pingOk = await wsSendPingWithTimeout(on: task, timeoutNs: Self.pingTimeoutNs)
                guard !Task.isCancelled else { break }
                if !pingOk {
                    await self.handleHeartbeatFailure(for: task)
                    break
                }
                let jsonOk = await wsSendJSONCheckedWithTimeout(
                    ["type": "heartbeat"],
                    on: task,
                    timeoutNs: Self.pingTimeoutNs
                )
                guard !Task.isCancelled else { break }
                if !jsonOk {
                    await self.handleHeartbeatFailure(for: task)
                    break
                }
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

    private func scheduleReconnect(flushFirst: Bool = false) {
        guard !isStopped, hub == nil, reconnectTask == nil else { return }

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

        let session = urlSession
        reconnectTask = Task { [weak self] in
            if flushFirst {
                await TRPCClient.flushSession(session)
            }
            guard !Task.isCancelled else { return }
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled else { return }
            await self?.performReconnect()
        }
    }

    private func performReconnect() async {
        reconnectTask = nil
        guard !isStopped, hub == nil else { return }

        if needsTokenRefresh {
            do {
                let fresh = try await api.issueGatewayToken(topicId: topicId)
                guard !isStopped else { return }
                guard let fresh, !fresh.isEmpty else {
                    scheduleReconnect(flushFirst: false)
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
                scheduleReconnect(flushFirst: false)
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
        guard !isStopped, !isPolling else { return }
        let gen = streamGeneration
        isPolling = true
        defer {
            if streamGeneration == gen {
                isPolling = false
            }
        }
        pollCount += 1

        do {
            let status = try await api.getOperationStatus(operationId: operationId)
            guard !isStopped, streamGeneration == gen else { return }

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
            guard !isStopped, streamGeneration == gen else { return }
            continuation?.yield(.unauthorized)
            continuation?.yield(.failed(message: "Session expired. Please sign in again."))
            stopInternal(sendUnsubscribe: false)
            return
        } catch {
            // Ignore transient network poll errors; retry on schedule
        }

        if !isStopped, streamGeneration == gen {
            scheduleNextPoll()
        }
    }
}
