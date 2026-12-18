import Foundation

private final class NetworkActivityClock: @unchecked Sendable {
    private let lock = NSLock()
    private var lastResponseAt: Date?

    func markNow() {
        lock.lock()
        lastResponseAt = Date()
        lock.unlock()
    }

    func secondsSinceLast() -> TimeInterval {
        lock.lock()
        let ts = lastResponseAt
        lock.unlock()
        guard let ts else { return .infinity }
        return max(0, Date().timeIntervalSince(ts))
    }
}

private actor WarmProbeCoordinator {
    private var inFlight: Task<Bool, Never>?

    func run(_ operation: @escaping @Sendable () async -> Bool) async -> Bool {
        if let existing = inFlight {
            return await existing.value
        }
        let task = Task { await operation() }
        inFlight = task
        let result = await task.value
        inFlight = nil
        return result
    }
}

final class TRPCClient: Sendable {
    let sessionStore: SessionStore
    let urlSession: URLSession
    let wsSession: URLSession

    private let activityClock = NetworkActivityClock()
    private let warmProbe = WarmProbeCoordinator()

    static let handshakeRetryDelaysSeconds: [Double] = [0.12, 0.2, 0.3, 0.4, 0.55, 0.7, 0.9, 1.1, 1.4, 1.7]
    static let transientRetryDelaysSeconds: [Double] = [0.25, 0.55, 1.0, 1.6]
    static let retryableHTTPStatusCodes: Set<Int> = [408, 502, 503, 504]
    static let defaultRequestTimeout: TimeInterval = 15

    var secondsSinceLastActivity: TimeInterval {
        activityClock.secondsSinceLast()
    }

    init(sessionStore: SessionStore, urlSession: URLSession? = nil, wsSession: URLSession? = nil) {
        self.sessionStore = sessionStore
        if let urlSession {
            self.urlSession = urlSession
        } else {
            let config = URLSessionConfiguration.default
            config.httpShouldSetCookies = false
            config.httpCookieAcceptPolicy = .never
            config.httpCookieStorage = nil
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            // Keep concurrency tight (2) so normal traffic multiplexes over HTTP/2 while a
            // single silently-dropped idle socket cannot head-of-line block retries or sends.
            config.httpMaximumConnectionsPerHost = 2
            // Surface transport/handshake errors immediately to our retry loop instead of
            // silently stalling until timeoutIntervalForResource.
            config.waitsForConnectivity = false
            config.timeoutIntervalForRequest = 20
            config.timeoutIntervalForResource = 75
            config.tlsMinimumSupportedProtocolVersion = .TLSv12
            self.urlSession = URLSession(configuration: config)
        }
        if let wsSession {
            self.wsSession = wsSession
        } else {
            let wsConfig = URLSessionConfiguration.default
            wsConfig.httpShouldSetCookies = false
            wsConfig.httpCookieAcceptPolicy = .never
            wsConfig.httpCookieStorage = nil
            wsConfig.requestCachePolicy = .reloadIgnoringLocalCacheData
            wsConfig.httpMaximumConnectionsPerHost = 6
            wsConfig.waitsForConnectivity = false
            wsConfig.timeoutIntervalForRequest = 30
            wsConfig.timeoutIntervalForResource = 3600
            wsConfig.tlsMinimumSupportedProtocolVersion = .TLSv12
            self.wsSession = URLSession(configuration: wsConfig)
        }
    }

    func queryRaw(
        _ procedure: String,
        input: JSONValue? = nil,
        timeoutInterval: TimeInterval? = nil
    ) async throws -> JSONValue {
        let encodedInput = try SuperJSON.encodeBatchInput(input)
        let inputString = String(data: encodedInput, encoding: .utf8) ?? "{\"0\":{\"json\":null}}"
        let encodedQuery = Self.percentEncodeQueryValue(inputString)
        let path = "/trpc/lambda/\(procedure)?batch=1&input=\(encodedQuery)"

        var request = try await makeAuthenticatedRequest(pathOrURL: path, method: "GET")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = timeoutInterval ?? Self.defaultRequestTimeout
        return try await execute(request: request, procedure: procedure, isIdempotentOverride: true)
    }

