import Foundation
import Markdown
import SwiftUI

/// Flat editorial Markdown renderer backed by `MarkdownSegmenter` + `swift-markdown` (`0.9.0`).
/// `import Markdown` is strictly isolated to this file and all AST/SwiftUI overlapping symbols are qualified.
struct MarkdownRenderer: View {
    @Environment(\.appTheme) private var theme
    @ScaledMetric(relativeTo: .body) private var scaledBodySize: CGFloat = 16

    let content: String
    var isStreaming: Bool = false
    var codeFontSize: CGFloat = 13.5
    var onExpandWidget: ((VisualWidgetKind, String, String?) -> Void)? = nil

    @State private var fallbackExpandedWidget: MarkdownExpandedWidgetPayload?

    init(
        content: String,
        isStreaming: Bool = false,
        codeFontSize: CGFloat = 13.5,
        onExpandWidget: ((VisualWidgetKind, String, String?) -> Void)? = nil
    ) {
        self.content = content
        self.isStreaming = isStreaming
        self.codeFontSize = codeFontSize
        self.onExpandWidget = onExpandWidget
    }

    private var bodyFontSize: CGFloat {
        min(28, max(13, scaledBodySize))
    }

    var body: some View {
        let segments = MarkdownSegmenter.split(content, isStreaming: isStreaming)

        VStack(alignment: .leading, spacing: OCSpacing.md) {
            ForEach(segments) { segment in
                segmentView(segment)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(item: $fallbackExpandedWidget) { payload in
            SandboxedWebExpandedSheet(kind: payload.kind, code: payload.code, title: payload.title)
                .environment(\.appTheme, theme)
        }
    }

    @ViewBuilder
    private func segmentView(_ segment: MarkdownSegment) -> some View {
        switch segment {
        case .markdown(_, let text):
            MarkdownDocumentView(
                source: text,
                theme: theme,
                bodyFontSize: bodyFontSize,
                codeFontSize: codeFontSize,
                onPreviewHTML: { html in
                    handleExpand(kind: .html, code: html, title: nil)
                }
            )

        case .codeBlock(_, let language, let code, _):
            CodeBlockView(
                language: language,
                code: code,
                fontSize: codeFontSize,
                onPreviewHTML: { raw in
                    let isSVG = language.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "svg"
                    handleExpand(kind: isSVG ? .svg : .html, code: raw, title: nil)
                }
            )

        case .widget(_, let kind, let code, let title, let incomplete):
            SandboxedWebCard(
                kind: kind,
                code: code,
                title: title,
                incomplete: incomplete || isStreaming,
                onExpand: {
                    handleExpand(kind: kind, code: code, title: title)
                }
            )
        }
    }

    private func handleExpand(kind: VisualWidgetKind, code: String, title: String?) {
        if let onExpandWidget {
            onExpandWidget(kind, code, title)
        } else {
            fallbackExpandedWidget = MarkdownExpandedWidgetPayload(kind: kind, code: code, title: title)
        }
    }
}

private struct MarkdownExpandedWidgetPayload: Identifiable {
    let id = UUID()
    let kind: VisualWidgetKind
    let code: String
    let title: String?
}

// MARK: - AST Block Rendering

private struct MarkdownDocumentView: View {
    let source: String
    let theme: AppTheme
    let bodyFontSize: CGFloat
    let codeFontSize: CGFloat
    let onPreviewHTML: (String) -> Void

    var body: some View {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let document = Markdown.Document(parsing: trimmed)
            let blocks = Array(document.children)
            VStack(alignment: .leading, spacing: OCSpacing.md) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, node in
                    renderBlock(node, depth: 0, textColor: theme.textPrimary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func renderBlock(_ node: any Markdown.Markup, depth: Int, textColor: Color) -> AnyView {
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
            return AnyView(headingView(heading, textColor: textColor))

        case let paragraph as Markdown.Paragraph:
            return AnyView(paragraphView(paragraph, textColor: textColor))

        case let codeBlock as Markdown.CodeBlock:
            let lang = codeBlock.language ?? ""
            return AnyView(
                CodeBlockView(
                    language: lang,
                    code: codeBlock.code,
                    fontSize: codeFontSize,
                    onPreviewHTML: onPreviewHTML
                )
            )

        case let quote as Markdown.BlockQuote:
            return AnyView(blockQuoteView(quote, depth: depth))

        case let unordered as Markdown.UnorderedList:
            return AnyView(unorderedListView(unordered, depth: depth, textColor: textColor))

        case let ordered as Markdown.OrderedList:
            return AnyView(orderedListView(ordered, depth: depth, textColor: textColor))

        case let table as Markdown.Table:
            return AnyView(tableView(table))

        case is Markdown.ThematicBreak:
            return AnyView(
                Rectangle()
                    .fill(theme.divider)
                    .frame(height: OCMetrics.hairline)
                    .padding(.vertical, OCSpacing.xs)
            )

        case let htmlBlock as Markdown.HTMLBlock:
            return AnyView(htmlBlockView(htmlBlock.rawHTML))

        default:
            let plain = InlineAttributedBuilder.build(
                from: node.children,
                theme: theme,
                baseSize: bodyFontSize,
                baseWeight: .regular,
                baseColor: textColor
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

    private func headingView(_ heading: Markdown.Heading, textColor: Color) -> some View {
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
            from: heading.children,
            theme: theme,
            baseSize: size,
            baseWeight: weight,
            baseColor: textColor
        )

        return SwiftUI.Text(attr)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, topPad)
            .textSelection(.enabled)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func paragraphView(_ paragraph: Markdown.Paragraph, textColor: Color) -> some View {
        let children = Array(paragraph.children)
        if children.count == 1, let image = children[0] as? Markdown.Image {
            standaloneImageView(image)
        } else {
            let attr = InlineAttributedBuilder.build(
                from: paragraph.children,
                theme: theme,
                baseSize: bodyFontSize,
                baseWeight: .regular,
                baseColor: textColor
            )
            SwiftUI.Text(attr)
                .lineSpacing(OCTypography.proseLineSpacing)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
    }

    @ViewBuilder
    private func standaloneImageView(_ image: Markdown.Image) -> some View {
        let source = image.source?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let altText = image.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = altText.isEmpty ? (image.title ?? "Image") : altText

        if let url = URL(string: source),
           let scheme = url.scheme?.lowercased(),
           (scheme == "https" || scheme == "http") {
            let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
            AsyncImage(url: url) { phase in
                switch phase {
                case .empty:
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(theme.bgTile)
                        .frame(maxWidth: .infinity)
                        .frame(height: 160)
                        .ocPulse(true)
                case .success(let swiftImage):
                    swiftImage
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 280)
                        .clipShape(shape)
                case .failure:
                    imageFallbackChip(label: label, url: url)
                @unknown default:
                    imageFallbackChip(label: label, url: url)
                }
            }
        } else {
            imageFallbackChip(label: label, url: URL(string: source))
        }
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

    private func blockQuoteView(_ quote: Markdown.BlockQuote, depth: Int) -> some View {
        let items = Array(quote.children)
        return HStack(alignment: .top, spacing: OCSpacing.md) {
            Capsule(style: .continuous)
                .fill(theme.accentPrimary.opacity(0.45))
                .frame(width: 2.5)

            VStack(alignment: .leading, spacing: OCSpacing.sm) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, child in
                    renderBlock(child, depth: depth + 1, textColor: theme.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 2)
    }

    private func unorderedListView(_ list: Markdown.UnorderedList, depth: Int, textColor: Color) -> some View {
        let items = Array(list.listItems)
        return VStack(alignment: .leading, spacing: OCSpacing.xs + 2) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                listItemRow(item: item, orderedNumber: nil, depth: depth, textColor: textColor)
            }
        }
    }

    private func orderedListView(_ list: Markdown.OrderedList, depth: Int, textColor: Color) -> some View {
        let items = Array(list.listItems)
        let start = Int(list.startIndex)
        return VStack(alignment: .leading, spacing: OCSpacing.xs + 2) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                listItemRow(item: item, orderedNumber: start + index, depth: depth, textColor: textColor)
            }
        }
    }

    private func listItemRow(item: Markdown.ListItem, orderedNumber: Int?, depth: Int, textColor: Color) -> some View {
        let children = Array(item.children)
        return HStack(alignment: .top, spacing: OCSpacing.sm) {
            listMarker(checkbox: item.checkbox, orderedNumber: orderedNumber, depth: depth)
                .padding(.top, item.checkbox != nil ? 3 : 2)

            VStack(alignment: .leading, spacing: OCSpacing.xs) {
                ForEach(Array(children.enumerated()), id: \.offset) { _, child in
                    renderBlock(child, depth: depth + 1, textColor: textColor)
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

    private func tableView(_ table: Markdown.Table) -> some View {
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
                                from: cell.children,
                                theme: theme,
                                baseSize: cellSize,
                                baseWeight: .semibold,
                                baseColor: theme.textPrimary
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
                                from: cell.children,
                                theme: theme,
                                baseSize: cellSize,
                                baseWeight: .regular,
                                baseColor: theme.textPrimary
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
        if trimmed.isEmpty || (trimmed.hasPrefix("<!--") && trimmed.hasSuffix("-->")) {
            EmptyView()
        } else if trimmed.lowercased() == "<hr>" || trimmed.lowercased() == "<hr/>" || trimmed.lowercased() == "<hr />" {
            Rectangle()
                .fill(theme.divider)
                .frame(height: OCMetrics.hairline)
                .padding(.vertical, OCSpacing.xs)
        } else if trimmed.lowercased() == "<br>" || trimmed.lowercased() == "<br/>" || trimmed.lowercased() == "<br />" {
            Spacer().frame(height: OCSpacing.xs)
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
        from children: Markdown.MarkupChildren,
        theme: AppTheme,
        baseSize: CGFloat,
        baseWeight: Font.Weight,
        baseColor: Color
    ) -> AttributedString {
        var result = AttributedString()
        let style = InlineStyle(size: baseSize, weight: baseWeight, color: baseColor)
        for child in children {
            append(child, style: style, theme: theme, into: &result)
        }
        return result
    }

    private static func append(
        _ node: any Markdown.Markup,
        style: InlineStyle,
        theme: AppTheme,
        into out: inout AttributedString
    ) {
        switch node {
        case let text as Markdown.Text:
            appendStyledText(text.string, style: style, theme: theme, into: &out)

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
            for child in strong.children { append(child, style: next, theme: theme, into: &out) }

        case let emphasis as Markdown.Emphasis:
            var next = style
            next.isItalic = true
            for child in emphasis.children { append(child, style: next, theme: theme, into: &out) }

        case let strike as Markdown.Strikethrough:
            var next = style
            next.isStrikethrough = true
            next.color = theme.textMuted
            for child in strike.children { append(child, style: next, theme: theme, into: &out) }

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
                for child in link.children { append(child, style: next, theme: theme, into: &out) }
            }

        case let image as Markdown.Image:
            let alt = image.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = alt.isEmpty ? "[image]" : "[\(alt)]"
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
            for child in node.children { append(child, style: style, theme: theme, into: &out) }
        }
    }

    /// Styles explicit `\(...\)` inline LaTeX spans with italic serif typography without touching currency `$`.
    private static func appendStyledText(
        _ string: String,
        style: InlineStyle,
        theme: AppTheme,
        into out: inout AttributedString
    ) {
        guard string.contains("\\(") && string.contains("\\)") else {
            out.append(AttributedString(string, attributes: style.container()))
            return
        }

        var cursor = string.startIndex
        while cursor < string.endIndex {
            guard let open = string.range(of: "\\(", range: cursor..<string.endIndex),
                  let close = string.range(of: "\\)", range: open.upperBound..<string.endIndex) else {
                out.append(AttributedString(String(string[cursor...]), attributes: style.container()))
                break
            }

            if open.lowerBound > cursor {
                out.append(AttributedString(String(string[cursor..<open.lowerBound]), attributes: style.container()))
            }

            let expr = String(string[open.upperBound..<close.lowerBound]).trimmingCharacters(in: .whitespaces)
            var mathAttrs = AttributeContainer()
            mathAttrs.swiftUI.font = Font.system(size: style.size, weight: .regular, design: .serif).italic()
            mathAttrs.swiftUI.foregroundColor = style.color
            mathAttrs.swiftUI.backgroundColor = theme.inlineCodeBg.opacity(0.45)
            out.append(AttributedString(expr.isEmpty ? "\\(\\)" : expr, attributes: mathAttrs))

            cursor = close.upperBound
        }
    }
}
