import Foundation
import SwiftUI
import UIKit
import WebKit

/// Lazy, sandboxed `WKWebView` card for completed LaTeX, Mermaid diagrams, and HTML/SVG artifacts.
/// - Never creates a `WKWebView` while `incomplete == true` (during streaming).
/// - Defers loading until `bounds.width > 10` so responsive scripts never measure `frame == .zero`.
/// - Injects the full web-compatible CSS variable & `@layer lotus-base` palette at `<head>` open.
/// - Uses offline-bundled `WebAssets` (KaTeX + fonts + Mermaid) when present; falls back cleanly to source view.
/// - Enforces non-persistent storage, blocks top-level navigation, and checks `message.frameInfo.isMainFrame`.
struct SandboxedWebCard: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let kind: VisualWidgetKind
    let code: String
    let title: String?
    let incomplete: Bool
    var onExpand: (() -> Void)? = nil
    var onSendPrompt: ((String) -> Void)? = nil

    @State private var measuredHeight: CGFloat?
    @State private var hasHorizontalOverflow = false
    @State private var widthBucket: Int = 0
    @State private var renderError: String?
    @State private var showSource = false
    @State private var reloadNonce = 0
    @State private var pendingPrompt: String?
    @State private var copied = false
    @State private var copyResetTask: Task<Void, Never>?

    init(
        kind: VisualWidgetKind,
        code: String,
        title: String? = nil,
        incomplete: Bool = false,
        onExpand: (() -> Void)? = nil,
        onSendPrompt: ((String) -> Void)? = nil
    ) {
        self.kind = kind
        self.code = code
        self.title = title
        self.incomplete = incomplete
        self.onExpand = onExpand
        self.onSendPrompt = onSendPrompt
    }

    private var availability: WebAssetsAvailability {
        WebAssetsHost.shared.availability
    }

    private var missingOfflineAsset: Bool {
        switch kind {
        case .math: return !availability.hasKaTeX
        case .mermaid: return !availability.hasMermaid
        case .html, .svg: return false
        }
    }

    private var shouldRenderWebView: Bool {
        !incomplete && !showSource && !missingOfflineAsset && renderError == nil
    }

    private var heightCacheKey: String {
        let base = "\(kind.rawValue)|\(WebAssetsHost.fnv1a64(code))|w\(widthBucket)"
        if kind == .math || kind == .mermaid {
            return "\(base)|d\(theme.isDark ? 1 : 0)"
        }
        return base
    }

    private var defaultHeight: CGFloat {
        switch kind {
        case .math: return 64
        case .mermaid: return 220
        case .svg: return 200
        case .html: return 260
        }
    }

    private var maxInlineHeight: CGFloat {
        switch kind {
        case .math: return 360
        case .mermaid: return 640
        case .svg: return 560
        case .html: return 1200
        }
    }

    private var resolvedHeight: CGFloat {
        let raw = measuredHeight ?? WebCardHeightCache.shared.get(heightCacheKey) ?? defaultHeight
        let minH: CGFloat = (kind == .math) ? 44 : 80
        return min(maxInlineHeight, max(minH, raw))
    }

    private var displayTitle: String {
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return title.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        switch kind {
        case .math: return "数学公式"
        case .mermaid: return "Mermaid 图表"
        case .svg: return "SVG 图形"
        case .html: return "交互预览"
        }
    }

    private var kindIcon: String {
        switch kind {
        case .math: return "function"
        case .mermaid: return "point.3.connected.trianglepath.dotted"
        case .svg: return "wand.and.stars"
        case .html: return "sparkles.rectangle.stack"
        }
    }

    private var sourceLanguage: String {
        switch kind {
        case .math: return "latex"
        case .mermaid: return "mermaid"
        case .svg: return "svg"
        case .html: return "html"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: OCSpacing.xs) {
            if incomplete {
                streamingPlaceholder
            } else if kind == .math && !showSource && !missingOfflineAsset && renderError == nil {
                compactMathCard
            } else {
                framedArtifactCard
            }

            if let prompt = pendingPrompt, onSendPrompt != nil {
                WidgetPromptConfirmBanner(
                    prompt: prompt,
                    onCancel: {
                        withAnimation(OCMotion.layout(reduceMotion: reduceMotion)) {
                            pendingPrompt = nil
                        }
                    },
                    onConfirm: {
                        let text = prompt
                        pendingPrompt = nil
                        onSendPrompt?(text)
                    }
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .onChange(of: code) { _, _ in
            renderError = nil
            pendingPrompt = nil
            hasHorizontalOverflow = false
            measuredHeight = WebCardHeightCache.shared.get(heightCacheKey)
        }
        .onChange(of: widthBucket) { _, _ in
            measuredHeight = WebCardHeightCache.shared.get(heightCacheKey)
        }
        .onDisappear {
            copyResetTask?.cancel()
        }
    }

    private var streamingPlaceholder: some View {
        HStack(spacing: OCSpacing.sm) {
            Image(systemName: kindIcon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(theme.statusRunning)

            VStack(alignment: .leading, spacing: 2) {
                Text(displayTitle)
                    .font(OCTypography.uiCaption)
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)

                Text(streamingSubtitle)
                    .font(OCTypography.uiMicro)
                    .foregroundStyle(theme.textMuted)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, OCSpacing.md)
        .padding(.vertical, OCSpacing.md)
        .ocTile(cornerRadius: OCRadius.tile)
        .ocPulse(true)
    }

    private var streamingSubtitle: String {
        switch kind {
        case .math: return "正在排版公式…"
        case .mermaid: return "正在渲染图表…"
        case .svg: return "正在绘制 SVG…"
        case .html: return "正在构建预览…"
        }
    }

    private var compactMathCard: some View {
        let shape = RoundedRectangle(cornerRadius: OCRadius.tile, style: .continuous)
        return ZStack(alignment: .topTrailing) {
            SandboxedWebViewRepresentable(
                kind: .math,
                code: code,
                theme: theme,
                allowVerticalScroll: false,
                hasHorizontalOverflow: hasHorizontalOverflow,
                isExpanded: false,
                reloadNonce: reloadNonce,
                onHeightChange: { height, overflow in
                    WebCardHeightCache.shared.set(height, for: heightCacheKey)
                    measuredHeight = height
                    hasHorizontalOverflow = overflow
                },
                onWidthBucketChange: { bucket in
                    if bucket > 0 && bucket != widthBucket {
                        widthBucket = bucket
                    }
                },
                onError: { message in
                    renderError = message
                },
                onPromptRequest: nil
            )
            .frame(maxWidth: .infinity)
            .frame(height: resolvedHeight)

            HStack(spacing: 2) {
                miniIconButton(
                    systemImage: copied ? "checkmark" : "doc.on.doc",
                    label: "复制 LaTeX",
                    tint: copied ? theme.statusCompleted : theme.textMuted
                ) {
                    copySource()
                }
                if let onExpand {
                    miniIconButton(systemImage: "arrow.up.left.and.arrow.down.right", label: "放大查看公式") {
                        OCHaptics.selection()
                        onExpand()
                    }
                }
            }
            .padding(6)
        }
        .background(theme.codeBg, in: shape)
        .overlay {
            shape.strokeBorder(theme.divider.opacity(0.8), lineWidth: OCMetrics.hairline)
        }
        .clipShape(shape)
    }

    private var framedArtifactCard: some View {
        let shape = RoundedRectangle(cornerRadius: OCRadius.tile, style: .continuous)
        let cardSurface: Color = (kind == .html && shouldRenderWebView) ? theme.bgCanvas : theme.codeBg
        return VStack(alignment: .leading, spacing: 0) {
            cardHeader

            OCHairline()

            if shouldRenderWebView {
                SandboxedWebViewRepresentable(
                    kind: kind,
                    code: code,
                    theme: theme,
                    allowVerticalScroll: false,
                    hasHorizontalOverflow: hasHorizontalOverflow,
                    isExpanded: false,
                    reloadNonce: reloadNonce,
                    onHeightChange: { height, overflow in
                        WebCardHeightCache.shared.set(height, for: heightCacheKey)
                        measuredHeight = height
                        hasHorizontalOverflow = overflow
                    },
                    onWidthBucketChange: { bucket in
                        if bucket > 0 && bucket != widthBucket {
                            widthBucket = bucket
                        }
                    },
                    onError: { message in
                        renderError = message
                    },
                    onPromptRequest: onSendPrompt == nil ? nil : { prompt in
                        withAnimation(OCMotion.layout(reduceMotion: reduceMotion)) {
                            pendingPrompt = prompt
                        }
                    }
                )
                .frame(maxWidth: .infinity)
                .frame(height: resolvedHeight)
            } else {
                fallbackSourceBody
            }
        }
        .background(cardSurface, in: shape)
        .overlay {
            shape.strokeBorder(theme.divider, lineWidth: OCMetrics.hairline)
        }
        .clipShape(shape)
    }

    private var cardHeader: some View {
        HStack(spacing: OCSpacing.xs) {
            Image(systemName: kindIcon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.textMuted)

            Text(displayTitle)
                .font(OCTypography.uiMicroMedium)
                .foregroundStyle(theme.textPrimary)
                .lineLimit(1)

            Spacer(minLength: OCSpacing.sm)

            if !missingOfflineAsset && renderError == nil {
                Button {
                    OCHaptics.selection()
                    withAnimation(OCMotion.layout(reduceMotion: reduceMotion)) {
                        showSource.toggle()
                    }
                } label: {
                    Text(showSource ? "预览" : "代码")
                        .font(OCTypography.uiMicroMedium)
                        .foregroundStyle(theme.textMuted)
                        .padding(.horizontal, OCSpacing.xs)
                        .frame(minHeight: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(OCTactileButtonStyle(pressedScale: 0.96, pressedOpacity: 0.78))
            }

            if kind == .html && shouldRenderWebView {
                miniIconButton(systemImage: "arrow.counterclockwise", label: "重置交互状态") {
                    OCHaptics.selection()
                    pendingPrompt = nil
                    renderError = nil
                    reloadNonce &+= 1
                }
            }

            miniIconButton(
                systemImage: copied ? "checkmark" : "doc.on.doc",
                label: "复制源码",
                tint: copied ? theme.statusCompleted : theme.textMuted
            ) {
                copySource()
            }

            if let onExpand, !missingOfflineAsset && renderError == nil {
                miniIconButton(
                    systemImage: "arrow.up.left.and.arrow.down.right",
                    label: "全屏查看"
                ) {
                    OCHaptics.selection()
                    onExpand()
                }
            }
        }
        .padding(.horizontal, OCSpacing.md)
        .frame(height: 36)
        .background(theme.bgTile.opacity(theme.isDark ? 0.65 : 0.72))
    }

    private var fallbackSourceBody: some View {
        VStack(alignment: .leading, spacing: OCSpacing.xs) {
            if missingOfflineAsset {
                Text("离线渲染器未就绪，已显示源码。")
                    .font(OCTypography.uiMicro)
                    .foregroundStyle(theme.statusAttention)
                    .padding(.horizontal, OCSpacing.md)
                    .padding(.top, OCSpacing.sm)
            } else if let renderError, !renderError.isEmpty {
                Text("预览渲染失败（\(renderError)），已显示源码。")
                    .font(OCTypography.uiMicro)
                    .foregroundStyle(theme.statusAttention)
                    .lineLimit(2)
                    .padding(.horizontal, OCSpacing.md)
                    .padding(.top, OCSpacing.sm)
            }

            ScrollView(.horizontal, showsIndicators: true) {
                Text(SyntaxHighlighter.highlight(code: code, language: sourceLanguage, theme: theme, fontSize: 12.5))
                    .lineSpacing(OCTypography.codeLineSpacing)
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(.horizontal, OCSpacing.md)
                    .padding(.vertical, OCSpacing.md)
                    .textSelection(.enabled)
            }
        }
    }

    private func miniIconButton(
        systemImage: String,
        label: String,
        tint: Color? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(tint ?? theme.textMuted)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(OCTactileButtonStyle(pressedScale: 0.92, pressedOpacity: 0.75))
        .accessibilityLabel(label)
    }

    private func copySource() {
        UIPasteboard.general.string = code
        OCHaptics.notification(.success)
        copied = true
        copyResetTask?.cancel()
        copyResetTask = Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run { copied = false }
        }
    }
}

// MARK: - Host-Side Prompt Confirmation Banner

private struct WidgetPromptConfirmBanner: View {
    @Environment(\.appTheme) private var theme

    let prompt: String
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: OCRadius.tile, style: .continuous)
        VStack(alignment: .leading, spacing: OCSpacing.sm) {
            HStack(alignment: .top, spacing: OCSpacing.sm) {
                Image(systemName: "exclamationmark.shield.fill")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(theme.statusAttention)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2) {
                    Text("卡片请求发送以下消息：")
                        .font(OCTypography.uiMicroMedium)
                        .foregroundStyle(theme.textPrimary)
                    Text(prompt)
                        .font(OCTypography.uiMicro)
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: OCSpacing.sm) {
                Spacer(minLength: 0)

                Button("取消") {
                    OCHaptics.selection()
                    onCancel()
                }
                .font(OCTypography.uiMicroMedium)
                .foregroundStyle(theme.textSecondary)
                .padding(.horizontal, OCSpacing.md)
                .frame(minHeight: 30)
                .contentShape(Capsule())
                .buttonStyle(OCTactileButtonStyle())

                Button {
                    OCHaptics.impact(.light)
                    onConfirm()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("确认发送")
                            .font(OCTypography.uiMicroMedium)
                    }
                    .foregroundStyle(theme.accentPrimaryFg)
                    .padding(.horizontal, OCSpacing.md)
                    .frame(minHeight: 30)
                    .background(theme.accentPrimary, in: Capsule())
                }
                .buttonStyle(OCTactileButtonStyle())
            }
        }
        .padding(OCSpacing.md)
        .background(theme.statusAttentionBg, in: shape)
        .overlay {
            shape.strokeBorder(theme.statusAttention.opacity(0.28), lineWidth: OCMetrics.hairline)
        }
    }
}

// MARK: - Full-Screen Expanded Sheet

struct SandboxedWebExpandedSheet: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    let kind: VisualWidgetKind
    let code: String
    let title: String?
    var onSendPrompt: ((String) -> Void)? = nil

    @State private var showSource = false
    @State private var renderError: String?
    @State private var reloadNonce = 0
    @State private var pendingPrompt: String?
    @State private var copied = false

    init(
        kind: VisualWidgetKind,
        code: String,
        title: String? = nil,
        onSendPrompt: ((String) -> Void)? = nil
    ) {
        self.kind = kind
        self.code = code
        self.title = title
        self.onSendPrompt = onSendPrompt
    }

    private var heading: String {
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return title.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        switch kind {
        case .math: return "数学公式"
        case .mermaid: return "Mermaid 图表"
        case .svg: return "SVG 图形"
        case .html: return "交互预览"
        }
    }

    private var missingAsset: Bool {
        switch kind {
        case .math: return !WebAssetsHost.shared.availability.hasKaTeX
        case .mermaid: return !WebAssetsHost.shared.availability.hasMermaid
        case .html, .svg: return false
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Group {
                    if showSource || missingAsset || renderError != nil {
                        ScrollView([.vertical, .horizontal], showsIndicators: true) {
                            Text(SyntaxHighlighter.highlight(code: code, language: kind.rawValue, theme: theme, fontSize: 13))
                                .lineSpacing(OCTypography.codeLineSpacing)
                                .padding(OCSpacing.lg)
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(theme.codeBg)
                    } else {
                        SandboxedWebViewRepresentable(
                            kind: kind,
                            code: code,
                            theme: theme,
                            allowVerticalScroll: true,
                            hasHorizontalOverflow: true,
                            isExpanded: true,
                            reloadNonce: reloadNonce,
                            onHeightChange: { _, _ in },
                            onWidthBucketChange: { _ in },
                            onError: { renderError = $0 },
                            onPromptRequest: onSendPrompt == nil ? nil : { prompt in
                                pendingPrompt = prompt
                            }
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(kind == .html ? theme.bgCanvas : theme.codeBg)
                    }
                }

                if let prompt = pendingPrompt, onSendPrompt != nil {
                    WidgetPromptConfirmBanner(
                        prompt: prompt,
                        onCancel: { pendingPrompt = nil },
                        onConfirm: {
                            let text = prompt
                            pendingPrompt = nil
                            dismiss()
                            onSendPrompt?(text)
                        }
                    )
                    .padding(OCSpacing.md)
                    .background(theme.bgCanvas)
                }
            }
            .background(theme.bgCanvas.ignoresSafeArea())
            .navigationTitle(heading)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if !missingAsset && renderError == nil {
                        if !showSource {
                            Button {
                                OCHaptics.selection()
                                pendingPrompt = nil
                                renderError = nil
                                reloadNonce &+= 1
                            } label: {
                                Image(systemName: "arrow.clockwise")
                            }
                            .accessibilityLabel("重新加载")
                        }
                        Button(showSource ? "预览" : "代码") {
                            OCHaptics.selection()
                            showSource.toggle()
                        }
                    }
                    Button {
                        UIPasteboard.general.string = code
                        OCHaptics.notification(.success)
                        copied = true
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    }
                    .accessibilityLabel("复制源码")
                }
            }
        }
    }
}

