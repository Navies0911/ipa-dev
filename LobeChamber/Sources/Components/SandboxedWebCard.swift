import Foundation
import SwiftUI
import UIKit
import WebKit

/// Lazy, sandboxed `WKWebView` card for completed LaTeX, Mermaid diagrams, and HTML/SVG artifacts.
/// - Never creates a `WKWebView` while `incomplete == true` (during streaming).
/// - Uses offline-bundled `WebAssets` (KaTeX + Mermaid) when present; falls back cleanly to source view if absent or on error.
/// - Enforces strict CSP, blocks arbitrary network navigation, and checks `message.frameInfo.isMainFrame`.
struct SandboxedWebCard: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let kind: VisualWidgetKind
    let code: String
    let title: String?
    let incomplete: Bool
    var onExpand: (() -> Void)? = nil

    @State private var measuredHeight: CGFloat?
    @State private var renderError: String?
    @State private var showSource = false
    @State private var showExpandedSheet = false
    @State private var copied = false
    @State private var copyResetTask: Task<Void, Never>?

    init(
        kind: VisualWidgetKind,
        code: String,
        title: String? = nil,
        incomplete: Bool = false,
        onExpand: (() -> Void)? = nil
    ) {
        self.kind = kind
        self.code = code
        self.title = title
        self.incomplete = incomplete
        self.onExpand = onExpand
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
        "\(kind.rawValue)|\(theme.preset.rawValue)|\(theme.isDark ? 1 : 0)|\(WebAssetsHost.fnv1a64(code))"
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
        case .mermaid: return 520
        case .svg: return 460
        case .html: return 560
        }
    }

    private var resolvedHeight: CGFloat {
        let raw = measuredHeight ?? WebCardHeightCache.shared.get(heightCacheKey) ?? defaultHeight
        let minH: CGFloat = (kind == .math) ? 44 : 110
        return min(maxInlineHeight, max(minH, raw))
    }

    private var displayTitle: String {
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return title.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        switch kind {
        case .math: return "Equation"
        case .mermaid: return "Mermaid Diagram"
        case .svg: return "SVG Graphic"
        case .html: return "Interactive Preview"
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
        Group {
            if incomplete {
                streamingPlaceholder
            } else if kind == .math && !showSource && !missingOfflineAsset && renderError == nil {
                compactMathCard
            } else {
                framedArtifactCard
            }
        }
        .sheet(isPresented: $showExpandedSheet) {
            SandboxedWebExpandedSheet(kind: kind, code: code, title: title)
                .environment(\.appTheme, theme)
        }
        .onChange(of: code) { _, _ in
            renderError = nil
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
        case .math: return "Typesetting equation…"
        case .mermaid: return "Rendering Mermaid diagram…"
        case .svg: return "Drawing SVG graphic…"
        case .html: return "Building interactive preview…"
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
                onHeightChange: { height in
                    WebCardHeightCache.shared.set(height, for: heightCacheKey)
                    measuredHeight = height
                },
                onError: { message in
                    renderError = message
                }
            )
            .frame(maxWidth: .infinity)
            .frame(height: resolvedHeight)

            HStack(spacing: 2) {
                miniIconButton(systemImage: copied ? "checkmark" : "doc.on.doc", label: "Copy LaTeX") {
                    copySource()
                }
                miniIconButton(systemImage: "arrow.up.left.and.arrow.down.right", label: "Expand equation") {
                    triggerExpand()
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
        return VStack(alignment: .leading, spacing: 0) {
            cardHeader

            Rectangle()
                .fill(theme.divider)
                .frame(height: OCMetrics.hairline)

            if shouldRenderWebView {
                SandboxedWebViewRepresentable(
                    kind: kind,
                    code: code,
                    theme: theme,
                    allowVerticalScroll: kind == .html,
                    onHeightChange: { height in
                        WebCardHeightCache.shared.set(height, for: heightCacheKey)
                        measuredHeight = height
                    },
                    onError: { message in
                        renderError = message
                    }
                )
                .frame(maxWidth: .infinity)
                .frame(height: resolvedHeight)
            } else {
                fallbackSourceBody
            }
        }
        .background(theme.codeBg, in: shape)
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
                    Text(showSource ? "Preview" : "Code")
                        .font(OCTypography.uiMicroMedium)
                        .foregroundStyle(theme.textMuted)
                        .padding(.horizontal, OCSpacing.xs)
                        .frame(minHeight: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            miniIconButton(
                systemImage: copied ? "checkmark" : "doc.on.doc",
                label: "Copy source",
                tint: copied ? theme.statusCompleted : theme.textMuted
            ) {
                copySource()
            }

            if !missingOfflineAsset && renderError == nil {
                miniIconButton(
                    systemImage: "arrow.up.left.and.arrow.down.right",
                    label: "Expand preview"
                ) {
                    triggerExpand()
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
                Text("Offline renderer unavailable — showing source.")
                    .font(OCTypography.uiMicro)
                    .foregroundStyle(theme.statusAttention)
                    .padding(.horizontal, OCSpacing.md)
                    .padding(.top, OCSpacing.sm)
            } else if let renderError, !renderError.isEmpty {
                Text("Could not render preview (\(renderError)) — showing source.")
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
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func triggerExpand() {
        OCHaptics.selection()
        if let onExpand {
            onExpand()
        } else {
            showExpandedSheet = true
        }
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

// MARK: - Full-Screen Expanded Sheet

struct SandboxedWebExpandedSheet: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    let kind: VisualWidgetKind
    let code: String
    let title: String?

    @State private var showSource = false
    @State private var renderError: String?
    @State private var copied = false

    init(kind: VisualWidgetKind, code: String, title: String? = nil) {
        self.kind = kind
        self.code = code
        self.title = title
    }

    private var heading: String {
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return title.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        switch kind {
        case .math: return "Equation"
        case .mermaid: return "Mermaid Diagram"
        case .svg: return "SVG Graphic"
        case .html: return "Preview"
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
                        onHeightChange: { _ in },
                        onError: { renderError = $0 }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(theme.codeBg)
                }
            }
            .navigationTitle(heading)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if !missingAsset && renderError == nil {
                        Button(showSource ? "Preview" : "Code") {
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
                    .accessibilityLabel("Copy source")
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
    private let limit = 200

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
        let cardsDir = root.appendingPathComponent("cards", isDirectory: true)
        let fm = FileManager.default
        try? fm.createDirectory(at: cardsDir, withIntermediateDirectories: true)
        let fileURL = cardsDir.appendingPathComponent("card-\(key).html")
        if !fm.fileExists(atPath: fileURL.path) {
            pruneCardsIfNeeded(in: cardsDir, maxFiles: 120)
        }
        guard let data = html.data(using: .utf8) else { return nil }
        do {
            try data.write(to: fileURL, options: .atomic)
            return (fileURL, root)
        } catch {
            return nil
        }
    }

    private func prepare() -> WebAssetsAvailability {
        let fm = FileManager.default
        guard let bundleDir = Bundle.main.url(forResource: "WebAssets", withExtension: nil) else {
            return WebAssetsAvailability(hasKaTeX: false, hasMermaid: false, cacheDirectory: nil)
        }

        let hasKaTeX = nonEmptyFile(bundleDir.appendingPathComponent("katex.min.js"))
            && nonEmptyFile(bundleDir.appendingPathComponent("katex.min.css"))
        let hasMermaid = nonEmptyFile(bundleDir.appendingPathComponent("mermaid.min.js"))

        guard hasKaTeX || hasMermaid else {
            return WebAssetsAvailability(hasKaTeX: false, hasMermaid: false, cacheDirectory: nil)
        }

        guard let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return WebAssetsAvailability(hasKaTeX: false, hasMermaid: false, cacheDirectory: nil)
        }

        let dest = caches.appendingPathComponent("LobeChamberWebAssets", isDirectory: true)
        let versionMarker = dest.appendingPathComponent(".bundle-version")
        let bundleVersion = [
            Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0",
            Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0",
            hasKaTeX ? "k1" : "k0",
            hasMermaid ? "m1" : "m0"
        ].joined(separator: "-")

        let existingMarker = (try? String(contentsOf: versionMarker, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        if existingMarker != bundleVersion || !fm.fileExists(atPath: dest.path) {
            try? fm.removeItem(at: dest)
            do {
                try fm.createDirectory(at: dest, withIntermediateDirectories: true)
                let items = try fm.contentsOfDirectory(at: bundleDir, includingPropertiesForKeys: nil)
                for item in items {
                    let target = dest.appendingPathComponent(item.lastPathComponent)
                    try? fm.removeItem(at: target)
                    try fm.copyItem(at: item, to: target)
                }
                try bundleVersion.write(to: versionMarker, atomically: true, encoding: .utf8)
            } catch {
                return WebAssetsAvailability(hasKaTeX: false, hasMermaid: false, cacheDirectory: nil)
            }
        }

        let copiedKaTeX = nonEmptyFile(dest.appendingPathComponent("katex.min.js"))
            && nonEmptyFile(dest.appendingPathComponent("katex.min.css"))
        let copiedMermaid = nonEmptyFile(dest.appendingPathComponent("mermaid.min.js"))
        return WebAssetsAvailability(hasKaTeX: copiedKaTeX, hasMermaid: copiedMermaid, cacheDirectory: dest)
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

// MARK: - WKWebView Representable

private let ocMessageHandlerName = "ocCard"

private struct SandboxedWebViewRepresentable: UIViewRepresentable {
    let kind: VisualWidgetKind
    let code: String
    let theme: AppTheme
    let allowVerticalScroll: Bool
    let onHeightChange: (CGFloat) -> Void
    let onError: (String) -> Void

    private var signature: String {
        "\(kind.rawValue)|\(theme.preset.rawValue)|\(theme.isDark ? 1 : 0)|\(WebAssetsHost.fnv1a64(code))"
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onHeightChange: onHeightChange, onError: onError)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.allowsInlineMediaPlayback = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = false

        let userContent = WKUserContentController()
        userContent.add(WeakScriptMessageHandler(target: context.coordinator), name: ocMessageHandlerName)
        config.userContentController = userContent

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.bounces = false
        webView.scrollView.isScrollEnabled = allowVerticalScroll || kind == .math || kind == .mermaid
        webView.scrollView.showsVerticalScrollIndicator = allowVerticalScroll
        webView.scrollView.showsHorizontalScrollIndicator = true

        loadContent(into: webView, coordinator: context.coordinator)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.onHeightChange = onHeightChange
        context.coordinator.onError = onError
        if context.coordinator.lastSignature != signature {
            loadContent(into: webView, coordinator: context.coordinator)
        }
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: ocMessageHandlerName)
    }

    private func loadContent(into webView: WKWebView, coordinator: Coordinator) {
        coordinator.lastSignature = signature
        let palette = theme.webPalette
        let html = SandboxedHTMLBuilder.build(kind: kind, code: code, palette: palette, isDark: theme.isDark)

        switch kind {
        case .math, .mermaid:
            if let hosted = WebAssetsHost.shared.writeCardHTML(html, key: WebAssetsHost.fnv1a64(signature)) {
                coordinator.allowedFileRoot = hosted.readRoot.standardizedFileURL.path
                webView.loadFileURL(hosted.fileURL, allowingReadAccessTo: hosted.readRoot)
            } else {
                coordinator.allowedFileRoot = nil
                let reportError = onError
                DispatchQueue.main.async {
                    reportError("assets missing")
                }
            }
        case .html, .svg:
            coordinator.allowedFileRoot = nil
            webView.loadHTMLString(html, baseURL: nil)
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var lastSignature: String = ""
        var allowedFileRoot: String?
        var onHeightChange: (CGFloat) -> Void
        var onError: (String) -> Void
        private var lastReportedHeight: CGFloat = 0

        init(onHeightChange: @escaping (CGFloat) -> Void, onError: @escaping (String) -> Void) {
            self.onHeightChange = onHeightChange
            self.onError = onError
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, message.name == ocMessageHandlerName else { return }
            guard let dict = message.body as? [String: Any], let type = dict["type"] as? String else { return }

            if type == "height", let number = dict["value"] as? NSNumber {
                let height = ceil(CGFloat(number.doubleValue))
                guard height.isFinite, height > 8, abs(height - lastReportedHeight) >= 1 else { return }
                lastReportedHeight = height
                DispatchQueue.main.async {
                    self.onHeightChange(height)
                }
            } else if type == "error" {
                let msg = (dict["message"] as? String) ?? "render error"
                DispatchQueue.main.async {
                    self.onError(String(msg.prefix(120)))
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
                decisionHandler(url.absoluteString == "about:blank" ? .allow : .cancel)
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

            if url.absoluteString == "about:blank" || url.absoluteString == "about:srcdoc" {
                decisionHandler(.allow)
                return
            }

            if url.isFileURL, let root = allowedFileRoot {
                let resolved = url.standardizedFileURL.path
                if resolved.hasPrefix(root + "/") {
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
    private static let heightScript = """
    <script>
    (function(){
      var post = function(payload){
        try { window.webkit.messageHandlers.\(ocMessageHandlerName).postMessage(payload); } catch(e){}
      };
      var measure = function(){
        var root = document.getElementById('oc-root') || document.body;
        if (!root) return;
        var rect = root.getBoundingClientRect();
        var h = Math.max(rect.height, document.documentElement.scrollHeight || 0, document.body.scrollHeight || 0);
        if (h > 0) post({ type: 'height', value: Math.ceil(h) });
      };
      window.__ocMeasure = measure;
      window.__ocError = function(msg){ post({ type: 'error', message: String(msg || 'error') }); };
      if (typeof ResizeObserver !== 'undefined') {
        var ro = new ResizeObserver(function(){ measure(); });
        window.addEventListener('DOMContentLoaded', function(){
          if (document.body) ro.observe(document.body);
          var r = document.getElementById('oc-root');
          if (r) ro.observe(r);
          measure();
        });
      }
      window.addEventListener('load', function(){
        measure();
        setTimeout(measure, 60);
        setTimeout(measure, 240);
      });
      setTimeout(measure, 80);
    })();
    </script>
    """

    private static let strictArtifactCSP = "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data: blob:; font-src data:;\">"
    private static let localAssetCSP = "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; script-src 'self' file: 'unsafe-inline'; style-src 'self' file: 'unsafe-inline'; img-src 'self' file: data: blob:; font-src 'self' file: data:;\">"

    static func build(kind: VisualWidgetKind, code: String, palette: OCWebPalette, isDark: Bool) -> String {
        switch kind {
        case .math:
            return buildMathHTML(code: code, palette: palette)
        case .mermaid:
            return buildMermaidHTML(code: code, palette: palette, isDark: isDark)
        case .svg:
            return buildSVGHTML(code: code, palette: palette)
        case .html:
            return buildArtifactHTML(code: code, palette: palette)
        }
    }

    private static func buildMathHTML(code: String, palette: OCWebPalette) -> String {
        let jsLiteral = encodeJSString(code.trimmingCharacters(in: .whitespacesAndNewlines))
        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=3.0">
        \(localAssetCSP)
        <link rel="stylesheet" href="../katex.min.css">
        <style>
          html, body { margin: 0; padding: 0; background: \(palette.codeBg); color: \(palette.textPrimary); overflow-x: auto; overflow-y: hidden; }
          #oc-root { padding: 14px 48px 14px 16px; display: flex; justify-content: center; min-width: min-content; box-sizing: border-box; font-size: 16px; }
          .katex-display { margin: 0.2em 0 !important; }
        </style>
        </head>
        <body>
        <div id="oc-root"></div>
        <script src="../katex.min.js"></script>
        \(heightScript)
        <script>
        (function(){
          try {
            if (typeof katex === 'undefined') { window.__ocError('KaTeX unavailable'); return; }
            var root = document.getElementById('oc-root');
            katex.render(\(jsLiteral), root, { displayMode: true, throwOnError: false, strict: 'ignore', trust: false });
            if (document.fonts && document.fonts.ready) {
              document.fonts.ready.then(function(){ if (window.__ocMeasure) window.__ocMeasure(); });
            }
            if (window.__ocMeasure) window.__ocMeasure();
          } catch (e) {
            if (window.__ocError) window.__ocError(e && e.message ? e.message : 'LaTeX error');
          }
        })();
        </script>
        </body>
        </html>
        """
    }

    private static func buildMermaidHTML(code: String, palette: OCWebPalette, isDark: Bool) -> String {
        let jsLiteral = encodeJSString(code.trimmingCharacters(in: .whitespacesAndNewlines))
        let themeName = isDark ? "dark" : "default"
        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=4.0">
        \(localAssetCSP)
        <style>
          html, body { margin: 0; padding: 0; background: \(palette.codeBg); color: \(palette.textPrimary); overflow-x: auto; }
          #oc-root { padding: 16px; display: flex; justify-content: center; align-items: center; min-height: 80px; box-sizing: border-box; }
          #oc-root svg { max-width: 100%; height: auto; }
        </style>
        </head>
        <body>
        <div id="oc-root"></div>
        <script src="../mermaid.min.js"></script>
        \(heightScript)
        <script>
        (async function(){
          try {
            if (typeof mermaid === 'undefined') { window.__ocError('Mermaid unavailable'); return; }
            mermaid.initialize({
              startOnLoad: false,
              securityLevel: 'strict',
              theme: '\(themeName)',
              themeVariables: {
                background: 'transparent',
                primaryColor: '\(palette.bgTile)',
                primaryTextColor: '\(palette.textPrimary)',
                primaryBorderColor: '\(palette.divider)',
                lineColor: '\(palette.textMuted)',
                secondaryColor: '\(palette.bgElevated)',
                tertiaryColor: '\(palette.bgCanvas)',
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
            if (window.__ocError) window.__ocError(e && e.message ? e.message : 'Diagram error');
          }
        })();
        </script>
        </body>
        </html>
        """
    }

    private static func buildSVGHTML(code: String, palette: OCWebPalette) -> String {
        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=4.0">
        \(strictArtifactCSP)
        <style>
          html, body { margin: 0; padding: 0; background: \(palette.codeBg); color: \(palette.textPrimary); }
          #oc-root { padding: 14px; display: flex; justify-content: center; align-items: center; box-sizing: border-box; }
          #oc-root svg { max-width: 100%; height: auto; display: block; }
        </style>
        </head>
        <body>
        <div id="oc-root">\(code)</div>
        \(heightScript)
        </body>
        </html>
        """
    }

    private static func buildArtifactHTML(code: String, palette: OCWebPalette) -> String {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.prefix(40).lowercased()
        let baseVars = """
        <style>
          :root {
            --bg-canvas: \(palette.bgCanvas);
            --bg-tile: \(palette.bgTile);
            --bg-elevated: \(palette.bgElevated);
            --text-primary: \(palette.textPrimary);
            --text-muted: \(palette.textMuted);
            --accent: \(palette.accent);
            --divider: \(palette.divider);
          }
        </style>
        """

        if lower.hasPrefix("<!doctype html") || lower.hasPrefix("<html") {
            var doc = trimmed
            if let headOpen = doc.range(of: "<head\\b[^>]*>", options: [.regularExpression, .caseInsensitive]) {
                let cspBlock = "\n\(strictArtifactCSP)\n"
                if doc.range(of: "</head>", options: .caseInsensitive) != nil {
                    doc.insert(contentsOf: cspBlock, at: headOpen.upperBound)
                    if let headClose = doc.range(of: "</head>", options: .caseInsensitive) {
                        doc.insert(contentsOf: "\n\(baseVars)\n", at: headClose.lowerBound)
                    }
                } else {
                    doc.insert(contentsOf: "\(cspBlock)\(baseVars)\n", at: headOpen.upperBound)
                }
            } else if let headClose = doc.range(of: "</head>", options: .caseInsensitive) {
                doc.insert(contentsOf: "\n\(strictArtifactCSP)\n\(baseVars)\n", at: headClose.lowerBound)
            } else {
                doc = "\(strictArtifactCSP)\n\(baseVars)\n" + doc
            }
            if let bodyClose = doc.range(of: "</body>", options: .caseInsensitive) {
                doc.insert(contentsOf: "\n\(heightScript)\n", at: bodyClose.lowerBound)
            } else {
                doc += "\n\(heightScript)"
            }
            return doc
        }

        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1.0">
        \(strictArtifactCSP)
        \(baseVars)
        <style>
          html, body {
            margin: 0;
            padding: 14px;
            background: \(palette.codeBg);
            color: \(palette.textPrimary);
            font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", sans-serif;
            line-height: 1.5;
            box-sizing: border-box;
          }
          a { color: \(palette.link); }
        </style>
        </head>
        <body>
        <div id="oc-root">\(trimmed)</div>
        \(heightScript)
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
