import Foundation

enum VisualWidgetKind: String, Codable, Hashable, Sendable {
    case html, svg, mermaid, math
}

enum MarkdownSegment: Hashable, Sendable, Identifiable {
    case markdown(id: String, content: String)
    case codeBlock(id: String, language: String, code: String, incomplete: Bool)
    case widget(id: String, kind: VisualWidgetKind, code: String, title: String?, incomplete: Bool)

    var id: String {
        switch self {
        case .markdown(let id, _): return id
        case .codeBlock(let id, _, _, _): return id
        case .widget(let id, _, _, _, _): return id
        }
    }
}

enum MarkdownSegmenter {
    private static let forceHTMLLangs: Set<String> = [
        "widget", "interactive", "visual", "preview", "html-preview",
    ]

    private static let openArtifactRegex = try? NSRegularExpression(
        pattern: "<lobeArtifact\\b([^>]*)>",
        options: [.caseInsensitive]
    )
    private static let closeArtifactRegex = try? NSRegularExpression(
        pattern: "</lobeArtifact\\s*>",
        options: [.caseInsensitive]
    )
    private static let attrRegex = try? NSRegularExpression(
        pattern: "([a-zA-Z0-9_-]+)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)')",
        options: []
    )
    private static let openFenceRegex = try? NSRegularExpression(
        pattern: "^([ \\t]{0,3})(`{3,}|~{3,})[ \\t]*([^\\s`~]*)(.*)$",
        options: []
    )
    private static let metaTitleRegex = try? NSRegularExpression(
        pattern: "title\\s*=\\s*(?:\"([^\"]+)\"|'([^']+)')",
        options: [.caseInsensitive]
    )
    static let emphasisBoundarySentinel = "\u{E000}"

    static func stripEmphasisBoundarySentinels(_ raw: String) -> String {
        guard raw.contains(emphasisBoundarySentinel) else { return raw }
        return raw
            .replacingOccurrences(of: "\(emphasisBoundarySentinel) ", with: "")
            .replacingOccurrences(of: " \(emphasisBoundarySentinel)", with: "")
            .replacingOccurrences(of: emphasisBoundarySentinel, with: "")
    }

    private static let htmlTitleRegex = try? NSRegularExpression(
        pattern: "<title>([^<]{1,80})</title>",
        options: [.caseInsensitive]
    )

    /// Replaces inline `\(...\)` LaTeX expressions outside fenced code blocks and inline code spans
    /// with collision-free ASCII tokens so a Markdown parser cannot strip the backslashes first.
    /// Does NOT touch `$` / `$$` to avoid mangling currency (`$5`, `US$10`) or template literals.
    /// Returns the protected text and a dictionary mapping each token to its inner LaTeX expression.
    static func protectInlineMath(_ text: String) -> (protected: String, tokens: [String: String]) {
        guard text.contains("\\(") else { return (text, [:]) }

        var tokens: [String: String] = [:]
        var tokenIndex = 0
        var output = ""
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var openFenceChar: Character?
        var openFenceLen = 0
        var plainBuf: [String] = []

        func flushPlain(appendNewline: Bool) {
            guard !plainBuf.isEmpty else { return }
            let joined = plainBuf.joined(separator: "\n")
            plainBuf.removeAll(keepingCapacity: true)
            output.append(protectInlineMathOutsideFences(joined, fullSource: text, tokenIndex: &tokenIndex, tokens: &tokens))
            if appendNewline {
                output.append("\n")
            }
        }

        for (lineIdx, line) in lines.enumerated() {
            let suffix = lineIdx + 1 < lines.count ? "\n" : ""
            if let fenceChar = openFenceChar {
                output.append(line)
                output.append(suffix)
                if isFenceClose(line, char: fenceChar, minLength: openFenceLen) {
                    openFenceChar = nil
                    openFenceLen = 0
                }
            } else if let opened = parseFenceOpen(line) {
                flushPlain(appendNewline: true)
                openFenceChar = opened.char
                openFenceLen = opened.length
                output.append(line)
                output.append(suffix)
            } else {
                plainBuf.append(line)
            }
        }
        flushPlain(appendNewline: false)

        return (output, tokens)
    }

