import Foundation
import SwiftUI

/// Fast, synchronous, single-pass Vitesse-inspired syntax highlighter with zero regex backtracking.
enum SyntaxHighlighter {
    private static let maxHighlightedBytes = 80_000

    private final class Box {
        let attributed: AttributedString
        init(_ attributed: AttributedString) { self.attributed = attributed }
    }

    private static let cache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.countLimit = 140
        return c
    }()

    static func highlight(
        code: String,
        language: String,
        theme: AppTheme,
        fontSize: CGFloat
    ) -> AttributedString {
        guard !code.isEmpty else { return AttributedString() }

        let lang = normalizeLanguage(language)
        let clampedSize = max(10, fontSize)
        let plainAttrs = makeBaseAttributes(theme: theme, fontSize: clampedSize)

        if code.utf8.count > maxHighlightedBytes {
            return AttributedString(code, attributes: plainAttrs)
        }

        let key = "\(lang)|\(theme.preset.rawValue)|\(theme.isDark ? 1 : 0)|\(Int((clampedSize * 10).rounded()))|\(code.utf8.count)|\(fnv1a64(code))" as NSString
        if let cached = cache.object(forKey: key) {
            return cached.attributed
        }

        let palette = TokenPalette(theme: theme, fontSize: clampedSize, plain: plainAttrs)
        let result: AttributedString

        switch lang {
        case "diff":
            result = highlightDiff(code: code, palette: palette)
        case "json":
            result = highlightJSON(code: code, palette: palette)
        case "yaml":
            result = highlightYAML(code: code, palette: palette)
        case "markdown":
            result = highlightMarkdown(code: code, palette: palette)
        case "html":
            result = highlightMarkup(code: code, palette: palette)
        case "css":
            result = highlightCSS(code: code, palette: palette)
        case "bash":
            result = highlightBash(code: code, palette: palette)
        case "sql":
            result = highlightCode(code: code, spec: .sql, palette: palette)
        case "swift":
            result = highlightCode(code: code, spec: .swift, palette: palette)
        case "ts":
            result = highlightCode(code: code, spec: .typescript, palette: palette)
        case "python":
            result = highlightCode(code: code, spec: .python, palette: palette)
        case "go":
            result = highlightCode(code: code, spec: .go, palette: palette)
        case "rust":
            result = highlightCode(code: code, spec: .rust, palette: palette)
        case "c":
            result = highlightCode(code: code, spec: .cLike, palette: palette)
        default:
            result = highlightCode(code: code, spec: .generic, palette: palette)
        }

        cache.setObject(Box(result), forKey: key)
        return result
    }

    static func displayLanguage(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "text" }
        return trimmed.lowercased()
    }

    private static func normalizeLanguage(_ raw: String) -> String {
        let lower = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "language-", with: "")
        switch lower {
        case "swift": return "swift"
        case "ts", "tsx", "typescript", "js", "jsx", "javascript", "mjs", "cjs": return "ts"
        case "py", "python", "python3": return "python"
        case "go", "golang": return "go"
        case "rs", "rust": return "rust"
        case "json", "jsonc", "json5": return "json"
        case "yml", "yaml", "toml": return "yaml"
        case "sh", "bash", "zsh", "shell", "console", "fish": return "bash"
        case "sql", "sqlite", "postgres", "postgresql", "mysql": return "sql"
        case "html", "htm", "xml", "svg", "plist", "vue", "widget": return "html"
        case "css", "scss", "sass", "less": return "css"
        case "diff", "patch": return "diff"
        case "md", "markdown", "mdx": return "markdown"
        case "c", "h", "cpp", "cc", "cxx", "hpp", "m", "mm", "objc", "java", "kt", "kotlin", "cs", "csharp", "dart", "php", "zig":
            return "c"
        case "rb", "ruby", "dockerfile", "makefile", "ini", "env", "conf":
            return "bash"
        default:
            return "generic"
        }
    }

    private static func makeBaseAttributes(theme: AppTheme, fontSize: CGFloat) -> AttributeContainer {
        var c = AttributeContainer()
        c.swiftUI.font = Font.system(size: fontSize, weight: .regular, design: .monospaced)
        c.swiftUI.foregroundColor = theme.textPrimary
        return c
    }

    private static func fnv1a64(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x100000001b3
        }
        return hash
    }
}

// MARK: - Token Kinds & Builder

private enum TokenKind: Equatable {
    case plain, comment, keyword, string, number, function, type, variable, op
    case diffAdd, diffRemove, diffHunk
}

private struct TokenPalette {
    let plain, comment, keyword, string, number, function, type, variable, op: AttributeContainer
    let diffAdd, diffRemove, diffHunk: AttributeContainer