    func mutateRaw(
        _ procedure: String,
        input: JSONValue? = nil,
        meta: JSONValue? = nil,
        idempotent: Bool = false,
        timeoutInterval: TimeInterval? = nil
    ) async throws -> JSONValue {
        let body = try SuperJSON.encodeBatchInput(input, meta: meta)
        let path = "/trpc/lambda/\(procedure)?batch=1"

        var request = try await makeAuthenticatedRequest(pathOrURL: path, method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = body
        request.timeoutInterval = timeoutInterval ?? Self.defaultRequestTimeout
        return try await execute(request: request, procedure: procedure, isIdempotentOverride: idempotent)
    }

    func query<T: Decodable>(
        _ procedure: String,
        input: JSONValue? = nil,
        timeoutInterval: TimeInterval? = nil,
        as type: T.Type = T.self
    ) async throws -> T {
        let raw = try await queryRaw(procedure, input: input, timeoutInterval: timeoutInterval)
        return try decode(raw, as: type, procedure: procedure)
    }

    func mutate<T: Decodable>(
        _ procedure: String,
        input: JSONValue? = nil,
        idempotent: Bool = false,
        timeoutInterval: TimeInterval? = nil,
        as type: T.Type = T.self
    ) async throws -> T {
        let raw = try await mutateRaw(procedure, input: input, idempotent: idempotent, timeoutInterval: timeoutInterval)
        return try decode(raw, as: type, procedure: procedure)
    }

    private struct TranscribeResponse: Decodable {
        let text: String?
        let language: String?
    }

    func transcribeAudio(data: Data, mimeType: String) async throws -> (text: String, language: String?) {
        var request = try await makeAuthenticatedRequest(pathOrURL: "/api/studio/transcribe", method: "POST")
        let normalizedMime = mimeType.trimmingCharacters(in: .whitespacesAndNewlines)
        request.setValue(normalizedMime.isEmpty ? "audio/m4a" : normalizedMime, forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = data
        request.timeoutInterval = 25

        let (responseData, response) = try await Self.performData(
            request,
            using: urlSession,
            isIdempotent: true,
            category: "stt",
            label: "POST /api/studio/transcribe"
        )
        await captureCookies(from: response)

        guard let http = response as? HTTPURLResponse else {
            throw APIError.networkError("Unexpected non-HTTP response on POST /api/studio/transcribe")
        }
        activityClock.markNow()

        if http.statusCode == 401 {
            throw APIError.unauthorized("Session expired")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.httpError(statusCode: http.statusCode, message: "Transcription failed")
        }

        let decoded: TranscribeResponse
        do {
            decoded = try JSONDecoder().decode(TranscribeResponse.self, from: responseData)
        } catch {
            throw APIError.decodingError("\(error.localizedDescription) (POST /api/studio/transcribe)")
        }
        return (decoded.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "", decoded.language)
    }

    /// Flushes idle pooled connections so subsequent requests open fresh TCP/TLS sockets.
    func flushIdleConnections() async {
        await Self.flushSession(urlSession)
    }

    static func flushSession(_ session: URLSession) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            session.flush {
                continuation.resume()
            }
        }
    }

    /// Sends a lightweight coalesced `HEAD /` probe when the connection has been idle past
    /// `maxIdleSeconds` so stale HTTP/2 sockets are refreshed before sending non-idempotent POSTs.
    @discardableResult
    func ensureWarmConnection(maxIdleSeconds: TimeInterval = 6.5, timeout: TimeInterval = 4.5) async -> Bool {
        if secondsSinceLastActivity < maxIdleSeconds {
            return true
        }
        return await probeWarmConnection(timeout: timeout)
    }

    @discardableResult
    func probeWarmConnection(timeout: TimeInterval = 4.5) async -> Bool {
        await warmProbe.run { [self] in
            do {
                var request = try await makeAuthenticatedRequest(pathOrURL: "/", method: "HEAD")
                request.timeoutInterval = timeout
                let (_, response) = try await Self.performData(
                    request,
                    using: urlSession,
                    isIdempotent: true,
                    category: "keepalive",
                    label: "HEAD /"
                )
                if response is HTTPURLResponse {
                    activityClock.markNow()
                    return true
                }
                return false
            } catch {
                await DiagnosticsLogger.shared.log("keepalive", "Warm probe failed: \(error.localizedDescription)")
                return false
            }
        }
    }

    func makeAuthenticatedRequest(pathOrURL: String, method: String = "GET") async throws -> URLRequest {
        let serverURLString = await sessionStore.currentServerURL()
        let resolvedURL: URL

        if pathOrURL.hasPrefix("http://") || pathOrURL.hasPrefix("https://") {
            guard let url = URL(string: pathOrURL) else {
                throw APIError.invalidServerURL
            }
            resolvedURL = url
        } else {
            guard let base = serverURLString, !base.isEmpty else {
                throw APIError.notAuthenticated
            }
            let suffix = pathOrURL.hasPrefix("/") ? pathOrURL : "/\(pathOrURL)"
            guard let url = URL(string: "\(base)\(suffix)") else {
                throw APIError.invalidServerURL
            }
            resolvedURL = url
        }

        var request = URLRequest(url: resolvedURL)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        request.assumesHTTP3Capable = false
        request.cachePolicy = .reloadIgnoringLocalCacheData
        // Explicitly omit Origin header so Better-Auth CSRF accepts native requests.

        if let cookieHeader = await sessionStore.cookieHeader(for: resolvedURL), !cookieHeader.isEmpty {
            request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }
        return request
    }