    private static func protectInlineMathOutsideFences(
        _ chunk: String,
        fullSource: String,
        tokenIndex: inout Int,
        tokens: inout [String: String]
    ) -> String {
        guard chunk.contains("\\(") else { return chunk }
        let chars = Array(chunk)
        let count = chars.count
        var out = ""
        out.reserveCapacity(count)
        var i = 0

        while i < count {
            if chars[i] == "`" {
                var tickCount = 0
                while i + tickCount < count && chars[i + tickCount] == "`" {
                    tickCount += 1
                }
                let start = i
                i += tickCount
                var foundClose = false
                while i < count {
                    if chars[i] == "`" {
                        var run = 0
                        while i + run < count && chars[i + run] == "`" {
                            run += 1
                        }
                        if run == tickCount {
                            out.append(contentsOf: chars[start..<(i + run)])
                            i += run
                            foundClose = true
                            break
                        }
                        i += run
                    } else {
                        i += 1
                    }
                }
                if !foundClose {
                    out.append(contentsOf: chars[start..<count])
                    i = count
                }
                continue
            }

            if chars[i] == "\\" && i + 1 < count {
                if chars[i + 1] == "\\" {
                    out.append(chars[i])
                    out.append(chars[i + 1])
                    i += 2
                    continue
                }
                if chars[i + 1] == "(" {
                    let contentStart = i + 2
                    var j = contentStart
                    var closePos: Int?
                    while j + 1 < count {
                        if chars[j] == "\\" {
                            if chars[j + 1] == "\\" {
                                j += 2
                                continue
                            }
                            if chars[j + 1] == ")" {
                                closePos = j
                                break
                            }
                            j += 2
                            continue
                        }
                        if chars[j] == "\n" && chars[j + 1] == "\n" {
                            break
                        }
                        j += 1
                    }
                    if let closePos {
                        let expr = String(chars[contentStart..<closePos]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !expr.isEmpty {
                            var token = "LCINLINEMATH\(tokenIndex)END"
                            while fullSource.contains(token) || tokens[token] != nil {
                                tokenIndex += 1
                                token = "LCINLINEMATH\(tokenIndex)END"
                            }
                            tokenIndex += 1
                            tokens[token] = expr
                            out.append(token)
                            i = closePos + 2
                            continue
                        }
                    }
                }
            }

            out.append(chars[i])
            i += 1
        }
        return out
    }

    /// Inserts sentinel-marked ASCII spaces around punctuation- or symbol-flanked `**...**` spans
    /// outside fenced/inline code so `swift-markdown` (`cmark-gfm`) always satisfies CommonMark
    /// left/right-flanking rules. `InlineAttributedBuilder` strips `emphasisBoundarySentinel` + space.
    static func normalizeCJKBoldBoundaries(_ text: String) -> String {
        guard text.contains("**") else { return text }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var out = ""
        out.reserveCapacity(text.count)
        var openFenceChar: Character?
        var openFenceLen = 0

        for (idx, line) in lines.enumerated() {
            let suffix = idx + 1 < lines.count ? "\n" : ""
            if let fenceChar = openFenceChar {
                out.append(line)
                out.append(suffix)
                if isFenceClose(line, char: fenceChar, minLength: openFenceLen) {
                    openFenceChar = nil
                    openFenceLen = 0
                }
            } else if let opened = parseFenceOpen(line) {
                openFenceChar = opened.char
                openFenceLen = opened.length
                out.append(line)
                out.append(suffix)
            } else {
                out.append(normalizeCJKBoldLine(line))
                out.append(suffix)
            }
        }
        return out
    }

    private static func isPunctOrSymbol(_ ch: Character) -> Bool {
        ch.unicodeScalars.first.map {
            CharacterSet.punctuationCharacters.contains($0) || CharacterSet.symbols.contains($0)
        } ?? false
    }

    private static func isMarkdownWhitespace(_ ch: Character) -> Bool {
        ch.unicodeScalars.allSatisfy { CharacterSet.whitespacesAndNewlines.contains($0) }
    }

    private static func normalizeCJKBoldLine(_ line: String) -> String {
        guard line.contains("**") else { return line }
        let chars = Array(line)
        let count = chars.count
        var out = ""
        out.reserveCapacity(count + 16)
        var i = 0

        while i < count {
            // Preserve backslash escapes
            if chars[i] == "\\" && i + 1 < count {
                out.append(chars[i])
                out.append(chars[i + 1])
                i += 2
                continue
            }

            // Preserve inline code spans
            if chars[i] == "`" {
                var ticks = 0
                while i + ticks < count && chars[i + ticks] == "`" {
                    ticks += 1
                }
                let start = i
                i += ticks
                while i < count {
                    if chars[i] == "`" {
                        var run = 0
                        while i + run < count && chars[i + run] == "`" {
                            run += 1
                        }
                        i += run
                        if run == ticks { break }
                    } else {
                        i += 1
                    }
                }
                out.append(contentsOf: chars[start..<i])
                continue
            }

            if chars[i] == "*" {
                var openLen = 0
                while i + openLen < count && chars[i + openLen] == "*" {
                    openLen += 1
                }
                guard (openLen == 2 || openLen == 3),
                      i + openLen < count,
                      !isMarkdownWhitespace(chars[i + openLen]) else {
                    out.append(contentsOf: chars[i..<(i + openLen)])
                    i += openLen
                    continue
                }

                // Scan for matching closing run of exact length `openLen`
                let innerStart = i + openLen
                var j = innerStart
                var closeStart: Int?
                while j < count {
                    if chars[j] == "\\" && j + 1 < count {
                        j += 2
                        continue
                    }
                    if chars[j] == "`" {
                        var ticks = 0
                        while j + ticks < count && chars[j + ticks] == "`" {
                            ticks += 1
                        }
                        j += ticks
                        while j < count {
                            if chars[j] == "`" {
                                var run = 0
                                while j + run < count && chars[j + run] == "`" {
                                    run += 1
                                }
                                j += run
                                if run == ticks { break }
                            } else {
                                j += 1
                            }
                        }
                        continue
                    }
                    if chars[j] == "*" {
                        var closeLen = 0
                        while j + closeLen < count && chars[j + closeLen] == "*" {
                            closeLen += 1
                        }
                        if closeLen == openLen && j > innerStart && !isMarkdownWhitespace(chars[j - 1]) {
                            closeStart = j
                            break
                        }
                        j += closeLen
                        continue
                    }
                    j += 1
                }

                if let closeStart {
                    let innerFirst = chars[innerStart]
                    let innerLast = chars[closeStart - 1]
                    let firstIsPunctOrSym = isPunctOrSymbol(innerFirst)
                    let lastIsPunctOrSym = isPunctOrSymbol(innerLast)
                    let hasNonSpaceBefore = i > 0 && !isMarkdownWhitespace(chars[i - 1])
                    let afterCloseIdx = closeStart + openLen
                    let hasNonSpaceAfter = afterCloseIdx < count && !isMarkdownWhitespace(chars[afterCloseIdx])

                    if firstIsPunctOrSym && hasNonSpaceBefore {
                        out.append(emphasisBoundarySentinel)
                        out.append(" ")
                    }
                    out.append(contentsOf: chars[i..<afterCloseIdx])
                    if lastIsPunctOrSym && hasNonSpaceAfter {
                        out.append(" ")
                        out.append(emphasisBoundarySentinel)
                    }
                    i = afterCloseIdx
                    continue
                }

                out.append(contentsOf: chars[i..<innerStart])
                i = innerStart
                continue
            }

            out.append(chars[i])
            i += 1
        }

        return out
    }

    static func split(_ raw: String, isStreaming: Bool) -> [MarkdownSegment] {
        guard !raw.isEmpty else { return [] }
        let src = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        var rawSegments: [RawSegment] = []
        let nsSrc = src as NSString
        let totalLen = nsSrc.length
        var cursor = 0

        if let openRegex = openArtifactRegex {
            while cursor < totalLen {
                let searchRange = NSRange(location: cursor, length: totalLen - cursor)
                guard let match = openRegex.firstMatch(in: src, options: [], range: searchRange) else {
                    break
                }
                let startLoc = match.range.location
                let afterOpenLoc = match.range.location + match.range.length
                let before = nsSrc.substring(with: NSRange(location: cursor, length: startLoc - cursor))

                // Ignore <lobeArtifact> when inside an open fenced code block
                if isInsideOpenFence(before) {
                    // Advance past just this tag without splitting so the fence stays intact
                    guard let nextMatch = findNextArtifactOutsideFence(in: src, from: afterOpenLoc, baseCursor: cursor) else {
                        break
                    }
                    rawSegments.append(contentsOf: splitFencedAndMath(
                        nsSrc.substring(with: NSRange(location: cursor, length: nextMatch.range.location - cursor)),
                        isStreaming: false
                    ))
                    cursor = consumeArtifact(match: nextMatch, in: src, isStreaming: isStreaming, into: &rawSegments)
                    continue
                }

                if !before.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    rawSegments.append(contentsOf: splitFencedAndMath(before, isStreaming: false))
                }
                cursor = consumeArtifact(match: match, in: src, isStreaming: isStreaming, into: &rawSegments)
            }
        }

        if cursor < totalLen {
            let tail = nsSrc.substring(from: cursor)
            rawSegments.append(contentsOf: splitFencedAndMath(tail, isStreaming: isStreaming))
        }

        return rawSegments.enumerated().map { index, seg in
            switch seg {
            case .markdown(let content):
                return .markdown(id: "seg-\(index)-md", content: content)
            case .codeBlock(let language, let code, let incomplete):
                return .codeBlock(id: "seg-\(index)-code", language: language, code: code, incomplete: incomplete)
            case .widget(let kind, let code, let title, let incomplete):
                return .widget(id: "seg-\(index)-widget-\(kind.rawValue)", kind: kind, code: code, title: title, incomplete: incomplete)
            }
        }
    }

