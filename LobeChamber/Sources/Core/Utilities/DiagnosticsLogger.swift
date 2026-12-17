import Foundation

actor DiagnosticsLogger {
    static let shared = DiagnosticsLogger()

    private let maxEntries = 500
    private var entries: [String] = []

    init() {}

    func log(_ category: String, _ message: String) {
        let timestamp = DateParser.iso8601String(from: Date())
        let safeMessage = Self.redact(message)
        let line = "[\(timestamp)] [\(category)] \(safeMessage)"
        entries.append(line)
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
    }

    func exportText() -> String {
        entries.joined(separator: "\n")
    }

    func clear() {
        entries.removeAll(keepingCapacity: false)
    }

    private static let redactionRules: [(NSRegularExpression, String)] = {
        let specs: [(String, String)] = [
            ("(?i)(Bearer\\s+)[A-Za-z0-9._~+/=-]+", "$1[REDACTED]"),
            ("(?i)((?:Set-)?Cookie\\s*:\\s*)[^\\r\\n]+", "$1[REDACTED]"),
            ("(?i)(X-API-Key\\s*:\\s*)[^\\r\\n]+", "$1[REDACTED]"),
            ("(?i)(Oidc-Auth\\s*:\\s*)[^\\r\\n]+", "$1[REDACTED]"),
            ("(?i)(__Secure-better-auth\\.[A-Za-z0-9_.-]+=)[^;\\s&\"']+", "$1[REDACTED]"),
            ("(?i)(better-auth\\.[A-Za-z0-9_.-]+=)[^;\\s&\"']+", "$1[REDACTED]"),
            ("(?i)([?&](?:token|access_token|refresh_token|api_key|X-Amz-Signature|X-Amz-Security-Token)=)[^&#\\s\"']+", "$1[REDACTED]"),
            ("(?i)(\"(?:token|password|secret|apiKey|accessToken|refreshToken|clientSecret)\"\\s*:\\s*\")[^\"]*(\")", "$1[REDACTED]$2"),
            ("\\b[s]k-[A-Za-z0-9_-]{8,}", "[REDACTED_KEY]"),
        ]
        return specs.compactMap { pattern, replacement in
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
                return nil
            }
            return (regex, replacement)
        }
    }()

    static func redact(_ input: String) -> String {
        var output = input
        for (regex, replacement) in redactionRules {
            let range = NSRange(output.startIndex..<output.endIndex, in: output)
            output = regex.stringByReplacingMatches(in: output, options: [], range: range, withTemplate: replacement)
        }
        return output
    }
}
