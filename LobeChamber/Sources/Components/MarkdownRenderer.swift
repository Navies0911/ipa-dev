import Foundation
import Markdown
import SwiftUI

/// Bounded in-memory cache for parsed Markdown segments and AST documents of completed messages.
/// Prevents repeated synchronous regex + `swift-markdown` parsing while scrolling or streaming.
@MainActor
final class MarkdownRenderCache {
    static let shared = MarkdownRenderCache()

    final class SegmentsBox: NSObject {
        let segments: [MarkdownSegment]
        init(_ segments: [MarkdownSegment]) { self.segments = segments }
    }

    final class DocumentBox: NSObject {
        let document: Markdown.Document
        let mathTokens: [String: String]
        init(document: Markdown.Document, mathTokens: [String: String]) {
            self.document = document
            self.mathTokens = mathTokens
        }
    }

    private let segmentsCache: NSCache<NSString, SegmentsBox> = {
        let c = NSCache<NSString, SegmentsBox>()
        c.countLimit = 180
        return c
    }()

    private let documentCache: NSCache<NSString, DocumentBox> = {
        let c = NSCache<NSString, DocumentBox>()
        c.countLimit = 240
        return c
    }()

    func segments(for content: String) -> [MarkdownSegment] {
        let key = content as NSString
        if let hit = segmentsCache.object(forKey: key) {
            return hit.segments
        }
        let parsed = MarkdownSegmenter.split(content, isStreaming: false)
        segmentsCache.setObject(SegmentsBox(parsed), forKey: key)
        return parsed
    }

    func document(for trimmed: String) -> (document: Markdown.Document, mathTokens: [String: String]) {
        let key = trimmed as NSString
        if let hit = documentCache.object(forKey: key) {
            return (hit.document, hit.mathTokens)
        }
        let prepared = ProsePreprocessor.prepare(trimmed)
        let doc = Markdown.Document(parsing: prepared.markdown)
        documentCache.setObject(DocumentBox(document: doc, mathTokens: prepared.mathTokens), forKey: key)
        return (doc, prepared.mathTokens)
    }

    func removeAll() {
        segmentsCache.removeAllObjects()
        documentCache.removeAllObjects()
    }
}

/// Flat editorial Markdown renderer backed by `MarkdownSegmenter` + `swift-markdown` (`0.9.0`).
/// `import Markdown` is strictly isolated to this file and all AST/SwiftUI overlapping symbols are qualified.
struct MarkdownRenderer: View, Equatable {
    @Environment(\.appTheme) private var theme
    @ScaledMetric(relativeTo: .body) private var scaledBodySize: CGFloat = 16

    let content: String
    var isStreaming: Bool = false
    var codeFontSize: CGFloat = 13.5
    var onExpandWidget: ((VisualWidgetKind, String, String?) -> Void)? = nil
    var onSendPrompt: ((String) -> Void)? = nil
    var onPreviewImage: ((URL, String?) -> Void)? = nil
    var imageLoader: (@Sendable (String) async throws -> Data)? = nil
    var serverBaseURL: String? = nil

    static func == (lhs: MarkdownRenderer, rhs: MarkdownRenderer) -> Bool {
        lhs.content == rhs.content
            && lhs.isStreaming == rhs.isStreaming
            && lhs.codeFontSize == rhs.codeFontSize
            && lhs.serverBaseURL == rhs.serverBaseURL
    }

    init(
        content: String,
        isStreaming: Bool = false,
        codeFontSize: CGFloat = 13.5,
        onExpandWidget: ((VisualWidgetKind, String, String?) -> Void)? = nil,
        onSendPrompt: ((String) -> Void)? = nil,
        onPreviewImage: ((URL, String?) -> Void)? = nil,
        imageLoader: (@Sendable (String) async throws -> Data)? = nil,
        serverBaseURL: String? = nil
    ) {
        self.content = content
        self.isStreaming = isStreaming
        self.codeFontSize = codeFontSize
        self.onExpandWidget = onExpandWidget
        self.onSendPrompt = onSendPrompt
        self.onPreviewImage = onPreviewImage
        self.imageLoader = imageLoader
        self.serverBaseURL = serverBaseURL
    }

    private var bodyFontSize: CGFloat {
        min(28, max(13, scaledBodySize))
    }