    private enum RawSegment {
        case markdown(String)
        case codeBlock(language: String, code: String, incomplete: Bool)
        case widget(kind: VisualWidgetKind, code: String, title: String?, incomplete: Bool)
    }

    private static func findNextArtifactOutsideFence(
        in src: String,
        from startLoc: Int,
        baseCursor: Int
    ) -> NSTextCheckingResult? {
        guard let openRegex = openArtifactRegex else { return nil }
        let nsSrc = src as NSString
        let totalLen = nsSrc.length
        var loc = startLoc
        while loc < totalLen {
            guard let match = openRegex.firstMatch(in: src, options: [], range: NSRange(location: loc, length: totalLen - loc)) else {
                return nil
            }
            let prefix = nsSrc.substring(with: NSRange(location: baseCursor, length: match.range.location - baseCursor))
            if !isInsideOpenFence(prefix) {
                return match
            }
            loc = match.range.location + match.range.length
        }
        return nil
    }

    private static func consumeArtifact(
        match: NSTextCheckingResult,
        in src: String,
        isStreaming: Bool,
        into output: inout [RawSegment]
    ) -> Int {
        let nsSrc = src as NSString
        let afterOpenLoc = match.range.location + match.range.length
        let attrRaw = match.numberOfRanges > 1 ? nsSrc.substring(with: match.range(at: 1)) : ""
        let attrs = parseTagAttrs(attrRaw)

        let closeMatch = closeArtifactRegex?.firstMatch(
            in: src,
            options: [],
            range: NSRange(location: afterOpenLoc, length: nsSrc.length - afterOpenLoc)
        )
        let isUnclosed = (closeMatch == nil)
        let inner: String
        let nextCursor: Int
        if let closeMatch {
            inner = nsSrc.substring(with: NSRange(location: afterOpenLoc, length: closeMatch.range.location - afterOpenLoc))
            nextCursor = closeMatch.range.location + closeMatch.range.length
        } else {
            inner = nsSrc.substring(from: afterOpenLoc)
            nextCursor = nsSrc.length
        }

        let trimmedInner = inner.trimmingCharacters(in: .whitespacesAndNewlines)
        let mime = (attrs["type"] ?? "text/html").lowercased()
        let title = attrs["title"]
        let incomplete = isUnclosed && isStreaming

        if mime == "text/html" || mime.contains("html") {
            output.append(.widget(kind: .html, code: trimmedInner, title: title, incomplete: incomplete))
        } else if mime == "image/svg+xml" || mime.contains("svg") {
            output.append(.widget(kind: .svg, code: trimmedInner, title: title, incomplete: incomplete))
        } else if mime.contains("mermaid") {
            output.append(.widget(kind: .mermaid, code: trimmedInner, title: title, incomplete: incomplete))
        } else {
            if let title, !title.isEmpty {
                output.append(.markdown("**\(title)**"))
            }
            let lang = attrs["language"] ?? (mime.contains("react") ? "tsx" : "text")
            output.append(.codeBlock(language: lang, code: trimmedInner, incomplete: incomplete))
        }

        return nextCursor
    }

