import Foundation
import SwiftUI
import WebKit

/// Fallback embedded browser sheet for OAuth/SSO/proxy sign-in flows.
/// Captures matching session cookies automatically when a new Better-Auth session token appears,
/// or on demand when the user taps "Use Session".
struct WebLoginSheet: View {
    @Environment(\.appTheme) private var theme

    let serverURL: String
    let onCookiesCaptured: ([HTTPCookie]) -> Void
    let onCancel: () -> Void

    @State private var progress: Double = 0
    @State private var isLoading = false
    @State private var reloadToken = UUID()
    @State private var captureToken = UUID()
    @State private var errorMessage: String?

    init(
        serverURL: String,
        onCookiesCaptured: @escaping ([HTTPCookie]) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.serverURL = serverURL
        self.onCookiesCaptured = onCookiesCaptured
        self.onCancel = onCancel
    }

    private var targetURL: URL? {
        let trimmed = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized = trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://")
            ? trimmed
            : "https://\(trimmed)"
        return URL(string: normalized)
    }

    private var hostLabel: String {
        targetURL?.host ?? "登录"
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if isLoading {
                    ProgressView(value: min(max(progress, 0.05), 1.0))
                        .progressViewStyle(.linear)
                        .tint(theme.accentPrimary)
                }

                if let errorMessage {
                    HStack(spacing: OCSpacing.xs) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                        Text(errorMessage)
                            .font(OCTypography.uiMicro)
                            .lineLimit(2)
                        Spacer()
                    }
                    .foregroundStyle(theme.statusError)
                    .padding(.horizontal, OCSpacing.md)
                    .padding(.vertical, OCSpacing.sm)
                    .background(theme.statusErrorBg)
                }

                if let targetURL {
                    WebLoginRepresentable(
                        targetURL: targetURL,
                        reloadToken: reloadToken,
                        captureToken: captureToken,
                        onProgress: { value, loading in
                            progress = value
                            isLoading = loading
                        },
                        onError: { message in
                            errorMessage = message
                        },
                        onCookiesCaptured: onCookiesCaptured
                    )
                    .ignoresSafeArea(edges: .bottom)
                } else {
                    OCContentUnavailableView(
                        "服务器地址无效",
                        systemImage: OCSymbols.networkSlash,
                        description: Text("请先输入有效的服务器地址。")
                    )
                }
            }
            .navigationTitle(hostLabel)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { onCancel() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        errorMessage = nil
                        reloadToken = UUID()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("重新加载")

                    Button("使用当前会话") {
                        OCHaptics.selection()
                        captureToken = UUID()
                    }
                    .fontWeight(.semibold)
                    .disabled(targetURL == nil)
                }
            }
        }
    }
}

private struct WebLoginRepresentable: UIViewRepresentable {
    let targetURL: URL
    let reloadToken: UUID
    let captureToken: UUID
    let onProgress: (Double, Bool) -> Void
    let onError: (String?) -> Void
    let onCookiesCaptured: ([HTTPCookie]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            targetHost: targetURL.host?.lowercased() ?? "",
            onProgress: onProgress,
            onError: onError,
            onCookiesCaptured: onCookiesCaptured
        )
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true

        context.coordinator.lastReloadToken = reloadToken
        context.coordinator.lastCaptureToken = captureToken
        context.coordinator.observe(webView: webView)
        context.coordinator.snapshotInitialSessionTokens(from: webView)
        config.websiteDataStore.httpCookieStore.add(context.coordinator)

        var request = URLRequest(url: targetURL)
        request.assumesHTTP3Capable = false
        webView.load(request)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.onProgress = onProgress
        context.coordinator.onError = onError
        context.coordinator.onCookiesCaptured = onCookiesCaptured

        if context.coordinator.lastReloadToken != reloadToken {
            context.coordinator.lastReloadToken = reloadToken
            if webView.url != nil {
                webView.reload()
            } else {
                var request = URLRequest(url: targetURL)
                request.assumesHTTP3Capable = false
                webView.load(request)
            }
        }