// MARK: - Height Cache

@MainActor
private final class WebCardHeightCache {
    static let shared = WebCardHeightCache()
    private var storage: [String: CGFloat] = [:]
    private var order: [String] = []
    private let limit = 240

    func get(_ key: String) -> CGFloat? {
        storage[key]
    }

    func set(_ value: CGFloat, for key: String) {
        guard value.isFinite && value > 10 else { return }
        if storage[key] == nil {
            order.append(key)
            if order.count > limit {
                let evicted = order.removeFirst()
                storage.removeValue(forKey: evicted)
            }
        }
        storage[key] = value
    }
}

// MARK: - Offline WebAssets Host

private struct WebAssetsAvailability: Sendable {
    let hasKaTeX: Bool
    let hasMermaid: Bool
    let cacheDirectory: URL?
}

private final class WebAssetsHost: @unchecked Sendable {
    static let shared = WebAssetsHost()
    private let lock = NSLock()
    private var cachedAvailability: WebAssetsAvailability?

    var availability: WebAssetsAvailability {
        lock.lock()
        defer { lock.unlock() }
        if let existing = cachedAvailability { return existing }
        let computed = prepare()
        cachedAvailability = computed
        return computed
    }

    func writeCardHTML(_ html: String, key: String) -> (fileURL: URL, readRoot: URL)? {
        guard let root = availability.cacheDirectory else { return nil }
        let canonicalRoot = root.resolvingSymlinksInPath().standardizedFileURL
        let cardsDir = canonicalRoot.appendingPathComponent("cards", isDirectory: true)
        let fm = FileManager.default
        try? fm.createDirectory(at: cardsDir, withIntermediateDirectories: true)
        let fileURL = cardsDir.appendingPathComponent("card-\(key).html")
        if !fm.fileExists(atPath: fileURL.path) {
            pruneCardsIfNeeded(in: cardsDir, maxFiles: 120)
        }
        guard let data = html.data(using: .utf8) else { return nil }
        do {
            try data.write(to: fileURL, options: .atomic)
            return (fileURL.resolvingSymlinksInPath().standardizedFileURL, canonicalRoot)
        } catch {
            return nil
        }
    }