    private static func splitFencedAndMath(_ chunk: String, isStreaming: Bool) -> [RawSegment] {
        guard !chunk.isEmpty else { return [] }
        let lines = chunk.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var out: [RawSegment] = []
        var mdBuf: [String] = []

        func flushMd() {
            guard !mdBuf.isEmpty else { return }
            let joined = mdBuf.joined(separator: "\n")
            mdBuf.removeAll(keepingCapacity: true)
            if !joined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                out.append(contentsOf: splitDisplayMath(joined, isStreaming: isStreaming))
            }
        }

        var i = 0
        while i < lines.count {
            let line = lines[i]
            guard let open = parseFenceOpen(line) else {
                mdBuf.append(line)
                i += 1
                continue
            }

            // Scan forward for matching closing fence of same char and >= length
            var closeIdx: Int?
            for j in (i + 1)..<lines.count {
                if isFenceClose(lines[j], char: open.char, minLength: open.length) {
                    closeIdx = j
                    break
                }
            }

            let bodyLines: ArraySlice<String>
            let isUnclosed: Bool
            if let closeIdx {
                bodyLines = lines[(i + 1)..<closeIdx]
                isUnclosed = false
            } else {
                bodyLines = lines[(i + 1)...]
                isUnclosed = true
            }
            let body = bodyLines.joined(separator: "\n")
            let incomplete = isUnclosed && isStreaming

            var widgetKind: VisualWidgetKind?
            if forceHTMLLangs.contains(open.language) {
                widgetKind = .html
            } else if (open.language == "html" || open.language == "htm") && isVisualHtmlBody(body, incomplete: incomplete) {
                widgetKind = .html
            } else if open.language == "svg" && isVisualSvgBody(body, incomplete: incomplete) {
                widgetKind = .svg
            } else if open.language == "mermaid" && (!body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || incomplete) {
                widgetKind = .mermaid
            }

            flushMd()

            if let widgetKind {
                let title = extractFenceTitle(restMeta: open.meta, body: body, kind: widgetKind)
                let htmlStillOpen = isUnclosed && widgetKind == .html && body.range(of: "</html>", options: .caseInsensitive) == nil
                out.append(.widget(kind: widgetKind, code: body, title: title, incomplete: incomplete || htmlStillOpen))
            } else {
                out.append(.codeBlock(language: open.language, code: body, incomplete: incomplete))
            }

            i = closeIdx.map { $0 + 1 } ?? lines.count
        }