        if context.coordinator.lastCaptureToken != captureToken {
            context.coordinator.lastCaptureToken = captureToken
            context.coordinator.captureCookies(from: webView, force: true)
        }
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.websiteDataStore.httpCookieStore.remove(coordinator)
        coordinator.invalidateObservations()
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKHTTPCookieStoreObserver {
        let targetHost: String
        var onProgress: (Double, Bool) -> Void
        var onError: (String?) -> Void
        var onCookiesCaptured: ([HTTPCookie]) -> Void
        var lastReloadToken = UUID()
        var lastCaptureToken = UUID()

        private var progressObservation: NSKeyValueObservation?
        private var loadingObservation: NSKeyValueObservation?
        private var initialSessionTokens: Set<String> = []
        private var didSnapshotInitial = false
        private var didCapture = false

        private static let sessionCookieNames: Set<String> = [
            "__secure-better-auth.session_token",
            "better-auth.session_token"
        ]

        init(
            targetHost: String,
            onProgress: @escaping (Double, Bool) -> Void,
            onError: @escaping (String?) -> Void,
            onCookiesCaptured: @escaping ([HTTPCookie]) -> Void
        ) {
            self.targetHost = targetHost
            self.onProgress = onProgress
            self.onError = onError
            self.onCookiesCaptured = onCookiesCaptured
        }

        func observe(webView: WKWebView) {
            progressObservation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
                DispatchQueue.main.async {
                    self?.onProgress(view.estimatedProgress, view.isLoading)
                }
            }
            loadingObservation = webView.observe(\.isLoading, options: [.new]) { [weak self] view, _ in
                DispatchQueue.main.async {
                    self?.onProgress(view.estimatedProgress, view.isLoading)
                }
            }
        }

        func invalidateObservations() {
            progressObservation?.invalidate()
            progressObservation = nil
            loadingObservation?.invalidate()
            loadingObservation = nil
        }

        func snapshotInitialSessionTokens(from webView: WKWebView) {
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                guard let self else { return }
                let matching = self.matchingCookies(from: cookies)
                let tokens = matching
                    .filter { Self.sessionCookieNames.contains($0.name.lowercased()) }
                    .map(\.value)
                self.initialSessionTokens = Set(tokens)
                self.didSnapshotInitial = true
            }
        }

        func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
            guard didSnapshotInitial, !didCapture else { return }
            captureCookies(from: cookieStore, force: false)
        }

        func captureCookies(from webView: WKWebView, force: Bool) {
            captureCookies(from: webView.configuration.websiteDataStore.httpCookieStore, force: force)
        }

        func captureCookies(from cookieStore: WKHTTPCookieStore, force: Bool) {
            guard force || !didCapture else { return }
            cookieStore.getAllCookies { [weak self] cookies in
                guard let self else { return }
                let matching = self.matchingCookies(from: cookies)
                guard !matching.isEmpty else {
                    if force {
                        DispatchQueue.main.async {
                            self.onError("暂未检测到会话 Cookie，请完成登录后点击「使用当前会话」。")
                        }
                    }
                    return
                }

                let currentTokens = Set(
                    matching
                        .filter { Self.sessionCookieNames.contains($0.name.lowercased()) && !$0.value.isEmpty }
                        .map(\.value)
                )

                let hasNewSessionToken = !currentTokens.subtracting(self.initialSessionTokens).isEmpty
                if force || hasNewSessionToken {
                    self.didCapture = true
                    DispatchQueue.main.async {
                        self.onError(nil)
                        self.onCookiesCaptured(matching)
                    }
                }
            }
        }

        private func matchingCookies(from cookies: [HTTPCookie]) -> [HTTPCookie] {
            guard !targetHost.isEmpty else { return cookies }
            return cookies.filter { cookie in
                let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
                return targetHost == domain || targetHost.hasSuffix("." + domain)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.onError(nil)
            }
            captureCookies(from: webView, force: false)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            let nsError = error as NSError
            if nsError.code == NSURLErrorCancelled { return }
            DispatchQueue.main.async {
                self.onError(nsError.localizedDescription)
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            let nsError = error as NSError
            if nsError.code == NSURLErrorCancelled { return }
            DispatchQueue.main.async {
                self.onError(nsError.localizedDescription)
            }
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil {
                var request = navigationAction.request
                request.assumesHTTP3Capable = false
                webView.load(request)
            }
            return nil
        }
    }
}