    private func prepare() -> WebAssetsAvailability {
        let fm = FileManager.default
        guard let rawBundleDir = Bundle.main.url(forResource: "WebAssets", withExtension: nil) else {
            return WebAssetsAvailability(hasKaTeX: false, hasMermaid: false, cacheDirectory: nil)
        }
        let bundleDir = rawBundleDir.resolvingSymlinksInPath().standardizedFileURL

        let bundleFontCount = countWoff2Fonts(in: bundleDir.appendingPathComponent("fonts", isDirectory: true))
        let hasKaTeX = nonEmptyFile(bundleDir.appendingPathComponent("katex.min.js"))
            && nonEmptyFile(bundleDir.appendingPathComponent("katex.min.css"))
            && bundleFontCount > 0
        let hasMermaid = nonEmptyFile(bundleDir.appendingPathComponent("mermaid.min.js"))

        guard hasKaTeX || hasMermaid else {
            return WebAssetsAvailability(hasKaTeX: false, hasMermaid: false, cacheDirectory: nil)
        }

        guard let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return WebAssetsAvailability(hasKaTeX: false, hasMermaid: false, cacheDirectory: nil)
        }

        let rawDest = caches.appendingPathComponent("LobeChamberWebAssets", isDirectory: true)
        let versionMarker = rawDest.appendingPathComponent(".bundle-version")
        let bundleVersion = [
            Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0",
            Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0",
            hasKaTeX ? "k1" : "k0",
            "f\(bundleFontCount)",
            hasMermaid ? "m1" : "m0",
        ].joined(separator: "-")