    func captureCookies(from response: URLResponse) async {
        guard let http = response as? HTTPURLResponse,
              let url = http.url else {
            return
        }
        var headers: [String: String] = [:]
        for (rawKey, rawValue) in http.allHeaderFields {
            guard let key = rawKey as? String else { continue }
            if let value = rawValue as? String {
                headers[key] = value
            }
        }
        guard !headers.isEmpty else { return }
        try? await sessionStore.mergeSetCookieHeaders(headers, for: url)
    }

    func decode<T: Decodable>(_ value: JSONValue, as type: T.Type = T.self, procedure: String = "") throws -> T {
        if let direct = value as? T {
            return direct
        }
        do {
            let data = try JSONEncoder().encode(value)
            return try Self.makeDecoder().decode(T.self, from: data)
        } catch {
            let context = procedure.isEmpty ? "" : " (\(procedure))"
            throw APIError.decodingError("\(error.localizedDescription)\(context)")
        }
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            if let date = DateParser.decodeFlexibleDate(from: decoder) {
                return date
            }
            throw DecodingError.dataCorrupted(
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Invalid date value")
            )
        }
        return decoder
    }

    static func percentEncodeQueryValue(_ string: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#/:,")
        return string.addingPercentEncoding(withAllowedCharacters: allowed) ?? string
    }

    /// Returns true when the failure occurred before any HTTP request bytes were sent
    /// (DNS, TCP connect, or TLS handshake abort), making retry safe even for POST mutations.
    static func isHandshakeError(_ error: Error) -> Bool {
        guard !(error is CancellationError) else { return false }
        guard let urlError = error as? URLError else { return false }
        switch urlError.code {
        case .secureConnectionFailed, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
            return true
        case .networkConnectionLost:
            // CFNetwork occasionally reports a TLS handshake RST as -1005 wrapping an SSL abort.
            let nsErr = urlError as NSError
            if let domainCode = nsErr.userInfo["_kCFStreamErrorDomainKey"] as? Int, domainCode == 3 {
                return true
            }
            if let underlying = nsErr.userInfo[NSUnderlyingErrorKey] as? NSError,
               underlying.domain == NSOSStatusErrorDomain,
               [-9805, -9806, -9816, -9824, -9836].contains(underlying.code) {
                return true
            }
            return false
        default:
            return false
        }
    }

    /// Returns true when a transport failure is safe and worthwhile to retry directly.
    /// Non-idempotent requests (POST/PUT/etc.) only retry pre-send failures
    /// where the request body could not have been delivered, preventing double-submission.
    static func isRetryable(error: Error, isIdempotent: Bool) -> Bool {
        guard !(error is CancellationError) else { return false }
        if isHandshakeError(error) { return true }
        guard let urlError = error as? URLError else { return false }
        switch urlError.code {
        case .networkConnectionLost, .timedOut, .cannotParseResponse:
            return isIdempotent
        default:
            return false
        }
    }

    /// Returns true when a failed non-idempotent call (e.g. `aiAgent.execAgent`) may have dropped
    /// before reaching the server and should be verified against server state before retrying.
    static func isAmbiguousTransportError(_ error: Error) -> Bool {
        guard !(error is CancellationError) else { return false }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .networkConnectionLost, .timedOut, .secureConnectionFailed, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
                return true
            default:
                return false
            }
        }
        if let apiError = error as? APIError {
            switch apiError {
            case .httpError(let status, _):
                return retryableHTTPStatusCodes.contains(status)
            case .networkError(let msg):
                return msg.contains("-1005") || msg.contains("-1001") || msg.contains("-1200")
                    || msg.contains("-1004") || msg.contains("-1003") || msg.contains("-1006")
            default:
                return false
            }
        }
        return false
    }

    static func retryDelays(for error: Error, isIdempotent: Bool) -> [Double] {
        if isHandshakeError(error) {
            return handshakeRetryDelaysSeconds
        }
        if isRetryable(error: error, isIdempotent: isIdempotent) {
            return transientRetryDelaysSeconds
        }
        return []
    }

    static func mapNetworkError(_ error: Error) -> APIError {
        if let apiError = error as? APIError {
            return apiError
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .dataNotAllowed:
                return .offline
            case .secureConnectionFailed:
                return .networkError("TLS 安全连接失败（握手被中断，-1200），请检查服务器 HTTPS 或网络环境后重试。")
            case .networkConnectionLost:
                return .networkError("网络连接已中断（-1005），请重试。")
            case .cannotConnectToHost:
                return .networkError("无法连接到服务器（-1004），请检查服务器地址或网络后重试。")
            case .timedOut:
                return .networkError("网络请求超时（-1001），请稍后重试。")
            case .cannotFindHost, .dnsLookupFailed:
                return .networkError("无法解析服务器域名（\(urlError.code.rawValue)），请检查地址或 DNS 设置。")
            default:
                return .networkError(urlError.localizedDescription)
            }
        }
        return .networkError(error.localizedDescription)
    }

    static func performData(
        _ request: URLRequest,
        using urlSession: URLSession,
        isIdempotent: Bool,
        category: String = "net",
        label: String = "",
        onRetry: (@Sendable (Int, Int) -> Void)? = nil
    ) async throws -> (Data, URLResponse) {
        var handshakeAttempt = 0
        var transientAttempt = 0
        let host = request.url?.host ?? "unknown"
        let tag = label.isEmpty ? (request.url?.path ?? "/") : label

        while true {
            do {
                return try await urlSession.data(for: request)
            } catch {
                if error is CancellationError || Task.isCancelled {
                    throw error
                }
                if let urlError = error as? URLError, urlError.code == .cancelled {
                    throw CancellationError()
                }
                let codeStr = (error as? URLError).map { String($0.code.rawValue) } ?? "other"
                let isHandshake = isHandshakeError(error)
                let delays = retryDelays(for: error, isIdempotent: isIdempotent)
                let currentAttempt = isHandshake ? handshakeAttempt : transientAttempt
                let canRetry = currentAttempt < delays.count
                let maxAttempts = delays.count + 1
                await DiagnosticsLogger.shared.log(
                    category,
                    "\(tag) transport error (code \(codeStr), attempt \(currentAttempt + 1)/\(maxAttempts), retry=\(canRetry)) host=\(host)"
                )
                guard canRetry else {
                    throw mapNetworkError(error)
                }
                if let urlError = error as? URLError,
                   (urlError.code == .networkConnectionLost || urlError.code == .timedOut
                    || (isHandshake && currentAttempt % 2 == 1)) {
                    await flushSession(urlSession)
                }
                let baseDelay = delays[currentAttempt]
                let jitter = Double.random(in: 0...(baseDelay * 0.25))
                let delayNs = UInt64((baseDelay + jitter) * 1_000_000_000)
                if isHandshake {
                    handshakeAttempt += 1
                } else {
                    transientAttempt += 1
                }
                onRetry?(currentAttempt + 1, delays.count)
                try await Task.sleep(nanoseconds: delayNs)
            }
        }
    }

    private func execute(
        request: URLRequest,
        procedure: String,
        isIdempotentOverride: Bool? = nil
    ) async throws -> JSONValue {
        let method = (request.httpMethod ?? "GET").uppercased()
        let isIdempotent = isIdempotentOverride ?? (method == "GET" || method == "HEAD" || method == "OPTIONS")
        var httpRetryAttempt = 0

        while true {
            let (data, response) = try await Self.performData(
                request,
                using: urlSession,
                isIdempotent: isIdempotent,
                category: "tRPC",
                label: procedure
            )

            await captureCookies(from: response)

            guard let http = response as? HTTPURLResponse else {
                throw APIError.networkError("Unexpected non-HTTP response on \(procedure)")
            }
            activityClock.markNow()

            if isIdempotent,
               Self.retryableHTTPStatusCodes.contains(http.statusCode),
               httpRetryAttempt < Self.transientRetryDelaysSeconds.count {
                let baseDelay = Self.transientRetryDelaysSeconds[httpRetryAttempt]
                let jitter = Double.random(in: 0...(baseDelay * 0.25))
                httpRetryAttempt += 1
                await DiagnosticsLogger.shared.log(
                    "tRPC",
                    "\(procedure) transient HTTP \(http.statusCode), retrying \(httpRetryAttempt)/\(Self.transientRetryDelaysSeconds.count)"
                )
                await flushIdleConnections()
                try await Task.sleep(nanoseconds: UInt64((baseDelay + jitter) * 1_000_000_000))
                continue
            }

            do {
                return try SuperJSON.decodeBatchResponse(data, statusCode: http.statusCode, procedure: procedure)
            } catch let apiError as APIError {
                if http.statusCode >= 400 {
                    await DiagnosticsLogger.shared.log(
                        "tRPC",
                        "\(procedure) failed (HTTP \(http.statusCode)): \(apiError.localizedDescription)"
                    )
                }
                throw apiError
            }
        }
    }
}