    var body: some View {
        let segments = isStreaming
            ? MarkdownSegmenter.split(content, isStreaming: true)
            : MarkdownRenderCache.shared.segments(for: content)

        VStack(alignment: .leading, spacing: OCSpacing.md) {
            ForEach(Array(segments.enumerated()), id: \.element.id) { idx, segment in
                segmentView(segment, isLastStreamingSegment: isStreaming && idx == segments.count - 1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func segmentView(_ segment: MarkdownSegment, isLastStreamingSegment: Bool) -> some View {
        switch segment {
        case .markdown(_, let text):
            MarkdownDocumentView(
                source: text,
                isStreaming: isLastStreamingSegment,
                theme: theme,
                bodyFontSize: bodyFontSize,
                codeFontSize: codeFontSize,
                onExpandWidget: onExpandWidget,
                onSendPrompt: onSendPrompt,
                onPreviewImage: onPreviewImage,
                imageLoader: imageLoader,
                serverBaseURL: serverBaseURL
            )
            .equatable()

        case .codeBlock(_, let language, let code, _):
            CodeBlockView(
                language: language,
                code: code,
                fontSize: codeFontSize,
                onPreviewHTML: onExpandWidget.map { handler in
                    { raw in
                        let isSVG = language.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "svg"
                        handler(isSVG ? .svg : .html, raw, nil)
                    }
                }
            )

        case .widget(_, let kind, let code, let title, let incomplete):
            SandboxedWebCard(
                kind: kind,
                code: code,
                title: title,
                incomplete: incomplete,
                onExpand: onExpandWidget.map { handler in
                    { handler(kind, code, title) }
                },
                onSendPrompt: onSendPrompt
            )
        }
    }
}

// MARK: - AST Block Rendering

private struct MarkdownDocumentView: View, Equatable {
    let source: String
    let isStreaming: Bool
    let theme: AppTheme
    let bodyFontSize: CGFloat
    let codeFontSize: CGFloat
    let onExpandWidget: ((VisualWidgetKind, String, String?) -> Void)?
    let onSendPrompt: ((String) -> Void)?
    let onPreviewImage: ((URL, String?) -> Void)?
    let imageLoader: (@Sendable (String) async throws -> Data)?
    let serverBaseURL: String?

    static func == (lhs: MarkdownDocumentView, rhs: MarkdownDocumentView) -> Bool {
        lhs.source == rhs.source
            && lhs.isStreaming == rhs.isStreaming
            && lhs.theme == rhs.theme
            && lhs.bodyFontSize == rhs.bodyFontSize
            && lhs.codeFontSize == rhs.codeFontSize
            && lhs.serverBaseURL == rhs.serverBaseURL
    }

    var body: some View {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let parsed: (document: Markdown.Document, mathTokens: [String: String]) = {
                if isStreaming {
                    let prepared = ProsePreprocessor.prepare(trimmed)
                    return (Markdown.Document(parsing: prepared.markdown), prepared.mathTokens)
                }
                return MarkdownRenderCache.shared.document(for: trimmed)
            }()
            let blocks = Array(parsed.document.children)
            VStack(alignment: .leading, spacing: OCSpacing.md) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, node in
                    renderBlock(node, depth: 0, textColor: theme.textPrimary, mathTokens: parsed.mathTokens)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func renderBlock(
        _ node: any Markdown.Markup,
        depth: Int,
        textColor: Color,
        mathTokens: [String: String]
    ) -> AnyView {
        if depth > 8 {
            return AnyView(
                SwiftUI.Text(node.format())
                    .font(.system(size: bodyFontSize))
                    .foregroundStyle(textColor)
                    .fixedSize(horizontal: false, vertical: true)
            )
        }

        switch node {
        case let heading as Markdown.Heading:
            return AnyView(headingView(heading, textColor: textColor, mathTokens: mathTokens))

        case let paragraph as Markdown.Paragraph:
            return AnyView(paragraphView(paragraph, textColor: textColor, mathTokens: mathTokens))

        case let codeBlock as Markdown.CodeBlock:
            let lang = codeBlock.language ?? ""
            return AnyView(
                CodeBlockView(
                    language: lang,
                    code: codeBlock.code,
                    fontSize: codeFontSize,
                    onPreviewHTML: onExpandWidget.map { handler in
                        { html in handler(.html, html, nil) }
                    }
                )
            )

        case let quote as Markdown.BlockQuote:
            return AnyView(blockQuoteView(quote, depth: depth, mathTokens: mathTokens))

        case let unordered as Markdown.UnorderedList:
            return AnyView(unorderedListView(unordered, depth: depth, textColor: textColor, mathTokens: mathTokens))

        case let ordered as Markdown.OrderedList:
            return AnyView(orderedListView(ordered, depth: depth, textColor: textColor, mathTokens: mathTokens))

        case let table as Markdown.Table:
            return AnyView(tableView(table, mathTokens: mathTokens))

        case is Markdown.ThematicBreak:
            return AnyView(
                OCHairline()
                    .padding(.vertical, OCSpacing.xs)
            )

        case let htmlBlock as Markdown.HTMLBlock:
            return AnyView(htmlBlockView(htmlBlock.rawHTML))

        default:
            let plain = InlineAttributedBuilder.build(
                from: Array(node.children),
                theme: theme,
                baseSize: bodyFontSize,
                baseWeight: .regular,
                baseColor: textColor,
                mathTokens: mathTokens
            )
            if plain.characters.isEmpty {
                return AnyView(EmptyView())
            }
            return AnyView(
                SwiftUI.Text(plain)
                    .lineSpacing(OCTypography.proseLineSpacing)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            )
        }
    }

    private func headingView(_ heading: Markdown.Heading, textColor: Color, mathTokens: [String: String]) -> some View {
        let scale = bodyFontSize / 16.0
        let size: CGFloat
        let weight: Font.Weight
        let topPad: CGFloat
        switch heading.level {
        case 1: size = 22 * scale; weight = .semibold; topPad = 6
        case 2: size = 19 * scale; weight = .semibold; topPad = 5
        case 3: size = 17 * scale; weight = .medium; topPad = 4
        default: size = 15.5 * scale; weight = .semibold; topPad = 2
        }

        let attr = InlineAttributedBuilder.build(
            from: Array(heading.children),
            theme: theme,
            baseSize: size,
            baseWeight: weight,
            baseColor: textColor,
            mathTokens: mathTokens
        )

        return SwiftUI.Text(attr)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, topPad)
            .textSelection(.enabled)
            .accessibilityAddTraits(.isHeader)
    }

    private enum ParagraphRun {
        case text(AttributedString)
        case image(Markdown.Image)
    }

    @ViewBuilder
    private func paragraphView(_ paragraph: Markdown.Paragraph, textColor: Color, mathTokens: [String: String]) -> some View {
        let children = Array(paragraph.children)
        let hasImage = children.contains { $0 is Markdown.Image }
        if !hasImage {
            let attr = InlineAttributedBuilder.build(
                from: children,
                theme: theme,
                baseSize: bodyFontSize,
                baseWeight: .regular,
                baseColor: textColor,
                mathTokens: mathTokens
            )
            SwiftUI.Text(attr)
                .lineSpacing(OCTypography.proseLineSpacing)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        } else if children.count == 1, let image = children[0] as? Markdown.Image {
            standaloneImageView(image)
        } else {
            let runs = splitParagraphRuns(children, textColor: textColor, mathTokens: mathTokens)
            VStack(alignment: .leading, spacing: OCSpacing.sm) {
                ForEach(Array(runs.enumerated()), id: \.offset) { _, run in
                    switch run {
                    case .text(let attr):
                        SwiftUI.Text(attr)
                            .lineSpacing(OCTypography.proseLineSpacing)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    case .image(let img):
                        standaloneImageView(img)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func splitParagraphRuns(
        _ children: [any Markdown.Markup],
        textColor: Color,
        mathTokens: [String: String]
    ) -> [ParagraphRun] {
        var runs: [ParagraphRun] = []
        var buffer: [any Markdown.Markup] = []

        func flushBuffer() {
            guard !buffer.isEmpty else { return }
            let attr = InlineAttributedBuilder.build(
                from: buffer,
                theme: theme,
                baseSize: bodyFontSize,
                baseWeight: .regular,
                baseColor: textColor,
                mathTokens: mathTokens
            )
            buffer.removeAll(keepingCapacity: true)
            let plain = String(attr.characters).trimmingCharacters(in: .whitespacesAndNewlines)
            if !plain.isEmpty {
                runs.append(.text(attr))
            }
        }

        for child in children {
            if let img = child as? Markdown.Image {
                flushBuffer()
                runs.append(.image(img))
            } else {
                buffer.append(child)
            }
        }
        flushBuffer()
        return runs
    }

    @ViewBuilder
    private func standaloneImageView(_ image: Markdown.Image) -> some View {
        let source = image.source?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let altText = image.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = altText.isEmpty ? (image.title ?? "图片") : altText
        let isLoadable: Bool = {
            if source.hasPrefix("/") && !source.hasPrefix("//") {
                return true
            }
            if let url = URL(string: source),
               let scheme = url.scheme?.lowercased(),
               scheme == "https" || scheme == "http" {
                return true
            }
            return false
        }()

        if isLoadable {
            AuthenticatedImageView(
                urlString: source,
                loader: imageLoader,
                maxHeight: 300,
                fileId: extractFileId(from: source),
                serverBaseURL: serverBaseURL,
                title: label,
                onTapImage: onPreviewImage
            )
        } else {
            imageFallbackChip(label: label, url: URL(string: source))
        }
    }

    private func extractFileId(from raw: String) -> String? {
        guard let range = raw.range(of: "/f/") else { return nil }
        let suffix = raw[range.upperBound...]
        let id = suffix.prefix { ch in
            ch.isLetter || ch.isNumber || ch == "_" || ch == "-"
        }
        return id.isEmpty ? nil : String(id)
    }

    private func imageFallbackChip(label: String, url: URL?) -> some View {
        HStack(spacing: OCSpacing.xs) {
            SwiftUI.Image(systemName: "photo")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(theme.textMuted)
            if let url, let scheme = url.scheme?.lowercased(), (scheme == "https" || scheme == "http") {
                SwiftUI.Link(label, destination: url)
                    .font(OCTypography.uiCaption)
                    .foregroundStyle(theme.link)
                    .lineLimit(1)
            } else {
                SwiftUI.Text(label)
                    .font(OCTypography.uiCaptionRegular)
                    .foregroundStyle(theme.textMuted)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, OCSpacing.md)
        .padding(.vertical, OCSpacing.sm)
        .ocTile(cornerRadius: OCRadius.chip)
    }

    private func blockQuoteView(_ quote: Markdown.BlockQuote, depth: Int, mathTokens: [String: String]) -> some View {
        let items = Array(quote.children)
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 2,
            bottomLeadingRadius: 2,
            bottomTrailingRadius: 12,
            topTrailingRadius: 12,
            style: .continuous
        )
        return HStack(alignment: .top, spacing: OCSpacing.md) {
            Capsule(style: .continuous)
                .fill(theme.accentPrimary.opacity(0.45))
                .frame(width: 2.5)

            VStack(alignment: .leading, spacing: OCSpacing.sm) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, child in
                    renderBlock(child, depth: depth + 1, textColor: theme.textSecondary, mathTokens: mathTokens)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, OCSpacing.sm)
        .padding(.trailing, OCSpacing.md)
        .background(theme.bgTile.opacity(0.65), in: shape)
    }

    private func unorderedListView(
        _ list: Markdown.UnorderedList,
        depth: Int,
        textColor: Color,
        mathTokens: [String: String]
    ) -> some View {
        let items = Array(list.listItems)
        return VStack(alignment: .leading, spacing: OCSpacing.xs + 2) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                listItemRow(item: item, orderedNumber: nil, depth: depth, textColor: textColor, mathTokens: mathTokens)
            }
        }
    }

    private func orderedListView(
        _ list: Markdown.OrderedList,
        depth: Int,
        textColor: Color,
        mathTokens: [String: String]
    ) -> some View {
        let items = Array(list.listItems)
        let start = Int(list.startIndex)
        return VStack(alignment: .leading, spacing: OCSpacing.xs + 2) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                listItemRow(item: item, orderedNumber: start + index, depth: depth, textColor: textColor, mathTokens: mathTokens)
            }
        }
    }

    private func listItemRow(
        item: Markdown.ListItem,
        orderedNumber: Int?,
        depth: Int,
        textColor: Color,
        mathTokens: [String: String]
    ) -> some View {
        let children = Array(item.children)
        return HStack(alignment: .top, spacing: OCSpacing.sm) {
            listMarker(checkbox: item.checkbox, orderedNumber: orderedNumber, depth: depth)
                .padding(.top, item.checkbox != nil ? 3 : 2)

            VStack(alignment: .leading, spacing: OCSpacing.xs) {
                ForEach(Array(children.enumerated()), id: \.offset) { _, child in
                    renderBlock(child, depth: depth + 1, textColor: textColor, mathTokens: mathTokens)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, depth == 0 ? 2 : 0)
    }

    @ViewBuilder
    private func listMarker(checkbox: Markdown.Checkbox?, orderedNumber: Int?, depth: Int) -> some View {
        if let checkbox {
            let checked = (checkbox == .checked)
            SwiftUI.Image(systemName: checked ? "checkmark.square.fill" : "square")
                .font(.system(size: max(14, bodyFontSize * 0.92), weight: .medium))
                .foregroundStyle(checked ? theme.accentPrimary : theme.textMuted)
                .frame(width: 20, alignment: .center)
        } else if let orderedNumber {
            SwiftUI.Text("\(orderedNumber).")
                .font(.system(size: max(13, bodyFontSize * 0.92), weight: .medium))
                .monospacedDigit()
                .foregroundStyle(theme.textMuted)
                .frame(minWidth: 20, alignment: .trailing)
        } else {
            Group {
                if depth % 2 == 0 {
                    Circle()
                        .fill(theme.textMuted)
                        .frame(width: 5, height: 5)
                } else {
                    Circle()
                        .strokeBorder(theme.textMuted, lineWidth: 1.2)
                        .frame(width: 5, height: 5)
                }
            }
            .frame(width: 14, height: bodyFontSize * 1.15, alignment: .center)
        }
    }

    private func tableView(_ table: Markdown.Table, mathTokens: [String: String]) -> some View {
        let headerCells = Array(table.head.cells)
        let bodyRows = Array(table.body.rows)
        let alignments = table.columnAlignments
        let shape = RoundedRectangle(cornerRadius: OCRadius.tile, style: .continuous)
        let cellSize = max(12.5, bodyFontSize * 0.875)

        return ScrollView(.horizontal, showsIndicators: true) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                if !headerCells.isEmpty {
                    GridRow {
                        ForEach(Array(headerCells.enumerated()), id: \.offset) { col, cell in
                            let align = columnAlignment(col < alignments.count ? alignments[col] : nil)
                            let attr = InlineAttributedBuilder.build(
                                from: Array(cell.children),
                                theme: theme,
                                baseSize: cellSize,
                                baseWeight: .semibold,
                                baseColor: theme.textPrimary,
                                mathTokens: mathTokens
                            )
                            SwiftUI.Text(attr)
                                .multilineTextAlignment(align.text)
                                .lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(minWidth: 64, maxWidth: 280, alignment: align.frame)
                                .padding(.horizontal, OCSpacing.md)
                                .padding(.vertical, OCSpacing.sm + 1)
                        }
                    }
                    .background(theme.bgTileInset.opacity(0.85))
                }

                ForEach(Array(bodyRows.enumerated()), id: \.offset) { rowIdx, row in
                    let cells = Array(row.cells)
                    Rectangle()
                        .fill(theme.divider)
                        .frame(height: OCMetrics.hairline)
                        .gridCellUnsizedAxes(.horizontal)

                    GridRow {
                        ForEach(Array(cells.enumerated()), id: \.offset) { col, cell in
                            let align = columnAlignment(col < alignments.count ? alignments[col] : nil)
                            let attr = InlineAttributedBuilder.build(
                                from: Array(cell.children),
                                theme: theme,
                                baseSize: cellSize,
                                baseWeight: .regular,
                                baseColor: theme.textPrimary,
                                mathTokens: mathTokens
                            )
                            SwiftUI.Text(attr)
                                .multilineTextAlignment(align.text)
                                .lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(minWidth: 64, maxWidth: 280, alignment: align.frame)
                                .padding(.horizontal, OCSpacing.md)
                                .padding(.vertical, OCSpacing.sm)
                        }
                    }
                    .background(rowIdx % 2 == 1 ? theme.bgTile.opacity(0.45) : Color.clear)
                }
            }
            .textSelection(.enabled)
        }
        .background(theme.codeBg, in: shape)
        .overlay {
            shape.strokeBorder(theme.divider, lineWidth: OCMetrics.hairline)
        }
        .clipShape(shape)
    }

    private func columnAlignment(_ alignment: Markdown.Table.ColumnAlignment?) -> (frame: Alignment, text: TextAlignment) {
        switch alignment {
        case .center: return (.center, .center)
        case .right: return (.trailing, .trailing)
        default: return (.leading, .leading)
        }
    }

    @ViewBuilder
    private func htmlBlockView(_ raw: String) -> some View {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if trimmed.isEmpty || (trimmed.hasPrefix("<!--") && trimmed.hasSuffix("-->")) {
            EmptyView()
        } else if lower == "<hr>" || lower == "<hr/>" || lower == "<hr />" {
            OCHairline()
                .padding(.vertical, OCSpacing.xs)
        } else if lower == "<br>" || lower == "<br/>" || lower == "<br />" {
            Spacer().frame(height: OCSpacing.xs)
        } else if (lower.hasPrefix("<svg") || (lower.hasPrefix("<?xml") && lower.contains("<svg")))
                    && lower.contains("</svg>") {
            SandboxedWebCard(
                kind: .svg,
                code: trimmed,
                title: nil,
                incomplete: false,
                onExpand: onExpandWidget.map { handler in { handler(.svg, trimmed, nil) } },
                onSendPrompt: onSendPrompt
            )
        } else if lower.hasPrefix("<!doctype html") || lower.hasPrefix("<html") {
            SandboxedWebCard(
                kind: .html,
                code: trimmed,
                title: nil,
                incomplete: false,
                onExpand: onExpandWidget.map { handler in { handler(.html, trimmed, nil) } },
                onSendPrompt: onSendPrompt
            )
        } else {
            let stripped = trimmed
                .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !stripped.isEmpty {
                SwiftUI.Text(stripped)
                    .font(.system(size: bodyFontSize))
                    .foregroundStyle(theme.textSecondary)
                    .lineSpacing(OCTypography.proseLineSpacing)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
    }
}

// MARK: - Pre-Parse Prose Protection (Inline LaTeX & CJK Bold Boundaries)

private enum ProsePreprocessor {
    static let tokenPrefix = "LCINLINEMATH"
    static let tokenSuffix = "END"

    static func prepare(_ source: String) -> (markdown: String, mathTokens: [String: String]) {
        let protected = MarkdownSegmenter.protectInlineMath(source)
        let normalized = MarkdownSegmenter.normalizeCJKBoldBoundaries(protected.protected)
        return (normalized, protected.tokens)
    }

    private static let commandSymbols: [String: String] = [
        "rightarrow": "→",
        "leftarrow": "←",
        "Rightarrow": "⇒",
        "Leftarrow": "⇐",
        "longrightarrow": "⟶",
        "longleftarrow": "⟵",
        "leftrightarrow": "↔",
        "Leftrightarrow": "⇔",
        "mapsto": "↦",
        "ldots": "…",
        "cdots": "⋯",
        "cdot": "·",
        "times": "×",
        "div": "÷",
        "approx": "≈",
        "equiv": "≡",
        "sim": "∼",
        "simeq": "≃",
        "propto": "∝",
        "infty": "∞",
        "partial": "∂",
        "nabla": "∇",
        "forall": "∀",
        "exists": "∃",
        "emptyset": "∅",
        "subset": "⊂",
        "subseteq": "⊆",
        "supset": "⊃",
        "supseteq": "⊇",
        "notin": "∉",
        "cup": "∪",
        "cap": "∩",
        "sum": "∑",
        "prod": "∏",
        "int": "∫",
        "Lambda": "Λ",
        "lambda": "λ",
        "Sigma": "Σ",
        "sigma": "σ",
        "Omega": "Ω",
        "omega": "ω",
        "Delta": "Δ",
        "delta": "δ",
        "alpha": "α",
        "theta": "θ",
        "Theta": "Θ",
        "gamma": "γ",
        "Gamma": "Γ",
        "beta": "β",
        "zeta": "ζ",
        "eta": "η",
        "epsilon": "ε",
        "varepsilon": "ε",
        "varphi": "φ",
        "iff": "⟺",
        "leq": "≤",
        "geq": "≥",
        "neq": "≠",
        "psi": "ψ",
        "Psi": "Ψ",
        "phi": "φ",
        "Phi": "Φ",
        "tau": "τ",
        "rho": "ρ",
        "kappa": "κ",
        "nu": "ν",
        "chi": "χ",
        "le": "≤",
        "ge": "≥",
        "ne": "≠",
        "pm": "±",
        "mp": "∓",
        "in": "∈",
        "to": "→",
        "pi": "π",
        "Pi": "Π",
        "Xi": "Ξ",
        "xi": "ξ",
        "mu": "μ",
        "Re": "Re",
        "Im": "Im",
    ]

    private static let blackboardSymbols: [String: String] = [
        "R": "ℝ",
        "C": "ℂ",
        "Z": "ℤ",
        "N": "ℕ",
        "Q": "ℚ",
        "H": "ℍ",
        "E": "𝔼",
        "P": "ℙ",
    ]

    /// Replaces common LaTeX control sequences using exact command-word boundaries
    /// so prefixes never collide (e.g. `\left` stays `\left`, not `≤ft`).
    static func prettifyInlineTeX(_ raw: String) -> String {
        guard raw.contains("\\") else { return raw }
        let scalars = Array(raw.unicodeScalars)
        let count = scalars.count
        var out = ""
        out.reserveCapacity(raw.count)
        var i = 0

        while i < count {
            if scalars[i] == "\\", i + 1 < count, isASCIILetter(scalars[i + 1]) {
                let start = i + 1
                var end = start
                while end < count && isASCIILetter(scalars[end]) {
                    end += 1
                }
                let cmd = String(String.UnicodeScalarView(scalars[start..<end]))

                if cmd == "mathbb", let (arg, nextIdx) = consumeSingleArg(scalars, from: end),
                   let mapped = blackboardSymbols[arg] {
                    out.append(mapped)
                    i = nextIdx
                    continue
                }
                if cmd == "operatorname", let (arg, nextIdx) = consumeBracedArg(scalars, from: end) {
                    out.append(arg)
                    i = nextIdx
                    continue
                }
                if cmd == "left" || cmd == "right" {
                    // Drop pure sizing prefixes before delimiters when followed by a delimiter scalar.
                    i = end
                    continue
                }
                if let mapped = commandSymbols[cmd] {
                    out.append(mapped)
                    i = end
                    continue
                }
                out.append(String(String.UnicodeScalarView(scalars[i..<end])))
                i = end
                continue
            }
            out.unicodeScalars.append(scalars[i])
            i += 1
        }
        return out
    }

    private static func isASCIILetter(_ s: UnicodeScalar) -> Bool {
        (s.value >= 65 && s.value <= 90) || (s.value >= 97 && s.value <= 122)
    }

    private static func consumeBracedArg(_ scalars: [UnicodeScalar], from index: Int) -> (String, Int)? {
        var i = index
        while i < scalars.count && scalars[i] == " " { i += 1 }
        guard i < scalars.count && scalars[i] == "{" else { return nil }
        let start = i + 1
        var end = start
        while end < scalars.count && scalars[end] != "}" && scalars[end] != "{" && scalars[end] != "\\" {
            end += 1
        }
        guard end < scalars.count && scalars[end] == "}" else { return nil }
        return (String(String.UnicodeScalarView(scalars[start..<end])), end + 1)
    }

    private static func consumeSingleArg(_ scalars: [UnicodeScalar], from index: Int) -> (String, Int)? {
        if let braced = consumeBracedArg(scalars, from: index) {
            return braced
        }
        var i = index
        while i < scalars.count && scalars[i] == " " { i += 1 }
        guard i < scalars.count && isASCIILetter(scalars[i]) else { return nil }
        return (String(scalars[i]), i + 1)
    }
}

// MARK: - Inline AttributedString Builder

private enum InlineAttributedBuilder {
    private struct InlineStyle {
        var size: CGFloat
        var weight: Font.Weight
        var isBold = false
        var isItalic = false
        var isStrikethrough = false
        var color: Color
        var linkURL: URL?

        func container() -> AttributeContainer {
            var c = AttributeContainer()
            let resolvedWeight: Font.Weight = isBold ? (weight == .regular ? .semibold : .bold) : weight
            var font = Font.system(size: size, weight: resolvedWeight)
            if isItalic { font = font.italic() }
            c.swiftUI.font = font
            c.swiftUI.foregroundColor = color
            if isStrikethrough {
                c.swiftUI.strikethroughStyle = .single
            }
            if let linkURL {
                c.link = linkURL
                c.swiftUI.underlineStyle = .single
            }
            return c
        }
    }

    static func build(
        from children: [any Markdown.Markup],
        theme: AppTheme,
        baseSize: CGFloat,
        baseWeight: Font.Weight,
        baseColor: Color,
        mathTokens: [String: String] = [:]
    ) -> AttributedString {
        var result = AttributedString()
        let style = InlineStyle(size: baseSize, weight: baseWeight, color: baseColor)
        for child in children {
            append(child, style: style, theme: theme, mathTokens: mathTokens, into: &result)
        }
        return result
    }

    private static func append(
        _ node: any Markdown.Markup,
        style: InlineStyle,
        theme: AppTheme,
        mathTokens: [String: String],
        into out: inout AttributedString
    ) {
        switch node {
        case let text as Markdown.Text:
            appendStyledText(text.string, style: style, theme: theme, mathTokens: mathTokens, into: &out)

        case let code as Markdown.InlineCode:
            var c = AttributeContainer()
            c.swiftUI.font = Font.system(size: max(11, style.size * 0.86), weight: .regular, design: .monospaced)
            c.swiftUI.foregroundColor = theme.inlineCodeText
            c.swiftUI.backgroundColor = theme.inlineCodeBg
            if style.isStrikethrough {
                c.swiftUI.strikethroughStyle = .single
            }
            out.append(AttributedString(code.code, attributes: c))

        case let strong as Markdown.Strong:
            var next = style
            next.isBold = true
            for child in strong.children { append(child, style: next, theme: theme, mathTokens: mathTokens, into: &out) }

        case let emphasis as Markdown.Emphasis:
            var next = style
            next.isItalic = true
            for child in emphasis.children { append(child, style: next, theme: theme, mathTokens: mathTokens, into: &out) }

        case let strike as Markdown.Strikethrough:
            var next = style
            next.isStrikethrough = true
            next.color = theme.textMuted
            for child in strike.children { append(child, style: next, theme: theme, mathTokens: mathTokens, into: &out) }

        case let link as Markdown.Link:
            var next = style
            next.color = theme.link
            if let dest = link.destination?.trimmingCharacters(in: .whitespacesAndNewlines),
               let url = URL(string: dest),
               let scheme = url.scheme?.lowercased(),
               ["http", "https", "mailto"].contains(scheme) {
                next.linkURL = url
            }
            if link.childCount == 0, let dest = link.destination {
                out.append(AttributedString(dest, attributes: next.container()))
            } else {
                for child in link.children { append(child, style: next, theme: theme, mathTokens: mathTokens, into: &out) }
            }

        case let image as Markdown.Image:
            let alt = image.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = alt.isEmpty ? "[图片]" : "[\(alt)]"
            var next = style
            next.color = theme.link
            if let src = image.source, let url = URL(string: src),
               let scheme = url.scheme?.lowercased(), (scheme == "http" || scheme == "https") {
                next.linkURL = url
            }
            out.append(AttributedString(label, attributes: next.container()))

        case is Markdown.SoftBreak:
            out.append(AttributedString("\n", attributes: style.container()))

        case is Markdown.LineBreak:
            out.append(AttributedString("\n", attributes: style.container()))

        case let inlineHTML as Markdown.InlineHTML:
            let lower = inlineHTML.rawHTML.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if lower == "<br>" || lower == "<br/>" || lower == "<br />" {
                out.append(AttributedString("\n", attributes: style.container()))
            }

        default:
            for child in node.children { append(child, style: style, theme: theme, mathTokens: mathTokens, into: &out) }
        }
    }

    /// Restores pre-protected `\(...\)` inline LaTeX tokens (`LCINLINEMATH<n>END`) with crisp italic serif typography,
    /// and strips any `MarkdownSegmenter.emphasisBoundarySentinel` spacing inserted for CJK/punctuation bold boundaries.
    private static func appendStyledText(
        _ rawString: String,
        style: InlineStyle,
        theme: AppTheme,
        mathTokens: [String: String],
        into out: inout AttributedString
    ) {
        let string = MarkdownSegmenter.stripEmphasisBoundarySentinels(rawString)
        guard !string.isEmpty else { return }

        let prefix = ProsePreprocessor.tokenPrefix
        let suffix = ProsePreprocessor.tokenSuffix
        guard !mathTokens.isEmpty, string.contains(prefix) else {
            out.append(AttributedString(string, attributes: style.container()))
            return
        }

        var cursor = string.startIndex
        while cursor < string.endIndex {
            guard let prefixRange = string.range(of: prefix, range: cursor..<string.endIndex) else {
                out.append(AttributedString(String(string[cursor...]), attributes: style.container()))
                break
            }

            if prefixRange.lowerBound > cursor {
                out.append(AttributedString(String(string[cursor..<prefixRange.lowerBound]), attributes: style.container()))
            }

            var digitEnd = prefixRange.upperBound
            while digitEnd < string.endIndex, string[digitEnd].isASCII, string[digitEnd].isNumber {
                digitEnd = string.index(after: digitEnd)
            }

            if digitEnd > prefixRange.upperBound,
               string[digitEnd...].hasPrefix(suffix),
               let afterClose = string.index(digitEnd, offsetBy: suffix.count, limitedBy: string.endIndex) {
                let token = String(string[prefixRange.lowerBound..<afterClose])
                if let expr = mathTokens[token] {
                    let display = ProsePreprocessor.prettifyInlineTeX(expr)
                    var mathAttrs = AttributeContainer()
                    mathAttrs.swiftUI.font = Font.system(size: style.size, weight: .regular, design: .serif).italic()
                    mathAttrs.swiftUI.foregroundColor = style.color
                    mathAttrs.swiftUI.backgroundColor = theme.inlineCodeBg.opacity(0.45)
                    out.append(AttributedString(" \(display) ", attributes: mathAttrs))
                    cursor = afterClose
                    continue
                }
            }

            out.append(AttributedString(prefix, attributes: style.container()))
            cursor = prefixRange.upperBound
        }
    }
}

#if DEBUG
enum MarkdownProseProbe {
    private struct StrongCollector: MarkupWalker {
        var strongs: [String] = []
        var plain: String = ""

        mutating func visitStrong(_ strong: Markdown.Strong) {
            var inner = ""
            collectPlain(strong, into: &inner)
            strongs.append(MarkdownSegmenter.stripEmphasisBoundarySentinels(inner))
            descendInto(strong)
        }

        mutating func visitText(_ text: Markdown.Text) {
            plain.append(MarkdownSegmenter.stripEmphasisBoundarySentinels(text.string))
        }

        mutating func visitInlineCode(_ inlineCode: Markdown.InlineCode) {
            plain.append(inlineCode.code)
        }

        private func collectPlain(_ node: any Markdown.Markup, into out: inout String) {
            if let t = node as? Markdown.Text {
                out.append(t.string)
            } else if let c = node as? Markdown.InlineCode {
                out.append(c.code)
            } else {
                for child in node.children {
                    collectPlain(child, into: &out)
                }
            }
        }
    }

    static func parseStrongTextsAndPlain(_ raw: String) -> (strongs: [String], plain: String) {
        let prepared = ProsePreprocessor.prepare(raw)
        let doc = Markdown.Document(parsing: prepared.markdown)
        var collector = StrongCollector()
        collector.visit(doc)
        return (collector.strongs, collector.plain)
    }
}
#endif
