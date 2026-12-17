import SwiftUI
import UIKit

/// Unified git diff viewer with old/new line numbers, tinted add/remove rows, wrap, and copy.
struct DiffViewer: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let diffText: String
    var fontSize: CGFloat = 12.5
    var isFramed: Bool = true

    @State private var isWrapped = false
    @State private var copied = false
    @State private var viewportWidth: CGFloat = 0
    @State private var copyResetTask: Task<Void, Never>?

    init(diffText: String, fontSize: CGFloat = 12.5, isFramed: Bool = true) {
        self.diffText = diffText
        self.fontSize = fontSize
        self.isFramed = isFramed
    }

    var body: some View {
        let parsed = ParsedDiff.parse(diffText)
        let shape = RoundedRectangle(cornerRadius: isFramed ? OCRadius.tile : 0, style: .continuous)

        VStack(alignment: .leading, spacing: 0) {
            headerBar(additions: parsed.additions, deletions: parsed.deletions)

            OCHairline()

            if parsed.lines.isEmpty {
                Text("暂无可展示的 Diff 内容")
                    .font(OCTypography.uiCaptionRegular)
                    .foregroundStyle(theme.textMuted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, OCSpacing.xxl)
            } else {
                diffBody(parsed: parsed)
            }
        }
        .background(theme.codeBg, in: shape)
        .overlay {
            if isFramed {
                shape.strokeBorder(theme.divider, lineWidth: OCMetrics.hairline)
            }
        }
        .clipShape(shape)
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { viewportWidth = proxy.size.width }
                    .onChange(of: proxy.size.width) { _, width in viewportWidth = width }
            }
        }
        .onDisappear {
            copyResetTask?.cancel()
        }
    }

    private func headerBar(additions: Int, deletions: Int) -> some View {
        HStack(spacing: OCSpacing.sm) {
            Text("diff")
                .font(OCTypography.code(size: 11.5, weight: .medium))
                .foregroundStyle(theme.textMuted)

            if additions > 0 || deletions > 0 {
                Text("·")
                    .foregroundStyle(theme.textSeparator)

                HStack(spacing: OCSpacing.xs) {
                    Text("+\(additions)")
                        .foregroundStyle(theme.statusCompleted)
                    Text("-\(deletions)")
                        .foregroundStyle(theme.statusError)
                }
                .font(OCTypography.code(size: 11.5, weight: .medium))
                .monospacedDigit()
            }

            Spacer(minLength: OCSpacing.sm)

            Button {
                OCHaptics.selection()
                withAnimation(OCMotion.layout(reduceMotion: reduceMotion)) {
                    isWrapped.toggle()
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: isWrapped ? "text.alignleft" : "arrow.right.to.line.compact")
                        .font(.system(size: 11.5, weight: .medium))
                    Text("换行")
                        .font(OCTypography.uiMicroMedium)
                }
                .foregroundStyle(isWrapped ? theme.textPrimary : theme.textMuted)
                .padding(.horizontal, OCSpacing.xs)
                .frame(minHeight: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                copyDiff()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11.5, weight: .medium))
                    Text(copied ? "已复制" : "复制")
                        .font(OCTypography.uiMicroMedium)
                }
                .foregroundStyle(copied ? theme.statusCompleted : theme.textMuted)
                .padding(.horizontal, OCSpacing.xs)
                .frame(minHeight: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, OCSpacing.md)
        .frame(height: 36)
        .background(theme.bgTile.opacity(theme.isDark ? 0.65 : 0.72))
    }

    @ViewBuilder
    private func diffBody(parsed: ParsedDiff) -> some View {
        let gutterWidth = CGFloat(max(2, String(parsed.maxLineNumber).count)) * (fontSize * 0.62) + 8

        if isWrapped {
            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(parsed.lines) { line in
                        diffRow(line: line, gutterWidth: gutterWidth, wrapped: true)
                    }
                }
                .padding(.vertical, OCSpacing.xs)
            }
        } else {
            ScrollView([.vertical, .horizontal], showsIndicators: true) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(parsed.lines) { line in
                        diffRow(line: line, gutterWidth: gutterWidth, wrapped: false)
                    }
                }
                .frame(minWidth: max(0, viewportWidth), alignment: .leading)
                .padding(.vertical, OCSpacing.xs)
            }
        }
    }

    @ViewBuilder
    private func diffRow(line: DiffLine, gutterWidth: CGFloat, wrapped: Bool) -> some View {
        switch line.kind {
        case .fileHeader:
            Text(line.text)
                .font(OCTypography.code(size: max(11, fontSize - 1), weight: .semibold))
                .foregroundStyle(theme.syntaxType)
                .lineLimit(wrapped ? nil : 1)
                .fixedSize(horizontal: !wrapped, vertical: true)
                .padding(.horizontal, OCSpacing.md)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.bgTile.opacity(0.6))

        case .hunk:
            Text(line.text)
                .font(OCTypography.code(size: max(11, fontSize - 1), weight: .medium))
                .foregroundStyle(theme.statusRunning)
                .lineLimit(wrapped ? nil : 1)
                .fixedSize(horizontal: !wrapped, vertical: true)
                .padding(.horizontal, OCSpacing.md)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.statusRunningBg.opacity(0.55))

        case .added, .removed, .context, .noNewline:
            HStack(alignment: .top, spacing: 0) {
                Text(line.oldNumber.map(String.init) ?? "")
                    .frame(width: gutterWidth, alignment: .trailing)
                    .foregroundStyle(theme.textSeparator)

                Text(line.newNumber.map(String.init) ?? "")
                    .frame(width: gutterWidth, alignment: .trailing)
                    .foregroundStyle(theme.textSeparator)
                    .padding(.trailing, OCSpacing.sm)

                Text(line.marker)
                    .foregroundStyle(markerColor(for: line.kind))
                    .frame(width: fontSize * 0.85, alignment: .center)

                Text(line.body.isEmpty ? " " : line.body)
                    .foregroundStyle(line.kind == .noNewline ? theme.textMuted : theme.textPrimary)
                    .fixedSize(horizontal: !wrapped, vertical: true)
                    .frame(maxWidth: wrapped ? .infinity : nil, alignment: .leading)
                    .textSelection(.enabled)
            }
            .font(OCTypography.code(size: fontSize))
            .monospacedDigit()
            .padding(.horizontal, OCSpacing.xs)
            .padding(.vertical, 1.75)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(rowBackground(for: line.kind))
        }
    }

    private func markerColor(for kind: DiffLine.Kind) -> Color {
        switch kind {
        case .added: return theme.statusCompleted
        case .removed: return theme.statusError
        default: return theme.textSeparator
        }
    }

    private func rowBackground(for kind: DiffLine.Kind) -> Color {
        switch kind {
        case .added: return theme.diffAddedBg
        case .removed: return theme.diffRemovedBg
        default: return .clear
        }
    }

    private func copyDiff() {
        UIPasteboard.general.string = diffText
        OCHaptics.notification(.success)
        withAnimation(OCMotion.layout(reduceMotion: reduceMotion)) {
            copied = true
        }
        copyResetTask?.cancel()
        copyResetTask = Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(OCMotion.layout(reduceMotion: reduceMotion)) {
                    copied = false
                }
            }
        }
    }
}