    init(theme: AppTheme, fontSize: CGFloat, plain: AttributeContainer) {
        self.plain = plain

        func make(_ color: Color, italic: Bool = false) -> AttributeContainer {
            var c = AttributeContainer()
            let base = Font.system(size: fontSize, weight: .regular, design: .monospaced)
            c.swiftUI.font = italic ? base.italic() : base
            c.swiftUI.foregroundColor = color
            return c
        }

        self.comment = make(theme.syntaxComment, italic: true)
        self.keyword = make(theme.syntaxKeyword)
        self.string = make(theme.syntaxString)
        self.number = make(theme.syntaxNumber)
        self.function = make(theme.syntaxFunction)
        self.type = make(theme.syntaxType)
        self.variable = make(theme.syntaxVariable)
        self.op = make(theme.syntaxOperator)
        self.diffAdd = make(theme.statusCompleted)
        self.diffRemove = make(theme.statusError)
        self.diffHunk = make(theme.statusRunning)
    }

    func attributes(for kind: TokenKind) -> AttributeContainer {
        switch kind {
        case .plain: return plain
        case .comment: return comment
        case .keyword: return keyword
        case .string: return string
        case .number: return number
        case .function: return function
        case .type: return type
        case .variable: return variable
        case .op: return op
        case .diffAdd: return diffAdd
        case .diffRemove: return diffRemove
        case .diffHunk: return diffHunk
        }
    }
}

private struct AttributedBuilder {
    private let scalars: [Unicode.Scalar]
    private let palette: TokenPalette
    private var output = AttributedString()
    private var pendingKind: TokenKind?
    private var pendingStart = 0
    private var pendingEnd = 0

    init(scalars: [Unicode.Scalar], palette: TokenPalette) {
        self.scalars = scalars
        self.palette = palette
    }

    mutating func emit(_ range: Range<Int>, kind: TokenKind) {
        guard range.lowerBound < range.upperBound else { return }
        if let current = pendingKind, current == kind, pendingEnd == range.lowerBound {
            pendingEnd = range.upperBound
            return
        }
        flush()
        pendingKind = kind
        pendingStart = range.lowerBound
        pendingEnd = range.upperBound
    }

    private mutating func flush() {
        guard let kind = pendingKind, pendingStart < pendingEnd else { return }
        let slice = String(String.UnicodeScalarView(scalars[pendingStart..<pendingEnd]))
        output.append(AttributedString(slice, attributes: palette.attributes(for: kind)))
        pendingKind = nil
    }

    mutating func finish() -> AttributedString {
        flush()
        return output
    }
}

// MARK: - Language Specs

private struct LanguageSpec {
    let keywords: Set<String>
    let literals: Set<String>
    let slashLineComment: Bool
    let hashLineComment: Bool
    let dashLineComment: Bool
    let blockComment: Bool
    let nestedBlockComment: Bool
    let singleQuoteString: Bool
    let backtickString: Bool
    let tripleQuoteString: Bool
    let caseInsensitiveKeywords: Bool
    let hasAtAttributes: Bool

    static let swift = LanguageSpec(
        keywords: [
            "actor", "any", "as", "associatedtype", "async", "await", "break", "case", "catch",
            "class", "consume", "continue", "default", "defer", "deinit", "do", "else", "enum",
            "extension", "fallthrough", "fileprivate", "for", "func", "guard", "if", "import",
            "in", "indirect", "infix", "init", "inout", "internal", "is", "isolated", "lazy",
            "let", "mutating", "nonisolated", "nonmutating", "open", "operator", "optional",
            "override", "package", "postfix", "prefix", "private", "protocol", "public",
            "repeat", "required", "rethrows", "return", "some", "static", "struct", "subscript",
            "super", "switch", "throw", "throws", "try", "typealias", "unowned", "var", "weak",
            "where", "while", "get", "set", "willSet", "didSet", "sending", "borrowing"
        ],
        literals: ["true", "false", "nil", "self", "Self"],
        slashLineComment: true, hashLineComment: false, dashLineComment: false,
        blockComment: true, nestedBlockComment: true, singleQuoteString: false,
        backtickString: false, tripleQuoteString: true, caseInsensitiveKeywords: false,
        hasAtAttributes: true
    )

