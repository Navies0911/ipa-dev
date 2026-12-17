import SwiftUI
import UIKit

/// Scrollable ANSI SGR terminal output viewer with auto-follow, pinch-to-zoom, and text selection.
struct ANSITerminalView: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let text: String
    var fontSize: CGFloat = 12.5
    @Binding var autoFollow: Bool
    var isFramed: Bool = true

    @State private var zoomScale: CGFloat = 1.0
    @GestureState private var pinchDelta: CGFloat = 1.0
    @State private var isWrapped = true
    @State private var copied = false
    @State private var copyResetTask: Task<Void, Never>?

    private static let maxRenderedBytes = 200_000
    private let bottomAnchorID = "ansi-terminal-bottom-anchor"

    init(text: String, fontSize: CGFloat = 12.5, autoFollow: Binding<Bool>, isFramed: Bool = true) {
        self.text = text
        self.fontSize = fontSize
        self._autoFollow = autoFollow
        self.isFramed = isFramed
    }

    private var effectiveFontSize: CGFloat {
        min(20, max(10, fontSize * zoomScale * pinchDelta))
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: isFramed ? OCRadius.tile : 0, style: .continuous)
        let prepared = prepareDisplayText(text)
        let rendered = ANSIParser.parse(prepared.body, theme: theme, fontSize: effectiveFontSize)

        ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: OCSpacing.xs) {
                        if prepared.wasTruncated {
                            Text("已裁剪较早输出以保持滚动流畅。")
                                .font(OCTypography.uiMicro)
                                .foregroundStyle(theme.textMuted)
                                .padding(.bottom, OCSpacing.xs)
                        }

                        if text.isEmpty {
                            Text("等待输出…")
                                .font(OCTypography.code(size: effectiveFontSize))
                                .foregroundStyle(theme.textMuted)
                        } else if isWrapped {
                            Text(rendered)
                                .lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        } else {
                            ScrollView(.horizontal, showsIndicators: true) {
                                Text(rendered)
                                    .lineSpacing(3)
                                    .fixedSize(horizontal: true, vertical: true)
                                    .textSelection(.enabled)
                            }
                        }

                        Color.clear
                            .frame(height: 1)
                            .id(bottomAnchorID)
                    }
                    .padding(OCSpacing.md)
                    .padding(.top, 28)
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 12)
                        .onChanged { value in
                            // Pulling downward reveals older lines above -> pause auto-follow.
                            if value.translation.height > 18 && autoFollow {
                                autoFollow = false
                            }
                        }
                )
                .gesture(
                    MagnifyGesture()
                        .updating($pinchDelta) { value, state, _ in
                            state = value.magnification
                        }
                        .onEnded { value in
                            let next = fontSize * zoomScale * value.magnification
                            zoomScale = min(20, max(10, next)) / max(1, fontSize)
                        }
                )
                .onChange(of: text.utf8.count) { _, _ in
                    if autoFollow {
                        scrollToBottom(proxy: proxy, animated: false)
                    }
                }
                .onChange(of: autoFollow) { _, shouldFollow in
                    if shouldFollow {
                        scrollToBottom(proxy: proxy, animated: !reduceMotion)
                    }
                }
                .onAppear {
                    if autoFollow && !text.isEmpty {
                        scrollToBottom(proxy: proxy, animated: false)
                    }
                }

                if !autoFollow {
                    followButton(proxy: proxy)
                        .padding(OCSpacing.md)
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                }
            }
            .overlay(alignment: .topLeading) {
                cornerControls
                    .padding(OCSpacing.sm)
            }
        }
        .background(theme.codeBg, in: shape)
        .overlay {
            if isFramed {
                shape.strokeBorder(theme.divider, lineWidth: OCMetrics.hairline)
            }
        }
        .clipShape(shape)
        .onDisappear {
            copyResetTask?.cancel()
        }
    }

    private var cornerControls: some View {
        HStack(spacing: OCSpacing.xxs) {
            Button {
                OCHaptics.selection()
                isWrapped.toggle()
            } label: {
                Image(systemName: isWrapped ? "text.alignleft" : "arrow.right.to.line.compact")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(isWrapped ? theme.textPrimary : theme.textMuted)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isWrapped ? "关闭自动换行" : "开启自动换行")

            Button {
                UIPasteboard.general.string = ANSIParser.stripCodes(text)
                OCHaptics.notification(.success)
                copied = true
                copyResetTask?.cancel()
                copyResetTask = Task {
                    try? await Task.sleep(nanoseconds: 1_600_000_000)
                    guard !Task.isCancelled else { return }
                    await MainActor.run { copied = false }
                }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(copied ? theme.statusCompleted : theme.textMuted)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("复制终端输出")
        }
        .padding(.horizontal, 4)
        .background(theme.bgTile.opacity(0.9), in: Capsule())
    }

    private func followButton(proxy: ScrollViewProxy) -> some View {
        Button {
            OCHaptics.selection()
            autoFollow = true
            scrollToBottom(proxy: proxy, animated: !reduceMotion)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.down")
                    .font(.system(size: 11, weight: .semibold))
                Text("跟随底部")
                    .font(OCTypography.uiMicroMedium)
            }
            .foregroundStyle(theme.textPrimary)
            .padding(.horizontal, OCSpacing.md)
            .frame(height: 32)
            .ocSurfaceFloating(cornerRadius: 16)
        }
        .buttonStyle(.plain)
    }

    private func scrollToBottom(proxy: ScrollViewProxy, animated: Bool) {
        if animated {
            withAnimation(OCMotion.layout) {
                proxy.scrollTo(bottomAnchorID, anchor: .bottom)
            }
        } else {
            proxy.scrollTo(bottomAnchorID, anchor: .bottom)
        }
    }

    private func prepareDisplayText(_ raw: String) -> (body: String, wasTruncated: Bool) {
        let utf8 = raw.utf8
        guard utf8.count > Self.maxRenderedBytes else { return (raw, false) }
        let start = utf8.index(utf8.endIndex, offsetBy: -Self.maxRenderedBytes)
        let suffix = String(decoding: utf8[start...], as: UTF8.self)
        if let newline = suffix.firstIndex(of: "\n") {
            return (String(suffix[suffix.index(after: newline)...]), true)
        }
        return (suffix, true)
    }
}