// MARK: - Unified Diff Parser

private struct DiffLine: Identifiable {
    enum Kind {
        case fileHeader, hunk, added, removed, context, noNewline
    }

    let id: Int
    let kind: Kind
    let oldNumber: Int?
    let newNumber: Int?
    let marker: String
    let body: String
    let text: String
}

private struct ParsedDiff {
    let lines: [DiffLine]
    let additions: Int
    let deletions: Int
    let maxLineNumber: Int

    static func parse(_ raw: String) -> ParsedDiff {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        guard !normalized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return ParsedDiff(lines: [], additions: 0, deletions: 0, maxLineNumber: 1)
        }

        let rawLines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var result: [DiffLine] = []
        result.reserveCapacity(rawLines.count)

        var oldLine = 0
        var newLine = 0
        var additions = 0
        var deletions = 0
        var maxNum = 1

        for (index, line) in rawLines.enumerated() {
            if line.hasPrefix("diff ") || line.hasPrefix("index ") || line.hasPrefix("--- ") || line.hasPrefix("+++ ") || line.hasPrefix("new file") || line.hasPrefix("deleted file") || line.hasPrefix("rename ") {
                result.append(DiffLine(id: index, kind: .fileHeader, oldNumber: nil, newNumber: nil, marker: "", body: line, text: line))
            } else if line.hasPrefix("@@") {
                if let starts = parseHunkStarts(line) {
                    oldLine = starts.old
                    newLine = starts.new
                }
                result.append(DiffLine(id: index, kind: .hunk, oldNumber: nil, newNumber: nil, marker: "", body: line, text: line))
            } else if line.hasPrefix("+") {
                additions += 1
                let body = String(line.dropFirst())
                let num = newLine > 0 ? newLine : nil
                if newLine > 0 {
                    maxNum = max(maxNum, newLine)
                    newLine += 1
                }
                result.append(DiffLine(id: index, kind: .added, oldNumber: nil, newNumber: num, marker: "+", body: body, text: line))
            } else if line.hasPrefix("-") {
                deletions += 1
                let body = String(line.dropFirst())
                let num = oldLine > 0 ? oldLine : nil
                if oldLine > 0 {
                    maxNum = max(maxNum, oldLine)
                    oldLine += 1
                }
                result.append(DiffLine(id: index, kind: .removed, oldNumber: num, newNumber: nil, marker: "-", body: body, text: line))
            } else if line.hasPrefix("\\") {
                result.append(DiffLine(id: index, kind: .noNewline, oldNumber: nil, newNumber: nil, marker: " ", body: line, text: line))
            } else {
                if index == rawLines.count - 1 && line.isEmpty { continue }
                let body = line.hasPrefix(" ") ? String(line.dropFirst()) : line
                let oNum = oldLine > 0 ? oldLine : nil
                let nNum = newLine > 0 ? newLine : nil
                if oldLine > 0 {
                    maxNum = max(maxNum, oldLine)
                    oldLine += 1
                }
                if newLine > 0 {
                    maxNum = max(maxNum, newLine)
                    newLine += 1
                }
                result.append(DiffLine(id: index, kind: .context, oldNumber: oNum, newNumber: nNum, marker: " ", body: body, text: line))
            }
        }

        return ParsedDiff(lines: result, additions: additions, deletions: deletions, maxLineNumber: maxNum)
    }

    private static func parseHunkStarts(_ header: String) -> (old: Int, new: Int)? {
        // Format: @@ -12,7 +15,9 @@ optional heading
        guard let minusIdx = header.firstIndex(of: "-"),
              let plusIdx = header[minusIdx...].firstIndex(of: "+") else {
            return nil
        }
        let oldPart = header[header.index(after: minusIdx)..<plusIdx]
            .prefix { $0.isNumber }
        let newPart = header[header.index(after: plusIdx)...]
            .prefix { $0.isNumber }
        guard let oldVal = Int(oldPart), let newVal = Int(newPart) else { return nil }
        return (max(1, oldVal), max(1, newVal))
    }
}