    static let typescript = LanguageSpec(
        keywords: [
            "abstract", "as", "async", "await", "break", "case", "catch", "class", "const",
            "constructor", "continue", "debugger", "declare", "default", "delete", "do", "else",
            "enum", "export", "extends", "finally", "for", "from", "function", "get", "if",
            "implements", "import", "in", "infer", "instanceof", "interface", "is", "keyof",
            "let", "module", "namespace", "new", "of", "override", "package", "private",
            "protected", "public", "readonly", "return", "satisfies", "set", "static", "super",
            "switch", "this", "throw", "try", "type", "typeof", "var", "void", "while", "with", "yield"
        ],
        literals: ["true", "false", "null", "undefined", "NaN", "Infinity"],
        slashLineComment: true, hashLineComment: false, dashLineComment: false,
        blockComment: true, nestedBlockComment: false, singleQuoteString: true,
        backtickString: true, tripleQuoteString: false, caseInsensitiveKeywords: false,
        hasAtAttributes: true
    )

    static let python = LanguageSpec(
        keywords: [
            "and", "as", "assert", "async", "await", "break", "case", "class", "continue",
            "def", "del", "elif", "else", "except", "finally", "for", "from", "global", "if",
            "import", "in", "is", "lambda", "match", "nonlocal", "not", "or", "pass", "raise",
            "return", "try", "type", "while", "with", "yield"
        ],
        literals: ["True", "False", "None", "self", "cls"],
        slashLineComment: false, hashLineComment: true, dashLineComment: false,
        blockComment: false, nestedBlockComment: false, singleQuoteString: true,
        backtickString: false, tripleQuoteString: true, caseInsensitiveKeywords: false,
        hasAtAttributes: true
    )

    static let go = LanguageSpec(
        keywords: [
            "break", "case", "chan", "const", "continue", "default", "defer", "else",
            "fallthrough", "for", "func", "go", "goto", "if", "import", "interface", "map",
            "package", "range", "return", "select", "struct", "switch", "type", "var"
        ],
        literals: ["true", "false", "nil", "iota", "error", "string", "int", "int64", "uint", "bool", "byte", "rune", "float64", "any"],
        slashLineComment: true, hashLineComment: false, dashLineComment: false,
        blockComment: true, nestedBlockComment: false, singleQuoteString: true,
        backtickString: true, tripleQuoteString: false, caseInsensitiveKeywords: false,
        hasAtAttributes: false
    )

    static let rust = LanguageSpec(
        keywords: [
            "as", "async", "await", "break", "const", "continue", "crate", "dyn", "else",
            "enum", "extern", "fn", "for", "if", "impl", "in", "let", "loop", "match", "mod",
            "move", "mut", "pub", "ref", "return", "static", "struct", "super", "trait", "type",
            "unsafe", "use", "where", "while"
        ],
        literals: ["true", "false", "self", "Self", "Some", "None", "Ok", "Err", "str", "bool", "usize", "isize", "u8", "u16", "u32", "u64", "i32", "i64", "f32", "f64"],
        slashLineComment: true, hashLineComment: false, dashLineComment: false,
        blockComment: true, nestedBlockComment: true, singleQuoteString: false,
        backtickString: false, tripleQuoteString: false, caseInsensitiveKeywords: false,
        hasAtAttributes: false
    )

    static let sql = LanguageSpec(
        keywords: [
            "select", "from", "where", "insert", "into", "values", "update", "set", "delete",
            "create", "table", "index", "view", "drop", "alter", "add", "column", "join",
            "inner", "left", "right", "full", "outer", "on", "as", "and", "or", "not", "in",
            "is", "like", "ilike", "between", "order", "by", "group", "having", "limit",
            "offset", "distinct", "union", "all", "case", "when", "then", "else", "end",
            "primary", "key", "foreign", "references", "unique", "default", "constraint",
            "exists", "with", "recursive", "returning", "begin", "commit", "rollback",
            "asc", "desc", "count", "sum", "avg", "min", "max", "coalesce", "cast", "if", "using"
        ],
        literals: ["null", "true", "false", "text", "integer", "int", "bigint", "real", "boolean", "varchar", "json", "jsonb", "timestamp", "uuid", "blob"],
        slashLineComment: false, hashLineComment: false, dashLineComment: true,
        blockComment: true, nestedBlockComment: false, singleQuoteString: true,
        backtickString: false, tripleQuoteString: false, caseInsensitiveKeywords: true,
        hasAtAttributes: false
    )

    static let cLike = LanguageSpec(
        keywords: [
            "auto", "bool", "break", "case", "catch", "char", "class", "const", "constexpr",
            "continue", "default", "delete", "do", "double", "else", "enum", "explicit",
            "extern", "final", "float", "for", "friend", "goto", "if", "import", "inline",
            "int", "interface", "long", "namespace", "new", "override", "package", "private",
            "protected", "public", "return", "short", "signed", "sizeof", "static", "struct",
            "switch", "template", "this", "throw", "try", "typedef", "typename", "union",
            "unsigned", "using", "val", "var", "virtual", "void", "volatile", "while", "fun"
        ],
        literals: ["true", "false", "null", "nullptr", "NULL", "nil", "self", "super"],
        slashLineComment: true, hashLineComment: false, dashLineComment: false,
        blockComment: true, nestedBlockComment: false, singleQuoteString: true,
        backtickString: false, tripleQuoteString: false, caseInsensitiveKeywords: false,
        hasAtAttributes: true
    )