        let existingMarker = (try? String(contentsOf: versionMarker, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        if existingMarker != bundleVersion || !fm.fileExists(atPath: rawDest.path) {
            try? fm.removeItem(at: rawDest)
            do {
                try fm.createDirectory(at: rawDest, withIntermediateDirectories: true)
                let items = try fm.contentsOfDirectory(at: bundleDir, includingPropertiesForKeys: nil)
                for item in items {
                    let target = rawDest.appendingPathComponent(item.lastPathComponent)
                    try? fm.removeItem(at: target)
                    try fm.copyItem(at: item, to: target)
                }
                try bundleVersion.write(to: versionMarker, atomically: true, encoding: .utf8)
            } catch {
                return WebAssetsAvailability(hasKaTeX: false, hasMermaid: false, cacheDirectory: nil)
            }
        }

        let dest = rawDest.resolvingSymlinksInPath().standardizedFileURL
        let copiedFontCount = countWoff2Fonts(in: dest.appendingPathComponent("fonts", isDirectory: true))
        let copiedKaTeX = nonEmptyFile(dest.appendingPathComponent("katex.min.js"))
            && nonEmptyFile(dest.appendingPathComponent("katex.min.css"))
            && copiedFontCount > 0
        let copiedMermaid = nonEmptyFile(dest.appendingPathComponent("mermaid.min.js"))
        return WebAssetsAvailability(hasKaTeX: copiedKaTeX, hasMermaid: copiedMermaid, cacheDirectory: dest)
    }

    private func countWoff2Fonts(in dir: URL) -> Int {
        guard let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey], options: .skipsHiddenFiles) else {
            return 0
        }
        return items.filter { url in
            guard url.pathExtension.lowercased() == "woff2" else { return false }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return size > 0
        }.count
    }

    private func nonEmptyFile(_ url: URL) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber else {
            return false
        }
        return size.intValue > 0
    }

    private func pruneCardsIfNeeded(in dir: URL, maxFiles: Int) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: .skipsHiddenFiles
        ), files.count > maxFiles else {
            return
        }
        let sorted = files.sorted { lhs, rhs in
            let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return lDate < rDate
        }
        let excess = sorted.count - maxFiles
        for file in sorted.prefix(excess) {
            try? fm.removeItem(at: file)
        }
    }

    static func fnv1a64(_ text: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x100000001b3
        }
        return String(hash, radix: 16)
    }
}

// MARK: - Deferred-Layout WKWebView

private final class DeferredLayoutWebView: WKWebView {
    var onWidthChanged: ((CGFloat) -> Void)?
    private var lastLayoutWidth: CGFloat = 0

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width
        if width > 10 && abs(width - lastLayoutWidth) >= 2 {
            lastLayoutWidth = width
            onWidthChanged?(width)
        }
    }
}

// MARK: - WKWebView Representable

private let ocMessageHandlerName = "ocCard"
private let ocMaxWidgetPromptLength = 4000

private struct SandboxedWebViewRepresentable: UIViewRepresentable {
    let kind: VisualWidgetKind
    let code: String
    let theme: AppTheme
    let allowVerticalScroll: Bool
    let hasHorizontalOverflow: Bool
    let isExpanded: Bool
    let reloadNonce: Int
    let onHeightChange: (CGFloat, Bool) -> Void
    let onWidthBucketChange: (Int) -> Void
    let onError: (String) -> Void
    let onPromptRequest: ((String) -> Void)?

    private var contentSignature: String {
        let base = "\(kind.rawValue)|\(isExpanded ? 1 : 0)|\(reloadNonce)|\(WebAssetsHost.fnv1a64(code))"
        // HTML and SVG update theme live via JS without reloading (preserves slider/tab state).
        if kind == .math || kind == .mermaid {
            return "\(base)|\(theme.preset.rawValue)|\(theme.isDark ? 1 : 0)"
        }
        return base
    }