        flushMd()
        return out
    }

    /// Extracts display math blocks (`$$...$$` and `\[...\]`) outside fenced code blocks,
    /// while skipping inline backtick code spans (e.g. `` `$$x$$` ``).
    private static func splitDisplayMath(_ text: String, isStreaming: Bool) -> [RawSegment] {
        guard text.contains("$$") || text.contains("\\[") else {
            return [.markdown(text)]
        }

        let chars = Array(text)
        let count = chars.count
        var out: [RawSegment] = []
        var buf = ""
        var i = 0

        func flushBuf() {
            if !buf.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                out.append(.markdown(buf))
            }
            buf.removeAll(keepingCapacity: true)
        }

        while i < count {
            // Skip inline code spans bounded by backticks
            if chars[i] == "`" {
                var tickCount = 0
                while i + tickCount < count && chars[i + tickCount] == "`" {
                    tickCount += 1
                }
                let start = i
                i += tickCount
                var foundClose = false
                while i < count {
                    if chars[i] == "`" {
                        var run = 0
                        while i + run < count && chars[i + run] == "`" {
                            run += 1
                        }
                        if run == tickCount {
                            buf.append(contentsOf: chars[start..<(i + run)])
                            i += run
                            foundClose = true
                            break
                        }
                        i += run
                    } else {
                        i += 1
                    }
                }
                if !foundClose {
                    buf.append(contentsOf: chars[start..<count])
                    i = count
                }
                continue
            }

            // Skip escaped dollar or backslash
            if chars[i] == "\\" && i + 1 < count {
                if chars[i + 1] == "[" {
                    // Check for display math \[...\]
                    let contentStart = i + 2
                    if let closePos = findSequence(["\\", "]"], in: chars, from: contentStart) {
                        let expr = String(chars[contentStart..<closePos]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !expr.isEmpty {
                            flushBuf()
                            out.append(.widget(kind: .math, code: expr, title: nil, incomplete: false))
                            i = closePos + 2
                            continue
                        }
                    } else if isStreaming {
                        let expr = String(chars[contentStart..<count]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !expr.isEmpty {
                            flushBuf()
                            out.append(.widget(kind: .math, code: expr, title: nil, incomplete: true))
                            i = count
                            continue
                        }
                    }
                } else if chars[i + 1] == "$" || chars[i + 1] == "\\" {
                    buf.append(chars[i])
                    buf.append(chars[i + 1])
                    i += 2
                    continue
                }
            }

            // Check for display math $$...$$
            if chars[i] == "$" && i + 1 < count && chars[i + 1] == "$" {
                let contentStart = i + 2
                if let closePos = findUnescapedDoubleDollar(in: chars, from: contentStart) {
                    let expr = String(chars[contentStart..<closePos]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !expr.isEmpty {
                        flushBuf()
                        out.append(.widget(kind: .math, code: expr, title: nil, incomplete: false))
                        i = closePos + 2
                        continue
                    }
                } else if isStreaming {
                    let expr = String(chars[contentStart..<count]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !expr.isEmpty {
                        flushBuf()
                        out.append(.widget(kind: .math, code: expr, title: nil, incomplete: true))
                        i = count
                        continue
                    }
                }
            }

            buf.append(chars[i])
            i += 1
        }

        flushBuf()
        return out
    }

    private static func findSequence(_ target: [Character], in chars: [Character], from start: Int) -> Int? {
        guard target.count == 2, start + 1 < chars.count else { return nil }
        var i = start
        while i + 1 < chars.count {
            if target[0] == "\\" && chars[i] == "\\" && chars[i + 1] == "\\" {
                // Skip escaped backslash pairs (e.g. `\\]` does not close `\[...\]`)
                i += 2
                continue
            }
            if chars[i] == target[0] && chars[i + 1] == target[1] {
                return i
            }
            i += 1
        }
        return nil
    }

    private static func findUnescapedDoubleDollar(in chars: [Character], from start: Int) -> Int? {
        var i = start
        while i + 1 < chars.count {
            if chars[i] == "\\" {
                i += 2
                continue
            }
            if chars[i] == "$" && chars[i + 1] == "$" {
                return i
            }
            i += 1
        }
        return nil
    }

    private static func parseFenceOpen(_ line: String) -> (char: Character, length: Int, language: String, meta: String)? {
        guard let regex = openFenceRegex else { return nil }
        let nsLine = line as NSString
        guard let match = regex.firstMatch(in: line, options: [], range: NSRange(location: 0, length: nsLine.length)),
              match.numberOfRanges >= 5 else {
            return nil
        }
        let marker = nsLine.substring(with: match.range(at: 2))
        guard let char = marker.first else { return nil }
        let lang = nsLine.substring(with: match.range(at: 3)).lowercased()
        let meta = nsLine.substring(with: match.range(at: 4))
        // CommonMark: backtick fence info strings cannot contain backticks
        if char == "`" && meta.contains("`") {
            return nil
        }
        return (char, marker.count, lang, meta.trimmingCharacters(in: .whitespaces))
    }

    private static func isFenceClose(_ line: String, char: Character, minLength: Int) -> Bool {
        var leadingSpaces = 0
        var idx = line.startIndex
        while idx < line.endIndex && (line[idx] == " " || line[idx] == "\t") {
            leadingSpaces += 1
            if leadingSpaces > 3 { return false }
            idx = line.index(after: idx)
        }
        var markerCount = 0
        while idx < line.endIndex && line[idx] == char {
            markerCount += 1
            idx = line.index(after: idx)
        }
        guard markerCount >= minLength else { return false }
        while idx < line.endIndex {
            if line[idx] != " " && line[idx] != "\t" { return false }
            idx = line.index(after: idx)
        }
        return true
    }

    private static func isInsideOpenFence(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        var openChar: Character?
        var openLen = 0
        for sub in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(sub)
            if let currentChar = openChar {
                if isFenceClose(line, char: currentChar, minLength: openLen) {
                    openChar = nil
                    openLen = 0
                }
            } else if let opened = parseFenceOpen(line) {
                openChar = opened.char
                openLen = opened.length
            }
        }
        return openChar != nil
    }

    private static func parseTagAttrs(_ raw: String) -> [String: String] {
        guard let regex = attrRegex else { return [:] }
        var attrs: [String: String] = [:]
        let nsRaw = raw as NSString
        for match in regex.matches(in: raw, options: [], range: NSRange(location: 0, length: nsRaw.length)) {
            guard match.numberOfRanges >= 4 else { continue }
            let key = nsRaw.substring(with: match.range(at: 1))
            let val: String
            if match.range(at: 2).location != NSNotFound {
                val = nsRaw.substring(with: match.range(at: 2))
            } else if match.range(at: 3).location != NSNotFound {
                val = nsRaw.substring(with: match.range(at: 3))
            } else {
                val = ""
            }
            attrs[key.lowercased()] = val
        }
        return attrs
    }

    private static func extractFenceTitle(restMeta: String, body: String, kind: VisualWidgetKind) -> String? {
        if let regex = metaTitleRegex {
            let nsMeta = restMeta as NSString
            if let m = regex.firstMatch(in: restMeta, options: [], range: NSRange(location: 0, length: nsMeta.length)) {
                if m.range(at: 1).location != NSNotFound { return nsMeta.substring(with: m.range(at: 1)) }
                if m.range(at: 2).location != NSNotFound { return nsMeta.substring(with: m.range(at: 2)) }
            }
        }
        if kind == .html, let regex = htmlTitleRegex {
            let nsBody = body as NSString
            if let m = regex.firstMatch(in: body, options: [], range: NSRange(location: 0, length: nsBody.length)),
               m.range(at: 1).location != NSNotFound {
                return nsBody.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return nil
    }

    private static func isVisualHtmlBody(_ body: String, incomplete: Bool) -> Bool {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("<!doctype html") || lower.range(of: "^<html[\\s>]", options: .regularExpression) != nil {
            return true
        }
        if incomplete {
            let head = String(lower.prefix(20))
            if "<!doctype html".hasPrefix(head) || "<html".hasPrefix(head) {
                return true
            }
        }
        if lower.range(of: "<script[\\s>]", options: .regularExpression) != nil
            && lower.range(of: "<[a-z]", options: .regularExpression) != nil {
            return true
        }
        if lower.range(of: "type\\s*=\\s*[\"']range[\"']", options: .regularExpression) != nil
            && lower.contains("<input") {
            return true
        }
        if !incomplete
            && lower.range(of: "<style[\\s>]", options: .regularExpression) != nil
            && lower.range(of: "<(?:div|section|main|article|svg|table|canvas)[\\s>]", options: .regularExpression) != nil
            && trimmed.count > 260 {
            return true
        }
        return false
    }

    private static func isVisualSvgBody(_ body: String, incomplete: Bool) -> Bool {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return incomplete }
        let lower = trimmed.lowercased()
        if lower.range(of: "^<svg[\\s>]", options: .regularExpression) != nil {
            return true
        }
        if lower.hasPrefix("<?xml") && lower.range(of: "<svg[\\s>]", options: .regularExpression) != nil {
            return true
        }
        if incomplete && "<svg".hasPrefix(String(lower.prefix(4))) {
            return true
        }
        return false
    }
}
