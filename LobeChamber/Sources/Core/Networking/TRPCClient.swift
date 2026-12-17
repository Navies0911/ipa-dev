import Foundation

final class TRPCClient: Sendable {
    let sessionStore: SessionStore
    let urlSession: URLSession

    init(sessionStore: SessionStore, urlSession: URLSession? = nil) {
        self.sessionStore = sessionStore
        if let urlSession {
            self.urlSession = urlSession
        } else {
            let config = URLSessionConfiguration.default
            config.httpShouldSetCookies = false
            config.httpCookieAcceptPolicy = .never
            config.httpCookieStorage = nil
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            config.timeoutIntervalForRequest = 60
            config.timeoutIntervalForResource = 300
            self.urlSession = URLSession(configuration: config)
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
        allowed.remove(charactersIn: "&+=?#/")
        return string.addingPercentEncoding(withAllowedCharacters: allowed) ?? string
    }

    private func execute(request: URLRequest, procedure: String) async throws -> JSONValue {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession.data(for: request)
        } catch let urlError as URLError {
            if urlError.code == .notConnectedToInternet || urlError.code == .networkConnectionLost || urlError.code == .dataNotAllowed {
                throw APIError.offline
            }
            throw APIError.networkError(urlError.localizedDescription)
        } catch {
            throw APIError.networkError(error.localizedDescription)
        }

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
