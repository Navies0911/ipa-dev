import Foundation

enum TopicNaming {
    private static let placeholderTitles: Set<String> = [
        "",
        "未命名对话",
        "新对话",
        "New Chat",
        "new chat",
        "...",
        "…",
    ]

    private static let trivialWords: Set<String> = [
        "你好", "你好呀", "你好啊", "您好", "嗨", "哈喽", "哈啰",
        "在吗", "在不在", "在嘛", "早", "早安", "早上好", "上午好",
        "中午好", "下午好", "晚上好", "晚安", "你好你好",
        "hi", "hii", "hiii", "hello", "helo", "hey", "yo", "sup", "hola",
        "ping", "pong", "test", "testing", "demo",
        "测试", "测试一下", "试一下", "试试",
        "好", "好的", "好呀", "好滴", "好嘞",
        "ok", "okay", "k", "kk", "yes", "no", "yep", "nope",
        "嗯", "嗯嗯", "哦", "哦哦", "是的", "对", "对的", "行", "可以",
        "继续", "继续说", "谢谢", "谢谢你", "多谢", "感谢",
        "thanks", "thankyou", "thx", "ty",
        "收到", "了解", "明白",
        "123", "111", "666", "aaa", "abc",
    ]

    private static let codeBlockRegex = try? NSRegularExpression(pattern: "```[\\s\\S]*?```", options: [])
    private static let imageRegex = try? NSRegularExpression(pattern: "!\\[[^\\]]*\\]\\([^)]*\\)", options: [])
    private static let linkRegex = try? NSRegularExpression(pattern: "\\[([^\\]]+)\\]\\([^)]*\\)", options: [])
    private static let nestedPrefixRegex = try? NSRegularExpression(
        pattern: "^[ \\t]{0,3}(?:(?:#{1,6}|[-*+>]+)[ \\t]+)+",
        options: [.anchorsMatchLines]
    )
    private static let inlineMarksRegex = try? NSRegularExpression(pattern: "[*_`~]+", options: [])
    private static let whitespaceRegex = try? NSRegularExpression(pattern: "\\s+", options: [])
    private static let stripPunctRegex = try? NSRegularExpression(
        pattern: "[\\s,.!?;:~，。！？；：～、…·\\-_+=/\\\\|()（）\\[\\]【】{}「」『』《》\"'“”‘’`]+",
        options: []
    )
    private static let alphaNumOrCJKRegex = try? NSRegularExpression(
        pattern: "[a-z0-9\\u4e00-\\u9fff]",
        options: [.caseInsensitive]
    )
    private static let shortDigitsRegex = try? NSRegularExpression(pattern: "^\\d{1,4}$", options: [])
    private static let thinkTagRegex = try? NSRegularExpression(
        pattern: "<think>[\\s\\S]*?</think>",
        options: [.caseInsensitive]
    )
    private static let titlePrefixRegex = try? NSRegularExpression(
        pattern: "^(?:标题|会话标题|主题|Title)\\s*[:：\\-—]\\s*",
        options: [.caseInsensitive]
    )
    private static let leadingWrapRegex = try? NSRegularExpression(
        pattern: "^[\"'“”‘’「」『』《》【】`*\\-\\s]+",
        options: []
    )
    private static let trailingWrapRegex = try? NSRegularExpression(
        pattern: "[\"'“”‘’「」『』《》【】`*\\s]+$",
        options: []
    )
    private static let trailingPunctRegex = try? NSRegularExpression(
        pattern: "[。．.!！?？:：;；,，]+$",
        options: []
    )
    private static let unsafeExtCharsRegex = try? NSRegularExpression(pattern: "[^a-zA-Z0-9_-]", options: [])
    private static let hex64Regex = try? NSRegularExpression(pattern: "^[0-9a-fA-F]{64}$", options: [])

    private static let dateLock = NSLock()
    private static let uploadDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func placeholderTitle(from prompt: String, maxLength: Int = 32) -> String {
        var cleaned = prompt
        cleaned = replace(codeBlockRegex, in: cleaned, with: " [代码] ")
        cleaned = replace(imageRegex, in: cleaned, with: " [图片] ")
        cleaned = replace(linkRegex, in: cleaned, with: "$1")
        cleaned = replace(nestedPrefixRegex, in: cleaned, with: "")
        cleaned = replace(inlineMarksRegex, in: cleaned, with: "")
        cleaned = replace(whitespaceRegex, in: cleaned, with: " ")
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)

