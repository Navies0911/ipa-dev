import SwiftUI
import UIKit

/// Framed code canvas with Vitesse syntax highlighting, line numbers, wrap toggle, and copy action.
struct CodeBlockView: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let language: String
    let code: String
    var fontSize: CGFloat = 13.5
    var onPreviewHTML: ((String) -> Void)? = nil

    @State private var isWrapped = false
    @State private var copied = false
    @State private var copyResetTask: Task<Void, Never>?

    init(
        language: String,
        code: String,
        fontSize: CGFloat = 13.5,
        onPreviewHTML: ((String) -> Void)? = nil
    ) {
        self.language = language
        self.code = code
        self.fontSize = fontSize
        self.onPreviewHTML = onPreviewHTML
    }

    private var normalizedCode: String {
        var text = code.replacingOccurrences(of: "\r\n", with: "\n")
        if text.hasSuffix("\n") {
            text.removeLast()
        }
        return text
    }

    private var normalizedLanguage: String {
        SyntaxHighlighter.displayLanguage(language)
    }

    private var canPreviewHTML: Bool {
        guard onPreviewHTML != nil else { return false }
        return ["html", "htm", "svg", "widget"].contains(normalizedLanguage)
    }

    private var lineCount: Int {
        guard !normalizedCode.isEmpty else { return 0 }
        return normalizedCode.reduce(1) { $0 + ($1 == "\n" ? 1 : 0) }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: OCRadius.tile, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            headerBar

            Rectangle()
                .fill(theme.divider)
                .frame(height: OCMetrics.hairline)

            codeBody
        }
        .background(theme.codeBg, in: shape)
        .overlay {
            shape.strokeBorder(theme.divider, lineWidth: OCMetrics.hairline)
        }
        .clipShape(shape)
        .onDisappear {
            copyResetTask?.cancel()
        }
    }

    private var headerBar: some View {
        HStack(spacing: OCSpacing.sm) {
            Text(normalizedLanguage)
                .font(OCTypography.code(size: 11.5, weight: .medium))
                .foregroundStyle(theme.textMuted)
                .lineLimit(1)

            if lineCount > 1 && !canPreviewHTML {
                Text("·")
                    .font(OCTypography.uiMicro)
                    .foregroundStyle(theme.textSeparator)

                Text("\(lineCount) 行")
                    .font(OCTypography.uiMicro)
                    .monospacedDigit()
                    .foregroundStyle(theme.textMuted)
                    .lineLimit(1)
            }

            Spacer(minLength: OCSpacing.sm)

            if canPreviewHTML, let onPreviewHTML {
                headerActionButton(
                    title: "预览",
                    systemImage: "play.rectangle",
                    tint: theme.textMuted
                ) {
                    OCHaptics.selection()
                    onPreviewHTML(code)
                }
            }

            headerActionButton(
                title: "换行",
                systemImage: isWrapped ? "text.alignleft" : "arrow.right.to.line.compact",
                tint: isWrapped ? theme.textPrimary : theme.textMuted
            ) {
                OCHaptics.selection()
                withAnimation(OCMotion.layout(reduceMotion: reduceMotion)) {
                    isWrapped.toggle()
                }
            }
            .accessibilityAddTraits(isWrapped ? [.isSelected] : [])

            headerActionButton(
                title: copied ? "已复制" : "复制",
                systemImage: copied ? "checkmark" : "doc.on.doc",
                tint: copied ? theme.statusCompleted : theme.textMuted
            ) {
                copyCode()
            }
        }
        .padding(.horizontal, OCSpacing.md)
        .frame(height: 36)
        .background(theme.bgTile.opacity(theme.isDark ? 0.65 : 0.72))
    }

    private func headerActionButton(
        title: String,
        systemImage: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 11.5, weight: .medium))
                Text(title)
                    .font(OCTypography.uiMicroMedium)
                    .lineLimit(1)
            }
            .foregroundStyle(tint)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, OCSpacing.xs)
            .frame(minHeight: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(OCTactileButtonStyle(pressedScale: 0.96, pressedOpacity: 0.78))
    }

    @ViewBuilder
    private var codeBody: some View {
        let display = normalizedCode
        let highlighted = CodeHighlightCache.shared.highlight(
            code: display,
            language: normalizedLanguage,
            theme: theme,
            fontSize: fontSize
        )

        if isWrapped {
            Text(highlighted)
                .lineSpacing(OCTypography.codeLineSpacing)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, OCSpacing.md)
                .padding(.vertical, OCSpacing.md)
                .textSelection(.enabled)
        } else {
            ScrollView(.horizontal, showsIndicators: true) {
                HStack(alignment: .top, spacing: OCSpacing.md) {
                    if lineCount >= 4 {
                        lineNumbersColumn(count: lineCount)
                    }

                    Text(highlighted)
                        .lineSpacing(OCTypography.codeLineSpacing)
                        .fixedSize(horizontal: true, vertical: true)
                        .textSelection(.enabled)
                }
                .padding(.horizontal, OCSpacing.md)
                .padding(.vertical, OCSpacing.md)
            }
        }
    }

    private func lineNumbersColumn(count: Int) -> some View {
        let numbers = (1...count).map(String.init).joined(separator: "\n")
        return Text(numbers)
            .font(OCTypography.code(size: fontSize))
            .monospacedDigit()
            .lineSpacing(OCTypography.codeLineSpacing)
            .multilineTextAlignment(.trailing)
            .foregroundStyle(theme.textSeparator)
            .fixedSize(horizontal: true, vertical: true)
            .accessibilityHidden(true)
    }

    private func copyCode() {
        UIPasteboard.general.string = code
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

private final class CodeHighlightCache: @unchecked Sendable {
    static let shared = CodeHighlightCache()
    private let lock = NSLock()
    private var storage: [String: AttributedString] = [:]
    private var order: [String] = []
    private let limit = 80

    func highlight(code: String, language: String, theme: AppTheme, fontSize: CGFloat) -> AttributedString {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in code.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x100000001b3
        }
        let key = "\(language)|\(theme.preset.rawValue)|\(theme.isDark ? 1 : 0)|\(Int((fontSize * 10).rounded()))|\(code.utf8.count)|\(String(hash, radix: 16))"

        lock.lock()
        if let cached = storage[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let rendered = SyntaxHighlighter.highlight(
            code: code,
            language: language,
            theme: theme,
            fontSize: fontSize
        )

        lock.lock()
        if storage[key] == nil {
            order.append(key)
            if order.count > limit {
                let evicted = order.removeFirst()
                storage.removeValue(forKey: evicted)
            }
        }
        storage[key] = rendered
        lock.unlock()
        return rendered
    }
}