    static let generic = LanguageSpec(
        keywords: [
            "if", "else", "for", "while", "return", "func", "function", "def", "class",
            "struct", "enum", "import", "export", "from", "const", "let", "var", "try",
            "catch", "throw", "async", "await", "switch", "case", "break", "continue", "in"
        ],
        literals: ["true", "false", "null", "nil", "none", "None", "True", "False"],
        slashLineComment: true, hashLineComment: true, dashLineComment: false,
        blockComment: true, nestedBlockComment: false, singleQuoteString: true,
        backtickString: true, tripleQuoteString: false, caseInsensitiveKeywords: false,
        hasAtAttributes: false
    )
}

// MARK: - Scanners

private extension SyntaxHighlighter {
    static func isASCIIAlpha(_ v: UInt32) -> Bool {
        (v >= 65 && v <= 90) || (v >= 97 && v <= 122)
    }

    static func isASCIIDigit(_ v: UInt32) -> Bool {
        v >= 48 && v <= 57
    }

    static func isIdentStart(_ v: UInt32) -> Bool {
        isASCIIAlpha(v) || v == 95 || v == 36
    }

    static func isIdentContinue(_ v: UInt32) -> Bool {
        isIdentStart(v) || isASCIIDigit(v)
    }

    static func isHexDigit(_ v: UInt32) -> Bool {
        isASCIIDigit(v) || (v >= 65 && v <= 70) || (v >= 97 && v <= 102)
    }

    static func isOperatorChar(_ v: UInt32) -> Bool {
        switch v {
        case 33, 37, 38, 42, 43, 45, 47, 58, 60, 61, 62, 63, 94, 124, 126:
            return true
        default:
            return false
        }
    }

    static func sliceString(_ s: [Unicode.Scalar], _ start: Int, _ end: Int) -> String {
        String(String.UnicodeScalarView(s[start..<end]))
    }

    static func scanToEndOfLine(_ s: [Unicode.Scalar], from index: Int) -> Int {
        var i = index
        while i < s.count && s[i].value != 10 { i += 1 }
        return i
    }

    static func scanQuoted(_ s: [Unicode.Scalar], from start: Int, quote: UInt32, allowMultiline: Bool) -> Int {
        var i = start + 1
        while i < s.count {
            let v = s[i].value
            if v == 92 { // backslash escape
                i = min(s.count, i + 2)
                continue
            }
            if v == quote {
                return i + 1
            }
            if v == 10 && !allowMultiline {
                return i
            }
            i += 1
        }
        return i
    }

    static func scanTripleQuoted(_ s: [Unicode.Scalar], from start: Int, quote: UInt32) -> Int {
        var i = start + 3
        while i < s.count {
            let v = s[i].value
            if v == 92 {
                i = min(s.count, i + 2)
                continue
            }
            if v == quote && i + 2 < s.count && s[i + 1].value == quote && s[i + 2].value == quote {
                return i + 3
            }
            i += 1
        }
        return i
    }

    static func scanNumber(_ s: [Unicode.Scalar], from start: Int) -> Int {
        var i = start
        if i + 1 < s.count && s[i].value == 48 {
            let next = s[i + 1].value
            if next == 120 || next == 88 { // 0x
                i += 2
                while i < s.count && (isHexDigit(s[i].value) || s[i].value == 95) { i += 1 }
                return i
            }
            if next == 98 || next == 66 || next == 111 || next == 79 { // 0b / 0o
                i += 2
                while i < s.count && (isASCIIDigit(s[i].value) || s[i].value == 95) { i += 1 }
                return i
            }
        }
        while i < s.count && (isASCIIDigit(s[i].value) || s[i].value == 95) { i += 1 }
        if i + 1 < s.count && s[i].value == 46 && isASCIIDigit(s[i + 1].value) {
            i += 1
            while i < s.count && (isASCIIDigit(s[i].value) || s[i].value == 95) { i += 1 }
        }
        if i < s.count && (s[i].value == 101 || s[i].value == 69) {
            var j = i + 1
            if j < s.count && (s[j].value == 43 || s[j].value == 45) { j += 1 }
            if j < s.count && isASCIIDigit(s[j].value) {
                i = j
                while i < s.count && (isASCIIDigit(s[i].value) || s[i].value == 95) { i += 1 }
            }
        }
        return i
    }