        if cleaned.isEmpty {
            return "新对话"
        }
        let limit = max(1, maxLength)
        if cleaned.count <= limit {
            return cleaned
        }
        let prefix = String(cleaned.prefix(limit)).replacingOccurrences(
            of: "\\s+$",
            with: "",
            options: .regularExpression
        )
        return "\(prefix)…"
    }

    static func isGreetingOrFiller(_ prompt: String) -> Bool {
        let raw = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty { return true }

        let stripped = replace(stripPunctRegex, in: raw.lowercased(), with: "")
        if stripped.isEmpty || stripped.count <= 1 { return true }
        if !matches(alphaNumOrCJKRegex, in: stripped) { return true }
        if trivialWords.contains(stripped) { return true }
        if matches(shortDigitsRegex, in: stripped) { return true }
        return false
    }

    static func isPlaceholderOrGreetingTitle(_ title: String?, originalPrompt: String? = nil) -> Bool {
        let trimmed = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if placeholderTitles.contains(trimmed) {
            return true
        }
        if isGreetingOrFiller(trimmed) {
            return true
        }
        if let originalPrompt {
            let trimmedPrompt = originalPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed == trimmedPrompt
                || trimmed == placeholderTitle(from: trimmedPrompt, maxLength: 28)
                || trimmed == placeholderTitle(from: trimmedPrompt, maxLength: 32)
                || trimmed == placeholderTitle(from: trimmedPrompt, maxLength: 48) {
                return true
            }
        }
        if trimmed.hasSuffix("…") || trimmed.hasSuffix("...") {
            return true
        }
        return false
    }

    static func cleanGeneratedTitle(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        let noThink = replace(thinkTagRegex, in: raw, with: "")
        let firstLine = noThink
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? ""

        var title = firstLine
        for _ in 0..<8 {
            let previous = title
            title = replace(titlePrefixRegex, in: title, with: "")
            title = replace(leadingWrapRegex, in: title, with: "")
            title = replace(trailingWrapRegex, in: title, with: "")
            title = replace(trailingPunctRegex, in: title, with: "")
            title = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if title == previous { break }
        }

        if placeholderTitles.contains(title) {
            return ""
        }
        if title.count > 36 {
            title = String(title.prefix(36)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return title
    }

    static func sanitizeUploadExtension(_ filename: String) -> String {
        let base = filename.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let dotIndex = base.lastIndex(of: "."), dotIndex != base.startIndex else {
            return "bin"
        }
        let rawExt = String(base[base.index(after: dotIndex)...])
        let sanitized = replace(unsafeExtCharsRegex, in: rawExt, with: "")
            .lowercased()
        if sanitized.isEmpty {
            return "bin"
        }
        return String(sanitized.prefix(16))
    }

    static func makeUploadPathname(sha256Hex: String, filename: String, date: Date = Date()) -> String {
        dateLock.lock()
        let day = uploadDateFormatter.string(from: date)
        dateLock.unlock()

        let normalizedHex: String
        let trimmedHex = sha256Hex.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if matches(hex64Regex, in: trimmedHex) {
            normalizedHex = trimmedHex
        } else {
            let hexOnly = replace(try? NSRegularExpression(pattern: "[^0-9a-f]", options: []), in: trimmedHex, with: "")
            if hexOnly.count >= 64 {
                normalizedHex = String(hexOnly.prefix(64))
            } else {
                normalizedHex = hexOnly + String(repeating: "0", count: 64 - hexOnly.count)
            }
        }

        let ext = sanitizeUploadExtension(filename)
        return "files/\(day)/\(normalizedHex).\(ext)"
    }

    static func resolveFastHelperModel(
        userState: UserState?,
        settings: AppSettings,
        models: [ModelItem]
    ) -> (provider: String, model: String)? {
        if let overrideModel = settings.fastModelOverrideId?.trimmingCharacters(in: .whitespacesAndNewlines),
           !overrideModel.isEmpty {
            let overrideProvider = settings.fastProviderOverrideId?.trimmingCharacters(in: .whitespacesAndNewlines)
                ?? models.first(where: { $0.id == overrideModel })?.providerId
                ?? ""
            if !overrideProvider.isEmpty {
                return (overrideProvider, overrideModel)
            }
        }
        if let sysProvider = userState?.topicSystemProvider?.trimmingCharacters(in: .whitespacesAndNewlines),
           let sysModel = userState?.topicSystemModel?.trimmingCharacters(in: .whitespacesAndNewlines),
           !sysProvider.isEmpty, !sysModel.isEmpty {
            return (sysProvider, sysModel)
        }
        let chatModels = models.filter {
            $0.enabled && $0.type == "chat" && !$0.id.lowercased().contains("embedding") && !$0.providerId.isEmpty
        }
        if let fast = chatModels.first(where: { model in
            let lower = "\(model.id) \(model.displayName)".lowercased()
            return lower.contains("flash") || lower.contains("mini") || lower.contains("fast")
        }) {
            return (fast.providerId, fast.id)
        }
        if let first = chatModels.first {
            return (first.providerId, first.id)
        }
        return nil
    }

    private static func replace(_ regex: NSRegularExpression?, in text: String, with template: String) -> String {
        guard let regex else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }

    private static func matches(_ regex: NSRegularExpression?, in text: String) -> Bool {
        guard let regex else { return false }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }
}