// MARK: - ANSI SGR Parser

private enum ANSIParser {
    private struct Style: Equatable {
        var fg: Color?
        var bg: Color?
        var bold = false
        var dim = false
        var italic = false
        var underline = false
        var inverse = false

        func attributes(theme: AppTheme, fontSize: CGFloat) -> AttributeContainer {
            var c = AttributeContainer()
            var font = Font.system(size: fontSize, weight: bold ? .semibold : .regular, design: .monospaced)
            if italic { font = font.italic() }
            c.swiftUI.font = font

            let baseFg = fg ?? theme.textPrimary
            let baseBg = bg ?? theme.codeBg
            var resolvedFg = inverse ? baseBg : baseFg
            if dim { resolvedFg = resolvedFg.opacity(0.65) }
            c.swiftUI.foregroundColor = resolvedFg

            if inverse || bg != nil {
                c.swiftUI.backgroundColor = inverse ? baseFg : bg
            }
            if underline {
                c.swiftUI.underlineStyle = .single
            }
            return c
        }
    }

    static func parse(_ raw: String, theme: AppTheme, fontSize: CGFloat) -> AttributedString {
        guard !raw.isEmpty else { return AttributedString() }
        let scalars = Array(normalizeCarriageReturns(raw).unicodeScalars)
        var output = AttributedString()
        var style = Style()
        var i = 0
        var runStart = 0
        let n = scalars.count

        func flush(upTo end: Int) {
            guard end > runStart else { return }
            let chunk = String(String.UnicodeScalarView(scalars[runStart..<end]))
            output.append(AttributedString(chunk, attributes: style.attributes(theme: theme, fontSize: fontSize)))
        }

        while i < n {
            if scalars[i].value == 0x1B && i + 1 < n {
                let next = scalars[i + 1].value
                if next == 0x5B { // CSI: ESC [
                    flush(upTo: i)
                    var j = i + 2
                    while j < n && !(scalars[j].value >= 0x40 && scalars[j].value <= 0x7E) {
                        j += 1
                    }
                    if j < n {
                        let finalByte = scalars[j].value
                        if finalByte == 0x6D { // 'm' SGR
                            let paramsStr = String(String.UnicodeScalarView(scalars[(i + 2)..<j]))
                            applySGR(paramsStr, to: &style, isDark: theme.isDark)
                        }
                        i = j + 1
                    } else {
                        i = n
                    }
                    runStart = i
                    continue
                } else if next == 0x5D { // OSC: ESC ] ... BEL or ST
                    flush(upTo: i)
                    var j = i + 2
                    while j < n {
                        if scalars[j].value == 0x07 {
                            j += 1
                            break
                        }
                        if scalars[j].value == 0x1B && j + 1 < n && scalars[j + 1].value == 0x5C {
                            j += 2
                            break
                        }
                        j += 1
                    }
                    i = j
                    runStart = i
                    continue
                }
            }
            i += 1
        }

        flush(upTo: n)
        return output
    }