    static func highlightCode(code: String, spec: LanguageSpec, palette: TokenPalette) -> AttributedString {
        let s = Array(code.unicodeScalars)
        var builder = AttributedBuilder(scalars: s, palette: palette)
        var i = 0
        let n = s.count

        while i < n {
            let v = s[i].value

            // Line comments
            if spec.slashLineComment && v == 47 && i + 1 < n && s[i + 1].value == 47 {
                let end = scanToEndOfLine(s, from: i + 2)
                builder.emit(i..<end, kind: .comment)
                i = end
                continue
            }
            if spec.hashLineComment && v == 35 {
                let end = scanToEndOfLine(s, from: i + 1)
                builder.emit(i..<end, kind: .comment)
                i = end
                continue
            }
            if spec.dashLineComment && v == 45 && i + 1 < n && s[i + 1].value == 45 {
                let end = scanToEndOfLine(s, from: i + 2)
                builder.emit(i..<end, kind: .comment)
                i = end
                continue
            }

            // Block comments
            if spec.blockComment && v == 47 && i + 1 < n && s[i + 1].value == 42 {
                var j = i + 2
                var depth = 1
                while j < n && depth > 0 {
                    if spec.nestedBlockComment && s[j].value == 47 && j + 1 < n && s[j + 1].value == 42 {
                        depth += 1
                        j += 2
                    } else if s[j].value == 42 && j + 1 < n && s[j + 1].value == 47 {
                        depth -= 1
                        j += 2
                    } else {
                        j += 1
                    }
                }
                builder.emit(i..<j, kind: .comment)
                i = j
                continue
            }

            // Preprocessor / Swift directives (#if, #include, #available)
            if !spec.hashLineComment && v == 35 && i + 1 < n && isASCIIAlpha(s[i + 1].value) {
                var j = i + 2
                while j < n && isIdentContinue(s[j].value) { j += 1 }
                builder.emit(i..<j, kind: .keyword)
                i = j
                continue
            }

            // Attributes / decorators (@MainActor, @Observable)
            if spec.hasAtAttributes && v == 64 && i + 1 < n && isASCIIAlpha(s[i + 1].value) {
                var j = i + 2
                while j < n && isIdentContinue(s[j].value) { j += 1 }
                builder.emit(i..<j, kind: .type)
                i = j
                continue
            }

            // Strings
            if v == 34 || (spec.singleQuoteString && v == 39) || (spec.backtickString && v == 96) {
                let end: Int
                if spec.tripleQuoteString && (v == 34 || v == 39) && i + 2 < n && s[i + 1].value == v && s[i + 2].value == v {
                    end = scanTripleQuoted(s, from: i, quote: v)
                } else {
                    end = scanQuoted(s, from: i, quote: v, allowMultiline: v == 96)
                }
                builder.emit(i..<end, kind: .string)
                i = end
                continue
            }

            // Numbers
            if isASCIIDigit(v) {
                let end = scanNumber(s, from: i)
                builder.emit(i..<end, kind: .number)
                i = end
                continue
            }

            // Identifiers / keywords / types / functions
            if isIdentStart(v) {
                var j = i + 1
                while j < n && isIdentContinue(s[j].value) { j += 1 }
                let word = sliceString(s, i, j)
                let lookup = spec.caseInsensitiveKeywords ? word.lowercased() : word

                let kind: TokenKind
                if spec.keywords.contains(lookup) {
                    kind = .keyword
                } else if spec.literals.contains(lookup) {
                    kind = .number
                } else if v >= 65 && v <= 90 {
                    kind = .type
                } else {
                    var peek = j
                    while peek < n && (s[peek].value == 32 || s[peek].value == 9) { peek += 1 }
                    if peek < n && s[peek].value == 40 {
                        kind = .function
                    } else if v == 36 {
                        kind = .variable
                    } else {
                        kind = .plain
                    }
                }
                builder.emit(i..<j, kind: kind)
                i = j
                continue
            }

            // Operators
            if isOperatorChar(v) {
                var j = i + 1
                while j < n && isOperatorChar(s[j].value) && !(spec.slashLineComment && s[j - 1].value == 47 && s[j].value == 47) && !(spec.blockComment && s[j - 1].value == 47 && s[j].value == 42) {
                    j += 1
                }
                builder.emit(i..<j, kind: .op)
                i = j
                continue
            }

            builder.emit(i..<(i + 1), kind: .plain)
            i += 1
        }

        return builder.finish()
    }

