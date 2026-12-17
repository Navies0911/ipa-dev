import Foundation

actor SessionStore {
    private static let sessionKey = "saved_session_v1"

    private let keychain: KeychainStore
    private var cached: SavedSession?
    private var hasLoaded = false

    init(keychain: KeychainStore = KeychainStore()) {
        self.keychain = keychain
    }

    func load() -> SavedSession? {
        if hasLoaded {
            return cached
        }
        hasLoaded = true
        guard let data = try? keychain.data(forKey: Self.sessionKey) else {
            cached = nil
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode(SavedSession.self, from: data) {
            cached = decoded
            return decoded
        }
        // Fallback for default date strategy if written earlier
        if let decoded = try? JSONDecoder().decode(SavedSession.self, from: data) {
            cached = decoded
            return decoded
        }
        cached = nil
        return nil
    }

    func currentServerURL() -> String? {
        load()?.serverURL
    }

    func currentUser() -> AuthUser? {
        load()?.user
    }

    func cookieHeader(for url: URL) -> String? {
        guard let session = load(),
              let serverURL = URL(string: session.serverURL),
              Self.isSameOriginHost(url, serverURL: serverURL) else {
            return nil
        }
        return Self.buildCookieHeader(from: session.cookies, for: url, now: Date())
    }

    func saveSession(serverURL: String, cookies: [StoredCookie], user: AuthUser?) throws {
        let now = Date()
        let cleaned = cookies.filter { cookie in
            if cookie.value.isEmpty { return false }
            if let exp = cookie.expiresDate, exp <= now { return false }
            return true
        }
        let session = SavedSession(
            serverURL: Self.stripTrailingSlash(serverURL),
            cookies: cleaned,
            user: user,
            updatedAt: now
        )
        try persist(session)
    }

    func mergeSetCookieHeaders(_ headers: [String: String], for url: URL) throws {
        let updates = Self.parseSetCookieHeaders(headers, for: url)
        guard !updates.isEmpty else { return }

        guard var session = load() else { return }
        if let serverURL = URL(string: session.serverURL),
           !Self.isSameOriginHost(url, serverURL: serverURL) {
            return
        }

        let merged = Self.applyCookieUpdates(existing: session.cookies, updates: updates, now: Date())
        if merged != session.cookies {
            session.cookies = merged
            session.updatedAt = Date()
            try persist(session)
        }
    }

    func updateUser(_ user: AuthUser?) throws {
        guard var session = load() else { return }
        session.user = user
        session.updatedAt = Date()
        try persist(session)
    }

    func clear() throws {
        cached = nil
        hasLoaded = true
        try keychain.delete(forKey: Self.sessionKey)
    }

    private func persist(_ session: SavedSession) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(session)
        cached = session
        hasLoaded = true
        try keychain.set(data, forKey: Self.sessionKey)
    }

    // MARK: - Pure Cookie & Host Helpers

    static func stripTrailingSlash(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while value.hasSuffix("/") {
            value.removeLast()
        }
        return value
    }

    static func isSameOriginHost(_ url: URL, serverURL: URL) -> Bool {
        guard let host = url.host?.lowercased(),
              let serverHost = serverURL.host?.lowercased() else {
            return false
        }
        guard host == serverHost else { return false }
        let scheme = url.scheme?.lowercased()
        let serverScheme = serverURL.scheme?.lowercased()
        if let scheme, let serverScheme, scheme != serverScheme {
            return false
        }
        if url.port != serverURL.port {
            let defaultPort: (String?) -> Int? = { s in
                switch s {
                case "https": return 443
                case "http": return 80
                default: return nil
                }
            }
            if (url.port ?? defaultPort(scheme)) != (serverURL.port ?? defaultPort(serverScheme)) {
                return false
            }
        }
        return true
    }

    static func parseSetCookieHeaders(_ headers: [String: String], for url: URL) -> [StoredCookie] {
        var normalized: [String: String] = [:]
        for (key, value) in headers {
            if key.lowercased() == "set-cookie" {
                if let existing = normalized["Set-Cookie"] {
                    normalized["Set-Cookie"] = "\(existing), \(value)"
                } else {
                    normalized["Set-Cookie"] = value
                }
            } else {
                normalized[key] = value
            }
        }
        guard let rawSetCookie = normalized["Set-Cookie"], !rawSetCookie.isEmpty else {
            return []
        }

        let fallbackDomain = url.host ?? ""
        let foundationCookies = HTTPCookie.cookies(withResponseHeaderFields: normalized, for: url)
            .map { StoredCookie(httpCookie: $0, fallbackDomain: fallbackDomain) }
        let manualCookies = splitCombinedSetCookie(rawSetCookie).compactMap { segment in
            parseSingleSetCookie(segment, fallbackDomain: fallbackDomain)
        }

        if foundationCookies.isEmpty {
            return manualCookies
        }

        // Always merge any cookie names parsed by the manual splitter that Foundation skipped
        var merged = foundationCookies
        var seenNames = Set(foundationCookies.map { $0.name.lowercased() })
        for cookie in manualCookies {
            if seenNames.insert(cookie.name.lowercased()).inserted {
                merged.append(cookie)
            }
        }
        return merged
    }

    static func applyCookieUpdates(
        existing: [StoredCookie],
        updates: [StoredCookie],
        now: Date = Date()
    ) -> [StoredCookie] {
        var result = existing.filter { cookie in
            if let exp = cookie.expiresDate, exp <= now { return false }
            return !cookie.value.isEmpty
        }

        for update in updates {
            let updateDomain = update.domain.lowercased()
            let updatePath = update.path.isEmpty ? "/" : update.path
            result.removeAll { item in
                item.name == update.name
                    && item.domain.lowercased() == updateDomain
                    && (item.path.isEmpty ? "/" : item.path) == updatePath
            }
            let isExpired = update.expiresDate.map { $0 <= now } ?? false
            if !isExpired && !update.value.isEmpty {
                var normalized = update
                normalized.domain = updateDomain
                normalized.path = updatePath
                result.append(normalized)
            }
        }
        return result
    }

    static func buildCookieHeader(
        from cookies: [StoredCookie],
        for url: URL,
        now: Date = Date()
    ) -> String? {
        let host = (url.host ?? "").lowercased()
        guard !host.isEmpty else { return nil }
        let isHTTPS = url.scheme?.lowercased() == "https"
        let requestPath = url.path.isEmpty ? "/" : url.path

        var pairs: [String] = []
        var seenNames = Set<String>()
        for cookie in cookies {
            if cookie.value.isEmpty { continue }
            if let exp = cookie.expiresDate, exp <= now { continue }
            if cookie.isSecure && !isHTTPS { continue }
            if !domainMatches(cookieDomain: cookie.domain, requestHost: host) { continue }
            if !pathMatches(cookiePath: cookie.path, requestPath: requestPath) { continue }
            if seenNames.insert(cookie.name).inserted {
                pairs.append("\(cookie.name)=\(cookie.value)")
            }
        }
        return pairs.isEmpty ? nil : pairs.joined(separator: "; ")
    }

    private static func domainMatches(cookieDomain: String, requestHost: String) -> Bool {
        let domain = cookieDomain.lowercased()
        if domain.isEmpty { return true }
        if domain.hasPrefix(".") {
            let bare = String(domain.dropFirst())
            return requestHost == bare || requestHost.hasSuffix(domain)
        }
        return requestHost == domain
    }

    private static func pathMatches(cookiePath: String, requestPath: String) -> Bool {
        let path = cookiePath.isEmpty ? "/" : cookiePath
        if path == "/" { return true }
        if requestPath == path { return true }
        if requestPath.hasPrefix(path) {
            if path.hasSuffix("/") { return true }
            let nextIdx = requestPath.index(requestPath.startIndex, offsetBy: path.count)
            return requestPath[nextIdx] == "/"
        }
        return false
    }

    static func splitCombinedSetCookie(_ header: String) -> [String] {
        var segments: [String] = []
        var current = ""
        var inExpires = false
        let chars = Array(header)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch == "," && !inExpires {
                let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { segments.append(trimmed) }
                current = ""
                i += 1
                continue
            }
            if ch == ";" {
                inExpires = false
            }
            current.append(ch)
            if ch == "=" {
                let lowered = current.lowercased()
                if lowered.hasSuffix("; expires=") || lowered.hasSuffix(";expires=") || lowered.hasSuffix(" expires=") {
                    inExpires = true
                }
            }
            i += 1
        }
        let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { segments.append(trimmed) }
        return segments
    }

    private static func parseSingleSetCookie(_ raw: String, fallbackDomain: String) -> StoredCookie? {
        let parts = raw.split(separator: ";", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let first = parts.first, let eqIdx = first.firstIndex(of: "=") else {
            return nil
        }
        let name = String(first[..<eqIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
        let value = String(first[first.index(after: eqIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }

        var domain = fallbackDomain.lowercased()
        var path = "/"
        var expiresDate: Date?
        var isSecure = name.hasPrefix("__Secure-") || name.hasPrefix("__Host-")
        var isHTTPOnly = false

        for attr in parts.dropFirst() {
            if let attrEq = attr.firstIndex(of: "=") {
                let k = String(attr[..<attrEq]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let v = String(attr[attr.index(after: attrEq)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                switch k {
                case "domain":
                    if !v.isEmpty { domain = v.lowercased() }
                case "path":
                    if !v.isEmpty { path = v }
                case "max-age":
                    if let seconds = TimeInterval(v) {
                        expiresDate = seconds <= 0 ? Date(timeIntervalSince1970: 0) : Date().addingTimeInterval(seconds)
                    }
                case "expires":
                    if expiresDate == nil {
                        expiresDate = DateParser.parseHTTPDate(v)
                    }
                default:
                    break
                }
            } else {
                switch attr.lowercased() {
                case "secure": isSecure = true
                case "httponly": isHTTPOnly = true
                default: break
                }
            }
        }

        return StoredCookie(
            name: name,
            value: value,
            domain: domain,
            path: path,
            expiresDate: expiresDate,
            isSecure: isSecure,
            isHTTPOnly: isHTTPOnly
        )
    }
}

extension StoredCookie {
    init(httpCookie: HTTPCookie, fallbackDomain: String = "") {
        self.init(
            name: httpCookie.name,
            value: httpCookie.value,
            domain: httpCookie.domain.isEmpty ? fallbackDomain : httpCookie.domain,
            path: httpCookie.path.isEmpty ? "/" : httpCookie.path,
            expiresDate: httpCookie.expiresDate,
            isSecure: httpCookie.isSecure,
            isHTTPOnly: httpCookie.isHTTPOnly
        )
    }
}
