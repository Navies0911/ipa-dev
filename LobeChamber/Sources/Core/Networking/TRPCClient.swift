import Foundation

final class TRPCClient: Sendable {
    let sessionStore: SessionStore
    let urlSession: URLSession
    let wsSession: URLSession

    static let handshakeRetryDelaysSeconds: [Double] = [0.15, 0.25, 0.35, 0.5, 0.65, 0.85, 1.1, 1.4, 1.8]
    static let transientRetryDelaysSeconds: [Double] = [0.35, 0.8, 1.6]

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
            // Coalesce tRPC/auth requests onto a single warm HTTP/2 TLS connection per host
            // so concurrent refreshes avoid opening extra cold sockets on reset-prone links.
            config.httpMaximumConnectionsPerHost = 1
            // Surface transport/handshake errors immediately to our retry loop instead of
            // silently stalling until timeoutIntervalForResource.
            config.waitsForConnectivity = false
            config.timeoutIntervalForRequest = 30
            config.timeoutIntervalForResource = 90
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

    func queryRaw(_ procedure: String, input: JSONValue? = nil) async throws -> JSONValue {
        let encodedInput = try SuperJSON.encodeBatchInput(input)
        let inputString = String(data: encodedInput, encoding: .utf8) ?? "{\"0\":{\"json\":null}}"
        let encodedQuery = Self.percentEncodeQueryValue(inputString)
        let path = "/trpc/lambda/\(procedure)?batch=1&input=\(encodedQuery)"

        var request = try await makeAuthenticatedRequest(pathOrURL: path, method: "GET")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return try await execute(request: request, procedure: procedure)
    }

    func mutateRaw(_ procedure: String, input: JSONValue? = nil, meta: JSONValue? = nil) async throws -> JSONValue {
        let body = try SuperJSON.encodeBatchInput(input, meta: meta)
        let path = "/trpc/lambda/\(procedure)?batch=1"

        var request = try await makeAuthenticatedRequest(pathOrURL: path, method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = body
        return try await execute(request: request, procedure: procedure)
    }

    func query<T: Decodable>(_ procedure: String, input: JSONValue? = nil, as type: T.Type = T.self) async throws -> T {
        let raw = try await queryRaw(procedure, input: input)
        return try decode(raw, as: type, procedure: procedure)
    }

    func mutate<T: Decodable>(_ procedure: String, input: JSONValue? = nil, as type: T.Type = T.self) async throws -> T {
        let raw = try await mutateRaw(procedure, input: input)
        return try decode(raw, as: type, procedure: procedure)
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
    /// (TCP connect or TLS handshake abort), making retry safe even for POST mutations.
    static func isHandshakeError(_ error: Error) -> Bool {
        guard !(error is CancellationError) else { return false }
        guard let urlError = error as? URLError else { return false }
        switch urlError.code {
        case .secureConnectionFailed, .cannotConnectToHost:
            return true
        default:
            return false
        }
    }

    /// Returns true when a transport failure is safe and worthwhile to retry.
    /// Non-idempotent requests (POST/PUT/etc.) only retry pre-connect / TLS handshake failures
    /// where the request body could not have been delivered, preventing double-submission.
    static func isRetryable(error: Error, isIdempotent: Bool) -> Bool {
        guard !(error is CancellationError) else { return false }
        if isHandshakeError(error) { return true }
        guard let urlError = error as? URLError else { return false }
        switch urlError.code {
        case .networkConnectionLost, .timedOut, .cannotFindHost, .dnsLookupFailed:
            return isIdempotent
        default:
            return false
        }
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

    private func execute(request: URLRequest, procedure: String) async throws -> JSONValue {
        let method = (request.httpMethod ?? "GET").uppercased()
        let isIdempotent = (method == "GET" || method == "HEAD" || method == "OPTIONS")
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