    static func highlightJSON(code: String, palette: TokenPalette) -> AttributedString {
        let s = Array(code.unicodeScalars)
        var builder = AttributedBuilder(scalars: s, palette: palette)
        var i = 0
        let n = s.count

        while i < n {
            let v = s[i].value
            if v == 47 && i + 1 < n && s[i + 1].value == 47 {
                let end = scanToEndOfLine(s, from: i + 2)
                builder.emit(i..<end, kind: .comment)
                i = end
            } else if v == 34 {
                let end = scanQuoted(s, from: i, quote: 34, allowMultiline: false)
                var peek = end
                while peek < n && (s[peek].value == 32 || s[peek].value == 9) { peek += 1 }
                let isKey = (peek < n && s[peek].value == 58)
                builder.emit(i..<end, kind: isKey ? .variable : .string)
                i = end
            } else if isASCIIDigit(v) || (v == 45 && i + 1 < n && isASCIIDigit(s[i + 1].value)) {
                let start = i
                if v == 45 { i += 1 }
                let end = scanNumber(s, from: i)
                builder.emit(start..<end, kind: .number)
                i = end
            } else if isASCIIAlpha(v) {
                var j = i + 1
                while j < n && isASCIIAlpha(s[j].value) { j += 1 }
                let word = sliceString(s, i, j)
                let kind: TokenKind = (word == "true" || word == "false" || word == "null") ? .keyword : .plain
                builder.emit(i..<j, kind: kind)
                i = j
            } else if v == 58 {
                builder.emit(i..<(i + 1), kind: .op)
                i += 1
            } else {
                builder.emit(i..<(i + 1), kind: .plain)
                i += 1
            }
        }
        return builder.finish()
    }

    static func highlightYAML(code: String, palette: TokenPalette) -> AttributedString {
        let s = Array(code.unicodeScalars)
        var builder = AttributedBuilder(scalars: s, palette: palette)
        var i = 0
        let n = s.count

        while i < n {
            let lineEnd = scanToEndOfLine(s, from: i)
            var cursor = i
            while cursor < lineEnd && (s[cursor].value == 32 || s[cursor].value == 9) { cursor += 1 }
            if cursor > i { builder.emit(i..<cursor, kind: .plain) }

            if cursor < lineEnd && s[cursor].value == 35 {
                builder.emit(cursor..<lineEnd, kind: .comment)
            } else {
                if cursor + 1 < lineEnd && s[cursor].value == 45 && s[cursor + 1].value == 32 {
                    builder.emit(cursor..<(cursor + 1), kind: .op)
                    cursor += 1
                    while cursor < lineEnd && s[cursor].value == 32 {
                        builder.emit(cursor..<(cursor + 1), kind: .plain)
                        cursor += 1
                    }
                }
                // Check for key:
                var colonIdx: Int?
                var j = cursor
                while j < lineEnd {
                    let v = s[j].value
                    if v == 34 || v == 39 || v == 35 { break }
                    if v == 58 && (j + 1 == lineEnd || s[j + 1].value == 32 || s[j + 1].value == 9) {
                        colonIdx = j
                        break
                    }
                    j += 1
                }
                if let colon = colonIdx, colon > cursor {
                    builder.emit(cursor..<colon, kind: .variable)
                    builder.emit(colon..<(colon + 1), kind: .op)
                    cursor = colon + 1
                }
                highlightYAMLValue(s, from: cursor, to: lineEnd, builder: &builder)
            }

            if lineEnd < n {
                builder.emit(lineEnd..<(lineEnd + 1), kind: .plain)
                i = lineEnd + 1
            } else {
                i = n
            }
        }
        return builder.finish()
    }

    static func highlightYAMLValue(_ s: [Unicode.Scalar], from start: Int, to end: Int, builder: inout AttributedBuilder) {
        var i = start
        while i < end {
            let v = s[i].value
            if v == 35 && (i == start || s[i - 1].value == 32 || s[i - 1].value == 9) {
                builder.emit(i..<end, kind: .comment)
                return
            } else if v == 34 || v == 39 {
                let qEnd = min(end, scanQuoted(s, from: i, quote: v, allowMultiline: false))
                builder.emit(i..<qEnd, kind: .string)
                i = qEnd
            } else if isASCIIDigit(v) {
                let nEnd = min(end, scanNumber(s, from: i))
                builder.emit(i..<nEnd, kind: .number)
                i = nEnd
            } else if isASCIIAlpha(v) {
                var j = i + 1
                while j < end && isIdentContinue(s[j].value) { j += 1 }
                let w = sliceString(s, i, j).lowercased()
                let isLit = (w == "true" || w == "false" || w == "null" || w == "yes" || w == "no")
                builder.emit(i..<j, kind: isLit ? .keyword : .string)
                i = j
            } else {
                builder.emit(i..<(i + 1), kind: .plain)
                i += 1
            }
        }
    }

