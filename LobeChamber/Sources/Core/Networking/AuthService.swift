import Foundation

struct AuthService: Sendable {
    let sessionStore: SessionStore
    let urlSession: URLSession

    init(sessionStore: SessionStore, urlSession: URLSession = .shared) {
        self.sessionStore = sessionStore
        self.urlSession = urlSession
    }

    func normalizeServerURL(_ raw: String) throws -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else {
            throw APIError.invalidServerURL
        }
        let lowered = value.lowercased()
        let hasExplicitScheme = value.range(of: "^[a-zA-Z][a-zA-Z0-9+.-]*://", options: .regularExpression) != nil
        if hasExplicitScheme {
            guard lowered.hasPrefix("http://") || lowered.hasPrefix("https://") else {
                throw APIError.invalidServerURL
            }
        } else {
            // Reject non-http schemes without slashes (e.g. "javascript:", "mailto:") while allowing "host:port"
            if value.range(of: "^[a-zA-Z][a-zA-Z0-9+.-]*:(?![0-9]+(?:/|$|\\?|#))", options: .regularExpression) != nil {
                throw APIError.invalidServerURL
            }
            value = "https://\(value)"
        }
        while value.hasSuffix("/") {
            value.removeLast()
        }
        guard var components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              !host.isEmpty else {
            throw APIError.invalidServerURL
        }
        components.scheme = scheme
        components.host = host.lowercased()
        components.query = nil
        components.fragment = nil
        while components.path.hasSuffix("/") {
            components.path.removeLast()
        }
        guard let normalized = components.url?.absoluteString else {
            throw APIError.invalidServerURL
        }
        return SessionStore.stripTrailingSlash(normalized)
    }

    func checkServerHealth(serverURL: String) async throws -> Bool {
        let base = try normalizeServerURL(serverURL)
        guard let url = URL(string: "\(base)/api/auth/ok") else {
            throw APIError.invalidServerURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        request.assumesHTTP3Capable = false
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 15

        let (data, response) = try await perform(request, isIdempotent: true, label: "/api/auth/ok")
        guard let http = response as? HTTPURLResponse else { return false }
        guard (200..<300).contains(http.statusCode) else { return false }
        if let json = try? JSONDecoder().decode(JSONValue.self, from: data),
           let ok = json["ok"]?.boolValue {
            return ok
        }
        return true
    }

    func getSession() async throws -> AuthUser? {
        guard let base = await sessionStore.currentServerURL(), !base.isEmpty else {
            return nil
        }
        guard let url = URL(string: "\(base)/api/auth/get-session") else {
            throw APIError.invalidServerURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        request.assumesHTTP3Capable = false
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let cookieHeader = await sessionStore.cookieHeader(for: url) {
            request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }

        let (data, response) = try await perform(request, isIdempotent: true, label: "/api/auth/get-session")
        guard let http = response as? HTTPURLResponse else {
            throw APIError.networkError("Invalid HTTP response")
        }

        await mergeResponseCookies(from: http)

        if http.statusCode == 401 || http.statusCode == 403 {
            return nil
        }
        if http.statusCode >= 500 {
            throw APIError.httpError(statusCode: http.statusCode, message: "Authentication service unavailable")
        }
        guard (200..<300).contains(http.statusCode), !data.isEmpty else {
            return nil
        }

        guard let json = try? JSONDecoder().decode(JSONValue.self, from: data),
              let userVal = json["user"], userVal != .null else {
            return nil
        }

        let userData = try JSONEncoder().encode(userVal)
        let user = try TRPCClient.makeDecoder().decode(AuthUser.self, from: userData)
        try? await sessionStore.updateUser(user)
        return user
    }

    func signInEmail(
        serverURL: String,
        email: String,
        password: String,
        onRetry: (@Sendable (Int, Int) -> Void)? = nil
    ) async throws -> AuthUser {
        let base = try normalizeServerURL(serverURL)
        guard let url = URL(string: "\(base)/api/auth/sign-in/email") else {
            throw APIError.invalidServerURL
        }

        let body: [String: String] = [
            "email": email.trimmingCharacters(in: .whitespacesAndNewlines),
            "password": password,
        ]
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.assumesHTTP3Capable = false
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await perform(
            request,
            isIdempotent: false,
            label: "/api/auth/sign-in/email",
            onRetry: onRetry
        )
        guard let http = response as? HTTPURLResponse else {
            throw APIError.networkError("Invalid HTTP response")
        }

        if !(200..<300).contains(http.statusCode) {
            let errMessage = parseAuthErrorMessage(from: data) ?? "Sign in failed"
            if http.statusCode == 401 {
                throw APIError.unauthorized(errMessage)
            }
            throw APIError.httpError(statusCode: http.statusCode, message: errMessage)
        }

        let headers = stringHeaders(from: http)
        let cookies = SessionStore.parseSetCookieHeaders(headers, for: url)
        let now = Date()
        let activeCookies = cookies.filter { !$0.value.isEmpty && ($0.expiresDate.map { $0 > now } ?? true) }

        var parsedUser: AuthUser?
        if let json = try? JSONDecoder().decode(JSONValue.self, from: data),
           let userVal = json["user"], userVal != .null,
           let userData = try? JSONEncoder().encode(userVal) {
            parsedUser = try? TRPCClient.makeDecoder().decode(AuthUser.self, from: userData)
        }

        try await sessionStore.saveSession(serverURL: base, cookies: cookies, user: parsedUser)

        if !activeCookies.isEmpty, let parsedUser {
            return parsedUser
        }
        if let verified = try await getSession() {
            let hasStoredCookie = (await sessionStore.cookieHeader(for: url))?.isEmpty == false
            if hasStoredCookie || !activeCookies.isEmpty {
                return verified
            }
        }
        try? await sessionStore.clear()
        throw APIError.unauthorized("登录响应未包含有效的会话凭据，请重试或改用网页登录。")
    }

    func signUpEmail(
        serverURL: String,
        email: String,
        password: String,
        name: String? = nil,
        onRetry: (@Sendable (Int, Int) -> Void)? = nil
    ) async throws -> AuthUser {
        let base = try normalizeServerURL(serverURL)
        guard let url = URL(string: "\(base)/api/auth/sign-up/email") else {
            throw APIError.invalidServerURL
        }

        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedName = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var body: [String: String] = [
            "email": trimmedEmail,
            "password": password,
            "name": trimmedName.isEmpty ? (trimmedEmail.split(separator: "@").first.map(String.init) ?? "User") : trimmedName,
        ]
        if let nameVal = name?.trimmingCharacters(in: .whitespacesAndNewlines), !nameVal.isEmpty {
            body["name"] = nameVal
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.assumesHTTP3Capable = false
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await perform(
            request,
            isIdempotent: false,
            label: "/api/auth/sign-up/email",
            onRetry: onRetry
        )
        guard let http = response as? HTTPURLResponse else {
            throw APIError.networkError("Invalid HTTP response")
        }

        if !(200..<300).contains(http.statusCode) {
            let rawText = String(data: data, encoding: .utf8) ?? ""
            if http.statusCode == 403 || rawText.contains("EMAIL_NOT_ALLOWED") {
                throw APIError.httpError(statusCode: 403, message: "该邮箱尚未被管理员授权注册，请联系管理员在后台添加后重试。")
            }
            if http.statusCode == 409 || rawText.contains("USER_ALREADY_EXISTS") || rawText.lowercased().contains("already exists") {
                throw APIError.httpError(statusCode: 409, message: "该邮箱已注册，请直接切换至「邮箱登录」。")
            }
            let errMessage = parseAuthErrorMessage(from: data) ?? "注册失败"
            throw APIError.httpError(statusCode: http.statusCode, message: errMessage)
        }

        let headers = stringHeaders(from: http)
        let cookies = SessionStore.parseSetCookieHeaders(headers, for: url)
        let now = Date()
        let activeCookies = cookies.filter { !$0.value.isEmpty && ($0.expiresDate.map { $0 > now } ?? true) }

        var parsedUser: AuthUser?
        if let json = try? JSONDecoder().decode(JSONValue.self, from: data),
           let userVal = json["user"], userVal != .null,
           let userData = try? JSONEncoder().encode(userVal) {
            parsedUser = try? TRPCClient.makeDecoder().decode(AuthUser.self, from: userData)
        }

        try await sessionStore.saveSession(serverURL: base, cookies: cookies, user: parsedUser)

        if !activeCookies.isEmpty, let parsedUser {
            return parsedUser
        }
        if let verified = try await getSession() {
            let hasStoredCookie = (await sessionStore.cookieHeader(for: url))?.isEmpty == false
            if hasStoredCookie || !activeCookies.isEmpty {
                return verified
            }
        }
        // Fallback: sign in directly with the newly registered credentials
        return try await signInEmail(serverURL: base, email: trimmedEmail, password: password)
    }

    func importWebCookies(serverURL: String, cookies: [HTTPCookie]) async throws -> AuthUser {
        let base = try normalizeServerURL(serverURL)
        guard let url = URL(string: base), let host = url.host?.lowercased() else {
            throw APIError.invalidServerURL
        }
        let matching = cookies.filter { cookie in
            let domain = cookie.domain.lowercased()
            if domain.hasPrefix(".") {
                let bare = String(domain.dropFirst())
                return host == bare || host.hasSuffix(domain)
            }
            return host == domain
        }
        let stored = (matching.isEmpty ? cookies : matching).map {
            StoredCookie(httpCookie: $0, fallbackDomain: host)
        }
        guard !stored.isEmpty else {
            throw APIError.unauthorized("No cookies were captured from the web login.")
        }

        try await sessionStore.saveSession(serverURL: base, cookies: stored, user: nil)
        if let user = try await getSession() {
            return user
        }
        try? await sessionStore.clear()
        throw APIError.unauthorized("Web login cookies are missing a valid session.")
    }

    func signOut() async {
        if let base = await sessionStore.currentServerURL(),
           let url = URL(string: "\(base)/api/auth/sign-out") {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.httpShouldHandleCookies = false
            request.assumesHTTP3Capable = false
            request.timeoutInterval = 12
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(base, forHTTPHeaderField: "Origin")
            request.httpBody = Data("{}".utf8)
            if let cookieHeader = await sessionStore.cookieHeader(for: url) {
                request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
            }
            _ = try? await urlSession.data(for: request)
        }
        try? await sessionStore.clear()
    }

    // MARK: - Helpers

    private func perform(
        _ request: URLRequest,
        isIdempotent: Bool,
        label: String,
        onRetry: (@Sendable (Int, Int) -> Void)? = nil
    ) async throws -> (Data, URLResponse) {
        try await TRPCClient.performData(
            request,
            using: urlSession,
            isIdempotent: isIdempotent,
            category: "auth",
            label: label,
            onRetry: onRetry
        )
    }

    private func mergeResponseCookies(from response: HTTPURLResponse) async {
        guard let url = response.url else { return }
        try? await sessionStore.mergeSetCookieHeaders(stringHeaders(from: response), for: url)
    }

    private func stringHeaders(from response: HTTPURLResponse) -> [String: String] {
        var headers: [String: String] = [:]
        for (k, v) in response.allHeaderFields {
            if let key = k as? String, let val = v as? String {
                headers[key] = val
            }
        }
        return headers
    }

    private func parseAuthErrorMessage(from data: Data) -> String? {
        guard let json = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            return nil
        }
        return json["message"]?.stringValue
            ?? json["error"]?.stringValue
            ?? json["code"]?.stringValue
    }
}