    static func stripCodes(_ raw: String) -> String {
        let scalars = Array(raw.replacingOccurrences(of: "\r\n", with: "\n").unicodeScalars)
        var out = String.UnicodeScalarView()
        var i = 0
        while i < scalars.count {
            if scalars[i].value == 0x1B && i + 1 < scalars.count {
                if scalars[i + 1].value == 0x5B {
                    var j = i + 2
                    while j < scalars.count && !(scalars[j].value >= 0x40 && scalars[j].value <= 0x7E) { j += 1 }
                    i = min(scalars.count, j + 1)
                    continue
                } else if scalars[i + 1].value == 0x5D {
                    var j = i + 2
                    while j < scalars.count {
                        if scalars[j].value == 0x07 { j += 1; break }
                        if scalars[j].value == 0x1B && j + 1 < scalars.count && scalars[j + 1].value == 0x5C { j += 2; break }
                        j += 1
                    }
                    i = j
                    continue
                }
            }
            out.append(scalars[i])
            i += 1
        }
        return String(out)
    }

    private static func normalizeCarriageReturns(_ raw: String) -> String {
        let lf = raw.replacingOccurrences(of: "\r\n", with: "\n")
        guard lf.contains("\r") else { return lf }
        return lf
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> Substring in
                var trimmed = line
                while trimmed.last == "\r" { trimmed = trimmed.dropLast() }
                guard let lastCR = trimmed.lastIndex(of: "\r") else { return trimmed }
                return trimmed[trimmed.index(after: lastCR)...]
            }
            .joined(separator: "\n")
    }

    private static func applySGR(_ paramString: String, to style: inout Style, isDark: Bool) {
        if paramString.isEmpty {
            style = Style()
            return
        }
        let codes = paramString.split(separator: ";", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
        var idx = 0
        while idx < codes.count {
            let code = codes[idx]
            switch code {
            case 0: style = Style()
            case 1: style.bold = true
            case 2: style.dim = true
            case 3: style.italic = true
            case 4: style.underline = true
            case 7: style.inverse = true
            case 21, 22: style.bold = false; style.dim = false
            case 23: style.italic = false
            case 24: style.underline = false
            case 27: style.inverse = false
            case 30...37: style.fg = standardColor(code - 30, bright: false, isDark: isDark)
            case 39: style.fg = nil
            case 40...47: style.bg = standardColor(code - 40, bright: false, isDark: isDark)
            case 49: style.bg = nil
            case 90...97: style.fg = standardColor(code - 90, bright: true, isDark: isDark)
            case 100...107: style.bg = standardColor(code - 100, bright: true, isDark: isDark)
            case 38, 48:
                let isForeground = (code == 38)
                if idx + 2 < codes.count && codes[idx + 1] == 5 {
                    let color = xterm256Color(codes[idx + 2], isDark: isDark)
                    if isForeground { style.fg = color } else { style.bg = color }
                    idx += 2
                } else if idx + 4 < codes.count && codes[idx + 1] == 2 {
                    let r = Double(min(255, max(0, codes[idx + 2]))) / 255.0
                    let g = Double(min(255, max(0, codes[idx + 3]))) / 255.0
                    let b = Double(min(255, max(0, codes[idx + 4]))) / 255.0
                    let color = Color(.sRGB, red: r, green: g, blue: b, opacity: 1)
                    if isForeground { style.fg = color } else { style.bg = color }
                    idx += 4
                }
            default:
                break
            }
            idx += 1
        }
    }

    private static func standardColor(_ index: Int, bright: Bool, isDark: Bool) -> Color {
        let darkNormal = ["#2B2A27", "#D95F59", "#6FAF54", "#C99332", "#4E95D9", "#A878C9", "#46A6A6", "#CFCBC0"]
        let darkBright = ["#7A766D", "#EC827C", "#8EC973", "#E0B25A", "#78B7F0", "#C59BE0", "#6BC2C2", "#F2EFE7"]
        let lightNormal = ["#262521", "#B7433D", "#3D732E", "#8A6212", "#2664AD", "#7C4BA3", "#1E6F78", "#6B685F"]
        let lightBright = ["#5A5850", "#CF5952", "#518E3E", "#A6771C", "#3A7EC9", "#9663BD", "#2B8894", "#918D82"]

        let palette: [String]
        switch (isDark, bright) {
        case (true, false): palette = darkNormal
        case (true, true): palette = darkBright
        case (false, false): palette = lightNormal
        case (false, true): palette = lightBright
        }
        return Color(hex: palette[max(0, min(7, index))])
    }

    private static func xterm256Color(_ index: Int, isDark: Bool) -> Color {
        let n = max(0, min(255, index))
        if n < 8 { return standardColor(n, bright: false, isDark: isDark) }
        if n < 16 { return standardColor(n - 8, bright: true, isDark: isDark) }
        if n < 232 {
            let v = n - 16
            let r = v / 36
            let g = (v % 36) / 6
            let b = v % 6
            let levels: [Double] = [0, 95, 135, 175, 215, 255]
            return Color(.sRGB, red: levels[r] / 255, green: levels[g] / 255, blue: levels[b] / 255, opacity: 1)
        }
        let gray = Double(8 + (n - 232) * 10) / 255.0
        return Color(.sRGB, red: gray, green: gray, blue: gray, opacity: 1)
    }
}