    static func highlightBash(code: String, palette: TokenPalette) -> AttributedString {
        let keywords: Set<String> = [
            "if", "then", "else", "elif", "fi", "for", "while", "until", "do", "done",
            "case", "esac", "in", "function", "return", "local", "export", "readonly",
            "set", "unset", "exit", "break", "continue", "cd", "echo", "printf", "source",
            "FROM", "RUN", "CMD", "COPY", "ADD", "ENV", "WORKDIR", "EXPOSE", "ENTRYPOINT", "ARG"
        ]
        let s = Array(code.unicodeScalars)
        var builder = AttributedBuilder(scalars: s, palette: palette)
        var i = 0
        let n = s.count

        while i < n {
            let v = s[i].value
            if v == 35 {
                let end = scanToEndOfLine(s, from: i + 1)
                builder.emit(i..<end, kind: .comment)
                i = end
            } else if v == 34 || v == 39 || v == 96 {
                let end = scanQuoted(s, from: i, quote: v, allowMultiline: true)
                builder.emit(i..<end, kind: .string)
                i = end
            } else if v == 36 {
                var j = i + 1
                if j < n && s[j].value == 123 {
                    while j < n && s[j].value != 125 && s[j].value != 10 { j += 1 }
                    if j < n && s[j].value == 125 { j += 1 }
                } else {
                    while j < n && (isIdentContinue(s[j].value) || s[j].value == 63 || s[j].value == 64 || s[j].value == 42) {
                        j += 1
                    }
                }
                builder.emit(i..<j, kind: .variable)
                i = j
            } else if isIdentStart(v) {
                var j = i + 1
                while j < n && (isIdentContinue(s[j].value) || s[j].value == 45) { j += 1 }
                let w = sliceString(s, i, j)
                builder.emit(i..<j, kind: keywords.contains(w) ? .keyword : .plain)
                i = j
            } else if isASCIIDigit(v) {
                let end = scanNumber(s, from: i)
                builder.emit(i..<end, kind: .number)
                i = end
            } else if v == 124 || v == 38 || v == 59 || v == 60 || v == 62 || v == 61 {
                builder.emit(i..<(i + 1), kind: .op)
                i += 1
            } else {
                builder.emit(i..<(i + 1), kind: .plain)
                i += 1
            }
        }
        return builder.finish()
    }

    static func highlightMarkup(code: String, palette: TokenPalette) -> AttributedString {
        let s = Array(code.unicodeScalars)
        var builder = AttributedBuilder(scalars: s, palette: palette)
        var i = 0
        let n = s.count

        while i < n {
            if s[i].value == 60 { // <
                if i + 3 < n && s[i + 1].value == 33 && s[i + 2].value == 45 && s[i + 3].value == 45 {
                    var j = i + 4
                    while j + 2 < n && !(s[j].value == 45 && s[j + 1].value == 45 && s[j + 2].value == 62) { j += 1 }
                    j = min(n, j + 3)
                    builder.emit(i..<j, kind: .comment)
                    i = j
                    continue
                }
                builder.emit(i..<(i + 1), kind: .op)
                i += 1
                if i < n && (s[i].value == 47 || s[i].value == 33 || s[i].value == 63) {
                    builder.emit(i..<(i + 1), kind: .op)
                    i += 1
                }
                let tagStart = i
                while i < n && (isIdentContinue(s[i].value) || s[i].value == 45 || s[i].value == 58) { i += 1 }
                if i > tagStart { builder.emit(tagStart..<i, kind: .keyword) }

                while i < n && s[i].value != 62 {
                    let v = s[i].value
                    if v == 34 || v == 39 {
                        let end = scanQuoted(s, from: i, quote: v, allowMultiline: true)
                        builder.emit(i..<end, kind: .string)
                        i = end
                    } else if isIdentStart(v) {
                        var j = i + 1
                        while j < n && (isIdentContinue(s[j].value) || s[j].value == 45 || s[j].value == 58) { j += 1 }
                        builder.emit(i..<j, kind: .variable)
                        i = j
                    } else if v == 61 || v == 47 || v == 63 {
                        builder.emit(i..<(i + 1), kind: .op)
                        i += 1
                    } else {
                        builder.emit(i..<(i + 1), kind: .plain)
                        i += 1
                    }
                }
                if i < n && s[i].value == 62 {
                    builder.emit(i..<(i + 1), kind: .op)
                    i += 1
                }
            } else {
                let start = i
                while i < n && s[i].value != 60 { i += 1 }
                builder.emit(start..<i, kind: .plain)
            }
        }
        return builder.finish()
    }