    private var themeSignature: String {
        "\(theme.preset.rawValue)|\(theme.isDark ? 1 : 0)"
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onHeightChange: onHeightChange,
            onError: onError,
            onPromptRequest: onPromptRequest
        )
    }

    func makeUIView(context: Context) -> DeferredLayoutWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.allowsInlineMediaPlayback = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = false

        let userContent = WKUserContentController()
        userContent.add(WeakScriptMessageHandler(target: context.coordinator), name: ocMessageHandlerName)
        config.userContentController = userContent

        let webView = DeferredLayoutWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.bounces = false
        webView.scrollView.alwaysBounceVertical = false
        webView.scrollView.isDirectionalLockEnabled = true
        webView.scrollView.isScrollEnabled = allowVerticalScroll
        webView.scrollView.showsVerticalScrollIndicator = allowVerticalScroll
        webView.scrollView.showsHorizontalScrollIndicator = true
        webView.scrollView.contentInsetAdjustmentBehavior = .never

        let coordinator = context.coordinator
        let reportWidth = onWidthBucketChange
        coordinator.pendingLoad = { [weak coordinator] view in
            guard let coordinator else { return }
            self.loadContent(into: view, coordinator: coordinator)
        }
        webView.onWidthChanged = { [weak coordinator, weak webView] width in
            let bucket = Int((width / 16.0).rounded())
            DispatchQueue.main.async {
                reportWidth(bucket)
            }
            guard let coordinator, let webView else { return }
            if !coordinator.hasLoaded {
                coordinator.pendingLoad?(webView)
            } else {
                webView.evaluateJavaScript("if(window.__ocMeasure)window.__ocMeasure();", completionHandler: nil)
            }
        }

        return webView
    }

    func updateUIView(_ webView: DeferredLayoutWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onHeightChange = onHeightChange
        coordinator.onError = onError
        coordinator.onPromptRequest = onPromptRequest

        let shouldEnableScroll = allowVerticalScroll
            || (!isExpanded && (kind == .math || kind == .mermaid || hasHorizontalOverflow))
        if webView.scrollView.isScrollEnabled != shouldEnableScroll {
            webView.scrollView.isScrollEnabled = shouldEnableScroll
        }
        webView.scrollView.showsVerticalScrollIndicator = allowVerticalScroll

        coordinator.pendingLoad = { [weak coordinator] view in
            guard let coordinator else { return }
            self.loadContent(into: view, coordinator: coordinator)
        }

        guard webView.bounds.width > 10 else { return }

        if !coordinator.hasLoaded || coordinator.lastContentSignature != contentSignature {
            loadContent(into: webView, coordinator: coordinator)
        } else if coordinator.lastThemeSignature != themeSignature {
            coordinator.lastThemeSignature = themeSignature
            applyThemeLive(into: webView, palette: theme.webPalette, isDark: theme.isDark)
        }
    }

    static func dismantleUIView(_ webView: DeferredLayoutWebView, coordinator: Coordinator) {
        webView.onWidthChanged = nil
        coordinator.pendingLoad = nil
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: ocMessageHandlerName)
    }

    private func loadContent(into webView: WKWebView, coordinator: Coordinator) {
        coordinator.hasLoaded = true
        coordinator.lastContentSignature = contentSignature
        coordinator.lastThemeSignature = themeSignature
        coordinator.lastReportedHeight = 0
        coordinator.lastReportedOverflow = false

        let palette = theme.webPalette
        let html = SandboxedHTMLBuilder.build(
            kind: kind,
            code: code,
            palette: palette,
            isDark: theme.isDark,
            isExpanded: isExpanded
        )

        switch kind {
        case .math, .mermaid:
            if let hosted = WebAssetsHost.shared.writeCardHTML(html, key: WebAssetsHost.fnv1a64(contentSignature)) {
                coordinator.allowedFileRoot = hosted.readRoot.path
                webView.loadFileURL(hosted.fileURL, allowingReadAccessTo: hosted.readRoot)
            } else {
                coordinator.allowedFileRoot = nil
                let reportError = onError
                DispatchQueue.main.async {
                    reportError("资源未就绪")
                }
            }
        case .html, .svg:
            coordinator.allowedFileRoot = nil
            webView.loadHTMLString(html, baseURL: nil)
        }
    }

    private func applyThemeLive(into webView: WKWebView, palette: OCWebPalette, isDark: Bool) {
        let varsJSON = SandboxedHTMLBuilder.cssVarsJSON(palette: palette)
        let js = "if(window.__ocApplyTheme){window.__ocApplyTheme(\(isDark ? "true" : "false"),\(varsJSON));}"
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var hasLoaded = false
        var lastContentSignature: String = ""
        var lastThemeSignature: String = ""
        var allowedFileRoot: String?
        var lastReportedHeight: CGFloat = 0
        var lastReportedOverflow: Bool = false
        var pendingLoad: ((WKWebView) -> Void)?
        var onHeightChange: (CGFloat, Bool) -> Void
        var onError: (String) -> Void
        var onPromptRequest: ((String) -> Void)?

        init(
            onHeightChange: @escaping (CGFloat, Bool) -> Void,
            onError: @escaping (String) -> Void,
            onPromptRequest: ((String) -> Void)?
        ) {
            self.onHeightChange = onHeightChange
            self.onError = onError
            self.onPromptRequest = onPromptRequest
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, message.name == ocMessageHandlerName else { return }
            guard let dict = message.body as? [String: Any], let type = dict["type"] as? String else { return }

            if type == "height" || type == "lotus-widget-resize" {
                let raw = (dict["value"] as? NSNumber) ?? (dict["height"] as? NSNumber)
                guard let number = raw else { return }
                let height = ceil(CGFloat(number.doubleValue))
                let overflow = (dict["overflowX"] as? Bool) ?? false
                guard height.isFinite, height > 8 else { return }
                guard abs(height - lastReportedHeight) >= 2 || overflow != lastReportedOverflow else { return }
                lastReportedHeight = height
                lastReportedOverflow = overflow
                DispatchQueue.main.async {
                    self.onHeightChange(height, overflow)
                }
            } else if type == "error" {
                let msg = (dict["message"] as? String) ?? "渲染错误"
                DispatchQueue.main.async {
                    self.onError(String(msg.prefix(120)))
                }
            } else if type == "prompt" || type == "lotus-widget-prompt" {
                guard let rawPrompt = dict["prompt"] as? String else { return }
                let trimmed = rawPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                let capped = String(trimmed.prefix(ocMaxWidgetPromptLength))
                DispatchQueue.main.async {
                    self.onPromptRequest?(capped)
                }
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.cancel)
                return
            }

            if let target = navigationAction.targetFrame, !target.isMainFrame {
                let abs = url.absoluteString
                decisionHandler((abs == "about:blank" || abs == "about:srcdoc") ? .allow : .cancel)
                return
            }

            if navigationAction.navigationType == .linkActivated {
                if let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) {
                    DispatchQueue.main.async {
                        UIApplication.shared.open(url)
                    }
                }
                decisionHandler(.cancel)
                return
            }

            let abs = url.absoluteString
            if abs == "about:blank" || abs == "about:srcdoc" {
                decisionHandler(.allow)
                return
            }

            if url.isFileURL, let root = allowedFileRoot {
                let resolved = url.resolvingSymlinksInPath().standardizedFileURL.path
                let canonicalRoot = URL(fileURLWithPath: root).resolvingSymlinksInPath().standardizedFileURL.path
                if resolved.hasPrefix(canonicalRoot + "/") {
                    decisionHandler(.allow)
                    return
                }
            }

            decisionHandler(.cancel)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            let nsError = error as NSError
            if nsError.code == NSURLErrorCancelled { return }
            DispatchQueue.main.async {
                self.onError(nsError.localizedDescription)
            }
        }
    }
}

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var target: WKScriptMessageHandler?
    init(target: WKScriptMessageHandler) { self.target = target }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

// MARK: - Sandboxed HTML Builder

private enum SandboxedHTMLBuilder {
    private static let viewportMeta = "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1.0, maximum-scale=5.0, viewport-fit=cover\" />"

    private static let artifactCSP = "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; script-src 'self' file: 'unsafe-inline' 'unsafe-eval' https: data: blob:; style-src 'self' file: 'unsafe-inline' https: data: blob:; img-src 'self' file: https: data: blob:; font-src 'self' file: https: data: blob:; connect-src 'self' https: data: blob:; media-src https: data: blob:; worker-src blob:; form-action 'none'; base-uri 'none'; object-src 'none';\" />"