    static func highlightCSS(code: String, palette: TokenPalette) -> AttributedString {
        let s = Array(code.unicodeScalars)
        var builder = AttributedBuilder(scalars: s, palette: palette)
        var i = 0
        let n = s.count

        while i < n {
            let v = s[i].value
            if v == 47 && i + 1 < n && s[i + 1].value == 42 {
                var j = i + 2
                while j + 1 < n && !(s[j].value == 42 && s[j + 1].value == 47) { j += 1 }
                j = min(n, j + 2)
                builder.emit(i..<j, kind: .comment)
                i = j
            } else if v == 47 && i + 1 < n && s[i + 1].value == 47 {
                let end = scanToEndOfLine(s, from: i + 2)
                builder.emit(i..<end, kind: .comment)
                i = end
            } else if v == 34 || v == 39 {
                let end = scanQuoted(s, from: i, quote: v, allowMultiline: false)
                builder.emit(i..<end, kind: .string)
                i = end
            } else if v == 64 && i + 1 < n && isASCIIAlpha(s[i + 1].value) {
                var j = i + 2
                while j < n && (isIdentContinue(s[j].value) || s[j].value == 45) { j += 1 }
                builder.emit(i..<j, kind: .keyword)
                i = j
            } else if v == 35 && i + 1 < n && isHexDigit(s[i + 1].value) {
                var j = i + 2
                while j < n && isHexDigit(s[j].value) { j += 1 }
                builder.emit(i..<j, kind: .number)
                i = j
            } else if v == 45 && i + 1 < n && s[i + 1].value == 45 {
                var j = i + 2
                while j < n && (isIdentContinue(s[j].value) || s[j].value == 45) { j += 1 }
                builder.emit(i..<j, kind: .variable)
                i = j
            } else if isASCIIDigit(v) {
                var j = scanNumber(s, from: i)
                while j < n && (isASCIIAlpha(s[j].value) || s[j].value == 37) { j += 1 }
                builder.emit(i..<j, kind: .number)
                i = j
            } else if isIdentStart(v) || v == 45 {
                var j = i + 1
                while j < n && (isIdentContinue(s[j].value) || s[j].value == 45) { j += 1 }
                var peek = j
                while peek < n && (s[peek].value == 32 || s[peek].value == 9) { peek += 1 }
                let kind: TokenKind = (peek < n && s[peek].value == 58) ? .variable : (peek < n && s[peek].value == 40 ? .function : .plain)
                builder.emit(i..<j, kind: kind)
                i = j
            } else {
                builder.emit(i..<(i + 1), kind: .plain)
                i += 1
            }
        }
        return builder.finish()
    }

    static func highlightDiff(code: String, palette: TokenPalette) -> AttributedString {
        let s = Array(code.unicodeScalars)
        var builder = AttributedBuilder(scalars: s, palette: palette)
        var i = 0
        let n = s.count

        while i < n {
            let lineEnd = scanToEndOfLine(s, from: i)
            let line = sliceString(s, i, min(lineEnd, i + 6))
            let kind: TokenKind
            if line.hasPrefix("+++") || line.hasPrefix("---") || line.hasPrefix("diff ") || line.hasPrefix("index ") {
                kind = .type
            } else if line.hasPrefix("@@") {
                kind = .diffHunk
            } else if line.hasPrefix("+") {
                kind = .diffAdd
            } else if line.hasPrefix("-") {
                kind = .diffRemove
            } else {
                kind = .plain
            }
            let emitEnd = lineEnd < n ? lineEnd + 1 : n
            builder.emit(i..<emitEnd, kind: kind)
            i = emitEnd
        }
        return builder.finish()
    }

    static func highlightMarkdown(code: String, palette: TokenPalette) -> AttributedString {
        let s = Array(code.unicodeScalars)
        var builder = AttributedBuilder(scalars: s, palette: palette)
        var i = 0
        let n = s.count

        while i < n {
            let lineEnd = scanToEndOfLine(s, from: i)
            let prefix = sliceString(s, i, min(lineEnd, i + 4))
            let emitEnd = lineEnd < n ? lineEnd + 1 : n
            if prefix.hasPrefix("#") {
                builder.emit(i..<emitEnd, kind: .keyword)
            } else if prefix.hasPrefix("```") || prefix.hasPrefix("~~~") {
                builder.emit(i..<emitEnd, kind: .comment)
            } else if prefix.hasPrefix("> ") {
                builder.emit(i..<emitEnd, kind: .comment)
            } else {
                var c = i
                while c < lineEnd {
                    if s[c].value == 96 {
                        let end = min(lineEnd, scanQuoted(s, from: c, quote: 96, allowMultiline: false))
                        builder.emit(c..<end, kind: .string)
                        c = end
                    } else {
                        builder.emit(c..<(c + 1), kind: .plain)
                        c += 1
                    }
                }
                if lineEnd < n { builder.emit(lineEnd..<(lineEnd + 1), kind: .plain) }
            }
            i = emitEnd
        }
        return builder.finish()
    }
}