    private static let localAssetCSP = "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; script-src 'self' file: 'unsafe-inline'; style-src 'self' file: 'unsafe-inline'; img-src 'self' file: data: blob:; font-src 'self' file: data:;\" />"

    private static let viewportTagRegex = try? NSRegularExpression(
        pattern: "<meta\\b[^>]*\\bname\\s*=\\s*[\"']viewport[\"'][^>]*>",
        options: [.caseInsensitive]
    )

    static func build(
        kind: VisualWidgetKind,
        code: String,
        palette: OCWebPalette,
        isDark: Bool,
        isExpanded: Bool
    ) -> String {
        switch kind {
        case .math:
            return buildMathHTML(code: code, palette: palette)
        case .mermaid:
            return buildMermaidHTML(code: code, palette: palette, isDark: isDark)
        case .svg:
            return buildSVGHTML(code: code, palette: palette, isDark: isDark, isExpanded: isExpanded)
        case .html:
            return buildArtifactHTML(code: code, palette: palette, isDark: isDark, isExpanded: isExpanded)
        }
    }

    static func cssVarsJSON(palette: OCWebPalette) -> String {
        let dict: [String: String] = [
            "--bg-page": "transparent",
            "--bg-card": palette.bgCard,
            "--bg-subtle": palette.bgSubtle,
            "--bg-pill": palette.bgPill,
            "--border": palette.border,
            "--border-strong": palette.borderStrong,
            "--text-primary": palette.textPrimary,
            "--text-secondary": palette.textSecondary,
            "--text-muted": palette.textMuted,
            "--accent": palette.accent,
            "--accent-soft": palette.accentSoft,
            "--accent-blue": palette.accentBlue,
            "--accent-blue-soft": palette.accentBlueSoft,
            "--bg-canvas": palette.bgCanvas,
            "--bg-tile": palette.bgTile,
            "--bg-elevated": palette.bgElevated,
            "--divider": palette.divider,
            "--link": palette.link,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return json
    }

    private static func hostHead(
        palette: OCWebPalette,
        isDark: Bool,
        isExpanded: Bool,
        hasViewportHeightUnit: Bool,
        measureRootOnly: Bool
    ) -> String {
        let varsBlock = """
            --bg-page: transparent;
            --bg-card: \(palette.bgCard);
            --bg-subtle: \(palette.bgSubtle);
            --bg-pill: \(palette.bgPill);
            --border: \(palette.border);
            --border-strong: \(palette.borderStrong);
            --text-primary: \(palette.textPrimary);
            --text-secondary: \(palette.textSecondary);
            --text-muted: \(palette.textMuted);
            --accent: \(palette.accent);
            --accent-soft: \(palette.accentSoft);
            --accent-blue: \(palette.accentBlue);
            --accent-blue-soft: \(palette.accentBlueSoft);
            --bg-canvas: \(palette.bgCanvas);
            --bg-tile: \(palette.bgTile);
            --bg-elevated: \(palette.bgElevated);
            --divider: \(palette.divider);
            --link: \(palette.link);
            color-scheme: \(isDark ? "dark" : "light");
        """
        let overflowY = isExpanded ? "auto" : "hidden"
        let htmlClass = isDark ? "true" : "false"
        let expandedFlag = isExpanded ? "true" : "false"
        let vhFlag = hasViewportHeightUnit ? "true" : "false"
        let rootOnlyFlag = measureRootOnly ? "true" : "false"

        return """
        \(artifactCSP)
        <meta charset="utf-8" />
        \(viewportMeta)
        <style>
        @layer lotus-base {
          :root, html {
        \(varsBlock)
          }
          html.dark, html[data-theme="dark"] {
        \(varsBlock)
          }
          *, *::before, *::after {
            box-sizing: border-box;
          }
          html {
            background: transparent;
            height: auto !important;
            min-height: 0 !important;
            max-width: 100%;
            overflow-x: auto;
            -webkit-text-size-adjust: 100%;
          }
          body {
            margin: 0;
            padding: 2px;
            background: transparent;
            color: var(--text-primary);
            font-family: ui-sans-serif, -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Hiragino Sans GB", "Noto Sans SC", sans-serif;
            font-size: 14px;
            line-height: 1.55;
            -webkit-font-smoothing: antialiased;
            font-variant-numeric: tabular-nums;
            min-height: 0 !important;
            height: auto !important;
            max-width: 100%;
            overflow-x: auto;
            overflow-y: \(overflowY);
            -webkit-overflow-scrolling: touch;
          }
          input[type="number"], input[type="text"], select {
            width: 100%;
            padding: 9px 14px;
            border-radius: 9999px;
            border: 1px solid var(--border);
            background: var(--bg-card);
            color: var(--text-primary);
            font: inherit;
            outline: none;
            transition: border-color 140ms ease, box-shadow 140ms ease;
          }
          input[type="number"]:focus, input[type="text"]:focus, select:focus {
            border-color: var(--accent-blue);
            box-shadow: 0 0 0 3px var(--accent-blue-soft);
          }
          input[type="range"] {
            -webkit-appearance: none;
            appearance: none;
            width: 100%;
            height: 10px;
            border-radius: 9999px;
            background: var(--bg-pill);
            border: 1px solid var(--border);
            outline: none;
            cursor: pointer;
            margin: 8px 0;
          }
          input[type="range"]::-webkit-slider-thumb {
            -webkit-appearance: none;
            appearance: none;
            width: 24px;
            height: 24px;
            border-radius: 9999px;
            background: #ffffff;
            border: 1px solid rgba(15, 23, 42, 0.16);
            box-shadow: 0 2px 6px rgba(15, 23, 42, 0.16);
          }
          button {
            font: inherit;
            cursor: pointer;
          }
          a {
            color: var(--link);
          }
          img, svg, canvas, video {
            max-width: 100%;
          }
          table {
            max-width: 100%;
          }
        }
        </style>
        <script>
        (function(){
          var isDark = \(htmlClass);
          var isExpanded = \(expandedFlag);
          var hasVH = \(vhFlag);
          var rootOnly = \(rootOnlyFlag);
          var maxPromptLen = \(ocMaxWidgetPromptLength);
          function postToHost(payload) {
            try { window.webkit.messageHandlers.\(ocMessageHandlerName).postMessage(payload); } catch (_) {}
          }
          function applyTheme(dark, vars) {
            isDark = !!dark;
            var root = document.documentElement;
            if (!root) return;
            root.classList.toggle('dark', isDark);
            root.setAttribute('data-theme', isDark ? 'dark' : 'light');
            root.style.colorScheme = isDark ? 'dark' : 'light';
            if (vars && typeof vars === 'object') {
              var keys = Object.keys(vars);
              for (var i = 0; i < keys.length; i++) {
                root.style.setProperty(keys[i], vars[keys[i]]);
              }
            }
            scheduleMeasure();
          }
          window.__ocApplyTheme = applyTheme;
          applyTheme(isDark, null);

          document.addEventListener('click', function(e) {
            if (!e || !e.isTrusted) return;
            var el = e.target && e.target.closest ? e.target.closest('[data-send-prompt]') : null;
            if (el) {
              var prompt = el.getAttribute('data-send-prompt');
              if (prompt && prompt.trim()) {
                postToHost({ type: 'prompt', prompt: prompt.trim().slice(0, maxPromptLen) });
              }
            }
          }, true);

          window.lotusSendPrompt = function(prompt) {
            if (typeof prompt !== 'string' || !prompt.trim()) return;
            postToHost({ type: 'prompt', prompt: prompt.trim().slice(0, maxPromptLen) });
          };

          window.addEventListener('message', function(e) {
            var d = e && e.data;
            if (!d || typeof d !== 'object') return;
            if (d.type === 'lotus-theme') {
              applyTheme(d.dark, d.vars);
            } else if (d.type === 'lotus-widget-prompt' && typeof d.prompt === 'string' && d.prompt.trim()) {
              postToHost({ type: 'prompt', prompt: d.prompt.trim().slice(0, maxPromptLen) });
            } else if (d.type === 'lotus-widget-resize' && typeof d.height === 'number' && isFinite(d.height)) {
              var clamped = Math.max(60, Math.min(1200, Math.ceil(d.height)));
              postToHost({ type: 'height', value: clamped, overflowX: false });
            }
          });

          var lastHeight = 0;
          var lastOverflow = false;
          var timer = null;
          function measure() {
            if (!document.body || isExpanded) return;
            var vw = window.innerWidth || document.documentElement.clientWidth || 358;
            var vh = window.innerHeight || 0;
            var sw = Math.max(document.documentElement.scrollWidth || 0, document.body.scrollWidth || 0);
            var overflowX = sw > vw + 8;
            var h = 0;
            if (rootOnly) {
              var rootEl = document.getElementById('oc-root') || document.body;
              var rr = rootEl.getBoundingClientRect();
              h = Math.ceil(Math.max(rr.height, rootEl.scrollHeight || 0));
            } else {
              var cs = window.getComputedStyle(document.body);
              var padBottom = parseFloat(cs.paddingBottom) || 0;
              var maxBottom = 0;
              var children = document.body.children;
              for (var i = 0; i < children.length; i++) {
                var child = children[i];
                if (!child || child.tagName === 'SCRIPT' || child.tagName === 'STYLE') continue;
                var rect = child.getBoundingClientRect();
                var childCs = window.getComputedStyle(child);
                var mb = parseFloat(childCs.marginBottom) || 0;
                var bottom = rect.bottom + mb;
                if (bottom > maxBottom) maxBottom = bottom;
              }
              h = Math.ceil(Math.max(maxBottom + padBottom + 2, document.body.offsetHeight || 0));
              if (h < 40) h = Math.ceil(document.body.scrollHeight || 120);
              if (hasVH && vh > 60 && Math.abs(h - vh) <= 12) {
                h = Math.round(Math.min(480, Math.max(240, vw * 0.62)));
              }
            }
            h = Math.max(44, Math.min(1200, h));
            if (Math.abs(h - lastHeight) >= 2 || overflowX !== lastOverflow) {
              lastHeight = h;
              lastOverflow = overflowX;
              postToHost({ type: 'height', value: h, overflowX: overflowX });
            }
          }
          function scheduleMeasure() {
            if (timer) clearTimeout(timer);
            timer = setTimeout(measure, 16);
          }
          window.__ocMeasure = measure;
          window.__ocError = function(msg) { postToHost({ type: 'error', message: String(msg || '渲染错误') }); };
          window.addEventListener('DOMContentLoaded', function() {
            measure();
            if (window.ResizeObserver && document.body) {
              try {
                var ro = new ResizeObserver(scheduleMeasure);
                ro.observe(document.body);
                var r = document.getElementById('oc-root');
                if (r) ro.observe(r);
              } catch (_) {}
            }
            if (window.MutationObserver && document.body) {
              try {
                new MutationObserver(scheduleMeasure).observe(document.body, {
                  childList: true,
                  subtree: true,
                  attributes: true,
                  characterData: true
                });
              } catch (_) {}
            }
          });
          window.addEventListener('load', function() {
            measure();
            setTimeout(measure, 80);
            setTimeout(measure, 320);
          });
          if (document.fonts && document.fonts.ready) {
            document.fonts.ready.then(scheduleMeasure).catch(function(){});
          }
          window.addEventListener('resize', scheduleMeasure);
          setTimeout(measure, 60);
        })();
        </script>
        """
    }

    private static let localHeightScript = """
    <script>
    (function(){
      var post = function(payload){
        try { window.webkit.messageHandlers.\(ocMessageHandlerName).postMessage(payload); } catch(e){}
      };
      var lastH = 0;
      var lastOverflow = false;
      var timer = null;
      var measure = function(){
        var root = document.getElementById('oc-root') || document.body;
        if (!root) return;
        var rect = root.getBoundingClientRect();
        var vw = window.innerWidth || document.documentElement.clientWidth || 358;
        var sw = Math.max(root.scrollWidth || 0, document.documentElement.scrollWidth || 0);
        var overflowX = sw > vw + 6;
        var h = Math.ceil(Math.max(rect.height, root.offsetHeight || 0));
        if (h > 0 && (Math.abs(h - lastH) >= 2 || overflowX !== lastOverflow)) {
          lastH = h;
          lastOverflow = overflowX;
          post({ type: 'height', value: h, overflowX: overflowX });
        }
      };
      var schedule = function(){
        if (timer) clearTimeout(timer);
        timer = setTimeout(measure, 16);
      };
      window.__ocMeasure = measure;
      window.__ocError = function(msg){ post({ type: 'error', message: String(msg || '渲染错误') }); };
      if (typeof ResizeObserver !== 'undefined') {
        var ro = new ResizeObserver(schedule);
        window.addEventListener('DOMContentLoaded', function(){
          if (document.body) ro.observe(document.body);
          var r = document.getElementById('oc-root');
          if (r) ro.observe(r);
          measure();
        });
      }
      window.addEventListener('load', function(){
        measure();
        setTimeout(measure, 80);
        setTimeout(measure, 260);
      });
      window.addEventListener('resize', schedule);
      setTimeout(measure, 80);
    })();
    </script>
    """

    private static func buildMathHTML(code: String, palette: OCWebPalette) -> String {
        let jsLiteral = encodeJSString(code.trimmingCharacters(in: .whitespacesAndNewlines))
        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8" />
        \(viewportMeta)
        \(localAssetCSP)
        <link rel="stylesheet" href="../katex.min.css" />
        <style>
          html, body { margin: 0; padding: 0; background: \(palette.codeBg); color: \(palette.textPrimary); overflow-x: auto; overflow-y: hidden; }
          #oc-root { padding: 14px 56px 14px 16px; display: flex; justify-content: center; min-width: min-content; box-sizing: border-box; font-size: 16px; }
          .katex-display { margin: 0.2em 0 !important; }
        </style>
        </head>
        <body>
        <div id="oc-root"></div>
        <script src="../katex.min.js"></script>
        \(localHeightScript)
        <script>
        (function(){
          try {
            if (typeof katex === 'undefined') { window.__ocError('KaTeX 未加载'); return; }
            var root = document.getElementById('oc-root');
            katex.render(\(jsLiteral), root, { displayMode: true, throwOnError: false, strict: 'ignore', trust: false });
            if (document.fonts && document.fonts.ready) {
              document.fonts.ready.then(function(){ if (window.__ocMeasure) window.__ocMeasure(); });
            }
            if (window.__ocMeasure) window.__ocMeasure();
          } catch (e) {
            if (window.__ocError) window.__ocError(e && e.message ? e.message : 'LaTeX 错误');
          }
        })();
        </script>
        </body>
        </html>
        """
    }

    private static func buildMermaidHTML(code: String, palette: OCWebPalette, isDark: Bool) -> String {
        let jsLiteral = encodeJSString(code.trimmingCharacters(in: .whitespacesAndNewlines))
        let themeName = isDark ? "dark" : "base"
        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8" />
        \(viewportMeta)
        \(localAssetCSP)
        <style>
          html, body { margin: 0; padding: 0; background: \(palette.codeBg); color: \(palette.textPrimary); overflow-x: auto; }
          #oc-root { padding: 16px; display: flex; justify-content: center; align-items: center; min-height: 80px; box-sizing: border-box; }
          #oc-root svg { max-width: 100%; height: auto; display: block; }
        </style>
        </head>
        <body>
        <div id="oc-root"></div>
        <script src="../mermaid.min.js"></script>
        \(localHeightScript)
        <script>
        (async function(){
          try {
            if (typeof mermaid === 'undefined') { window.__ocError('Mermaid 未加载'); return; }
            mermaid.initialize({
              startOnLoad: false,
              securityLevel: 'strict',
              suppressErrorRendering: true,
              theme: '\(themeName)',
              flowchart: { curve: 'basis', padding: 14, useMaxWidth: true },
              themeVariables: {
                background: 'transparent',
                primaryColor: '\(palette.bgCard)',
                primaryTextColor: '\(palette.textPrimary)',
                primaryBorderColor: '\(palette.divider)',
                lineColor: '\(palette.textMuted)',
                secondaryColor: '\(palette.bgSubtle)',
                tertiaryColor: '\(palette.bgPill)',
                fontFamily: '-apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", sans-serif'
              }
            });
            var rendered = await mermaid.render('ocm_' + Date.now(), \(jsLiteral));
            var root = document.getElementById('oc-root');
            root.innerHTML = rendered.svg || '';
            if (window.__ocMeasure) {
              window.__ocMeasure();
              setTimeout(window.__ocMeasure, 80);
            }
          } catch (e) {
            if (window.__ocError) window.__ocError(e && e.message ? e.message : '图表语法错误');
          }
        })();
        </script>
        </body>
        </html>
        """
    }

    private static func buildSVGHTML(
        code: String,
        palette: OCWebPalette,
        isDark: Bool,
        isExpanded: Bool
    ) -> String {
        let head = hostHead(
            palette: palette,
            isDark: isDark,
            isExpanded: isExpanded,
            hasViewportHeightUnit: false,
            measureRootOnly: true
        )
        return """
        <!doctype html>
        <html class="\(isDark ? "dark" : "")" data-theme="\(isDark ? "dark" : "light")">
        <head>
        \(head)
        <style>
          #oc-root {
            border-radius: 14px;
            background: var(--bg-card);
            padding: 16px;
            display: flex;
            align-items: center;
            justify-content: center;
            overflow: hidden;
          }
          #oc-root > svg {
            max-width: 100%;
            height: auto;
            display: block;
          }
        </style>
        </head>
        <body>
        <div id="oc-root">\(code)</div>
        </body>
        </html>
        """
    }

    private static func buildArtifactHTML(
        code: String,
        palette: OCWebPalette,
        isDark: Bool,
        isExpanded: Bool
    ) -> String {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasVH = trimmed.range(of: "100d?vh", options: [.regularExpression, .caseInsensitive]) != nil
        let head = hostHead(
            palette: palette,
            isDark: isDark,
            isExpanded: isExpanded,
            hasViewportHeightUnit: hasVH,
            measureRootOnly: false
        )

        let lower = trimmed.prefix(40).lowercased()
        if lower.hasPrefix("<!doctype html") || lower.hasPrefix("<html") {
            var doc = trimmed
            if let regex = viewportTagRegex {
                let ns = doc as NSString
                doc = regex.stringByReplacingMatches(
                    in: doc,
                    options: [],
                    range: NSRange(location: 0, length: ns.length),
                    withTemplate: ""
                )
            }
            if let headOpen = doc.range(of: "<head\\b[^>]*>", options: [.regularExpression, .caseInsensitive]) {
                doc.insert(contentsOf: "\n\(head)\n", at: headOpen.upperBound)
            } else if let htmlOpen = doc.range(of: "<html\\b[^>]*>", options: [.regularExpression, .caseInsensitive]) {
                doc.insert(contentsOf: "\n<head>\n\(head)\n</head>\n", at: htmlOpen.upperBound)
            } else {
                doc = "<!doctype html>\n<html>\n<head>\n\(head)\n</head>\n<body>\n\(doc)\n</body>\n</html>"
            }
            return doc
        }

        let fragHead = hostHead(
            palette: palette,
            isDark: isDark,
            isExpanded: isExpanded,
            hasViewportHeightUnit: hasVH,
            measureRootOnly: true
        )
        return """
        <!doctype html>
        <html class="\(isDark ? "dark" : "")" data-theme="\(isDark ? "dark" : "light")">
        <head>
        \(fragHead)
        <style>
        @layer lotus-base {
          body { padding: 12px; }
        }
        </style>
        </head>
        <body>
        <div id="oc-root">\(trimmed)</div>
        </body>
        </html>
        """
    }

    private static func encodeJSString(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value], options: []),
              var arrayJSON = String(data: data, encoding: .utf8),
              arrayJSON.count >= 2 else {
            return "\"\""
        }
        arrayJSON.removeFirst()
        arrayJSON.removeLast()
        return arrayJSON
            .replacingOccurrences(of: "</", with: "<\\/")
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }
}
