import SwiftUI

struct SignInView: View {
    @Bindable var appState: AppState
    @Environment(\.appTheme) private var theme

    @State private var authMode: AuthMode = .signIn
    @State private var serverURLInput: String = ""
    @State private var displayName: String = ""
    @State private var email: String = ""
    @State private var password: String = ""
    @State private var confirmPassword: String = ""
    @State private var showPassword: Bool = false
    @State private var isSubmitting: Bool = false
    @State private var isCheckingServer: Bool = false
    @State private var serverReachable: Bool?
    @State private var lastVerifiedURL: String = ""
    @State private var errorMessage: String?
    @State private var retryStatus: String?
    @State private var verifyServerTask: Task<Void, Never>?
    @State private var isWebLoginPresented: Bool = false
    @State private var normalizedWebLoginURL: String = ""
    @FocusState private var focusedField: Field?

    private enum AuthMode: String, Hashable, CaseIterable, Identifiable {
        case signIn, signUp
        var id: String { rawValue }
        var title: String {
            switch self {
            case .signIn: return "邮箱登录"
            case .signUp: return "邮箱注册"
            }
        }
    }

    private enum Field { case server, name, email, password, confirmPassword }

    var body: some View {
        ZStack {
            theme.bgCanvas.ignoresSafeArea()
            theme.ambientGlow.ignoresSafeArea().allowsHitTesting(false)

            ScrollView {
                VStack(spacing: 22) {
                    Spacer(minLength: 44)
                    headerSection
                    modeSwitcher
                    formCard
                    actionsSection
                    statusSlot
                    footnoteSection
                    Spacer(minLength: 28)
                }
                .padding(.horizontal, 24)
                .frame(maxWidth: 440)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .background(KeyboardDismissTapInstaller().allowsHitTesting(false))
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if focusedField != nil {
                    Spacer()
                    Button {
                        focusedField = nil
                        dismissGlobalKeyboard()
                    } label: {
                        Label("收起", systemImage: "keyboard.chevron.compact.down")
                            .font(.system(size: 14, weight: .medium))
                    }
                }
            }
        }
        .onAppear {
            if serverURLInput.isEmpty && !appState.currentServerURL.isEmpty {
                serverURLInput = appState.currentServerURL
            }
        }
        .onDisappear {
            verifyServerTask?.cancel()
            verifyServerTask = nil
        }
        .onChange(of: focusedField) { oldField, newField in
            if oldField == .server && newField != .server {
                let trimmed = serverURLInput.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty && trimmed != lastVerifiedURL && !isCheckingServer {
                    startVerifyServer()
                }
            }
        }
        .sheet(isPresented: $isWebLoginPresented) {
            WebLoginSheet(
                serverURL: normalizedWebLoginURL,
                onCookiesCaptured: { cookies in
                    isWebLoginPresented = false
                    Task { await handleWebCookies(cookies) }
                },
                onCancel: {
                    isWebLoginPresented = false
                }
            )
        }
    }

    private var headerSection: some View {
        VStack(spacing: 16) {
            BrandBadge(size: 62, cornerRadius: 18)
            VStack(spacing: 6) {
                Text("LobeChamber")
                    .font(OCTypography.displayEmpty)
                    .tracking(-0.4)
                    .foregroundStyle(theme.textPrimary)
                Text(authMode == .signIn ? "使用已授权邮箱登录你的工作台" : "仅支持管理员在后台授权的邮箱注册")
                    .font(.system(size: 14))
                    .foregroundStyle(theme.textMuted)
            }
        }
    }

    private var modeSwitcher: some View {
        SegmentedPill(options: AuthMode.allCases, selection: $authMode) { $0.title }
            .onChange(of: authMode) { _, _ in
                errorMessage = nil
                password = ""
                confirmPassword = ""
            }
    }

    private var formCard: some View {
        VStack(spacing: 0) {
            serverRow
            if authMode == .signUp {
                OCHairline().padding(.leading, 46)
                nameRow
            }
            OCHairline().padding(.leading, 46)
            emailRow
            OCHairline().padding(.leading, 46)
            passwordRow
            if authMode == .signUp {
                OCHairline().padding(.leading, 46)
                confirmPasswordRow
            }
        }
        .ocSurfaceRaised(cornerRadius: 18, isFocused: focusedField != nil)
        .animation(OCMotion.layout, value: focusedField)
        .animation(OCMotion.layout, value: authMode)
    }

    private var nameRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "person")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(focusedField == .name ? theme.accentPrimary : theme.textMuted)
                .frame(width: 22)
            TextField("昵称（可选）", text: $displayName)
                .textContentType(.name)
                .submitLabel(.next)
                .focused($focusedField, equals: .name)
                .font(.system(size: 15))
                .foregroundStyle(theme.textPrimary)
                .onSubmit { focusedField = .email }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 52)
    }

    private var serverRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "globe")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(focusedField == .server ? theme.accentPrimary : theme.textMuted)
                .frame(width: 22)
            TextField("https://your-lobehub.example.com", text: $serverURLInput)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textContentType(.URL)
                .submitLabel(.next)
                .focused($focusedField, equals: .server)
                .font(.system(size: 15))
                .foregroundStyle(theme.textPrimary)
                .onSubmit {
                    focusedField = .email
                    startVerifyServer()
                }
                .onChange(of: serverURLInput) { _, newValue in
                    if newValue.trimmingCharacters(in: .whitespacesAndNewlines) != lastVerifiedURL {
                        serverReachable = nil
                    }
                }
            serverReachabilityBadge
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 52)
    }

    @ViewBuilder
    private var serverReachabilityBadge: some View {
        if isCheckingServer {
            ProgressView()
                .scaleEffect(0.7)
                .frame(width: 24, height: 24)
        } else if let reachable = serverReachable {
            if reachable {
                HStack(spacing: 4) {
                    Circle()
                        .fill(theme.statusCompleted)
                        .frame(width: 5.5, height: 5.5)
                    Text("可用")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(theme.statusCompleted)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(theme.statusCompletedBg, in: Capsule())
            } else {
                Button {
                    startVerifyServer()
                } label: {
                    HStack(spacing: 3) {
                        Circle()
                            .fill(theme.statusError)
                            .frame(width: 5.5, height: 5.5)
                        Text("不可达")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(theme.statusError)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(theme.statusErrorBg, in: Capsule())
                }
                .buttonStyle(OCTactileButtonStyle())
                .accessibilityLabel("重新检测服务器")
            }
        } else if !serverURLInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Button {
                startVerifyServer()
            } label: {
                Text("检测")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(theme.textMuted)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(theme.bgTile, in: Capsule())
            }
            .buttonStyle(OCTactileButtonStyle())
        }
    }

    private var emailRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "envelope")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(focusedField == .email ? theme.accentPrimary : theme.textMuted)
                .frame(width: 22)
            TextField("邮箱", text: $email)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textContentType(.username)
                .submitLabel(.next)
                .focused($focusedField, equals: .email)
                .font(.system(size: 15))
                .foregroundStyle(theme.textPrimary)
                .onSubmit { focusedField = .password }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 52)
    }

    private var passwordRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(focusedField == .password ? theme.accentPrimary : theme.textMuted)
                .frame(width: 22)
            Group {
                if showPassword {
                    TextField("密码", text: $password)
                } else {
                    SecureField("密码", text: $password)
                }
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .textContentType(authMode == .signIn ? .password : .newPassword)
            .submitLabel(authMode == .signIn ? .go : .next)
            .focused($focusedField, equals: .password)
            .font(.system(size: 15))
            .foregroundStyle(theme.textPrimary)
            .onSubmit {
                if authMode == .signUp {
                    focusedField = .confirmPassword
                } else {
                    Task { await submitAuth() }
                }
            }

            Button {
                showPassword.toggle()
            } label: {
                Image(systemName: showPassword ? "eye.slash" : "eye")
                    .font(.system(size: 14))
                    .foregroundStyle(theme.textMuted)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showPassword ? "隐藏密码" : "显示密码")
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 52)
    }

    private var confirmPasswordRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.rotation")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(focusedField == .confirmPassword ? theme.accentPrimary : theme.textMuted)
                .frame(width: 22)
            Group {
                if showPassword {
                    TextField("确认密码", text: $confirmPassword)
                } else {
                    SecureField("确认密码", text: $confirmPassword)
                }
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .textContentType(.newPassword)
            .submitLabel(.go)
            .focused($focusedField, equals: .confirmPassword)
            .font(.system(size: 15))
            .foregroundStyle(theme.textPrimary)
            .onSubmit { Task { await submitAuth() } }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 52)
    }

    private var actionsSection: some View {
        VStack(spacing: 14) {
            Button {
                Task { await submitAuth() }
            } label: {
                ZStack {
                    HStack(spacing: 6) {
                        Text(authMode == .signIn ? "登录" : "注册并登录")
                            .font(.system(size: 15.5, weight: .semibold))
                        Image(systemName: "arrow.right")
                            .font(.system(size: 13.5, weight: .semibold))
                    }
                    .opacity(isSubmitting ? 0 : 1)
                    if isSubmitting {
                        ProgressView()
                            .tint(theme.accentPrimaryFg)
                    }
                }
                .foregroundStyle(theme.accentPrimaryFg)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(
                    canSubmit ? theme.accentPrimary : theme.accentPrimary.opacity(0.45),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .shadow(
                    color: canSubmit ? theme.accentPrimary.opacity(theme.isDark ? 0.28 : 0.22) : .clear,
                    radius: 10,
                    x: 0,
                    y: 4
                )
            }
            .buttonStyle(OCTactileButtonStyle())
            .disabled(!canSubmit || isSubmitting)

            HStack(spacing: 10) {
                OCHairline()
                Text("或")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.textSeparator)
                OCHairline()
            }

            Button {
                openWebLogin()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "safari")
                        .font(.system(size: 14))
                    Text("使用网页登录（备用）")
                        .font(.system(size: 14, weight: .medium))
                }
                .foregroundStyle(theme.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 46)
                .ocSurfaceButton(cornerRadius: 14)
            }
            .buttonStyle(OCTactileButtonStyle())
            .disabled(isSubmitting)
        }
    }

    private var statusSlot: some View {
        Group {
            if let errorMessage {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 14.5))
                        .foregroundStyle(theme.statusError)
                        .padding(.top, 1)
                    Text(errorMessage)
                        .font(.system(size: 13))
                        .lineSpacing(3)
                        .foregroundStyle(theme.textPrimary)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    if canSubmit && !isSubmitting {
                        Button("重试") {
                            Task { await submitAuth() }
                        }
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(theme.statusError)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(theme.bgElevated.opacity(0.85), in: Capsule())
                        .buttonStyle(OCTactileButtonStyle())
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(theme.statusErrorBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .transition(.opacity.combined(with: .move(edge: .top)))
            } else if isSubmitting, let retryStatus {
                HStack(spacing: 8) {
                    ProgressView()
                        .scaleEffect(0.75)
                        .tint(theme.accentPrimary)
                    Text(retryStatus)
                        .font(.system(size: 12.5))
                        .foregroundStyle(theme.textMuted)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(theme.bgTile, in: Capsule())
                .transition(.opacity)
            } else {
                Color.clear.frame(height: 1)
            }
        }
        .frame(minHeight: 44)
        .animation(OCMotion.popup, value: errorMessage)
        .animation(OCMotion.popup, value: retryStatus)
    }

    private var footnoteSection: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "lock.shield")
                .font(.system(size: 12))
                .foregroundStyle(theme.textMuted)
                .padding(.top, 1)
            Text("会话凭据与服务器地址仅保存在本机钥匙串中，不会硬编码或上传至第三方。")
                .font(.system(size: 12))
                .foregroundStyle(theme.textMuted)
                .multilineTextAlignment(.leading)
        }
        .padding(.horizontal, 8)
    }

    private var canSubmit: Bool {
        let baseOk = !serverURLInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !password.isEmpty
        if authMode == .signUp {
            return baseOk && !confirmPassword.isEmpty
        }
        return baseOk
    }

    private func startVerifyServer() {
        verifyServerTask?.cancel()
        verifyServerTask = Task { await verifyServer() }
    }

    private func verifyServer() async {
        let raw = serverURLInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        guard let normalized = try? appState.authService.normalizeServerURL(raw) else {
            serverReachable = false
            return
        }
        isCheckingServer = true
        defer { isCheckingServer = false }
        let ok = (try? await appState.authService.checkServerHealth(serverURL: normalized)) ?? false
        guard !Task.isCancelled else { return }
        lastVerifiedURL = normalized
        serverURLInput = normalized
        serverReachable = ok
    }

    private func submitAuth() async {
        verifyServerTask?.cancel()
        verifyServerTask = nil
        focusedField = nil
        errorMessage = nil
        retryStatus = nil
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        if authMode == .signUp {
            if password.count < 8 {
                errorMessage = "密码长度至少需要 8 位。"
                appState.hapticErrorNonce &+= 1
                return
            }
            if password != confirmPassword {
                errorMessage = "两次输入的密码不一致。"
                appState.hapticErrorNonce &+= 1
                return
            }
        }
        isSubmitting = true
        defer {
            isSubmitting = false
            retryStatus = nil
        }

        let handleRetry: @Sendable (Int, Int) -> Void = { attempt, maxRetries in
            Task { @MainActor in
                retryStatus = "正在建立安全连接，自动重试中 (\(attempt)/\(maxRetries))…"
            }
        }

        do {
            let normalized = try appState.authService.normalizeServerURL(serverURLInput)
            lastVerifiedURL = normalized
            serverURLInput = normalized
            let user: AuthUser
            if authMode == .signUp {
                user = try await appState.authService.signUpEmail(
                    serverURL: normalized,
                    email: trimmedEmail,
                    password: password,
                    name: displayName,
                    onRetry: handleRetry
                )
            } else {
                user = try await appState.authService.signInEmail(
                    serverURL: normalized,
                    email: trimmedEmail,
                    password: password,
                    onRetry: handleRetry
                )
            }
            retryStatus = nil
            serverReachable = true
            password = ""
            confirmPassword = ""
            await appState.completeSignIn(user: user, serverURL: normalized)
        } catch {
            errorMessage = SignInErrorFormatter.describe(error: error)
            appState.hapticErrorNonce &+= 1
        }
    }

    private func openWebLogin() {
        focusedField = nil
        errorMessage = nil
        do {
            let normalized = try appState.authService.normalizeServerURL(serverURLInput)
            serverURLInput = normalized
            normalizedWebLoginURL = normalized
            isWebLoginPresented = true
        } catch {
            errorMessage = "请先输入有效的服务器地址（例如 https://your-lobehub.example.com）"
        }
    }

    private func handleWebCookies(_ cookies: [HTTPCookie]) async {
        errorMessage = nil
        isSubmitting = true
        defer { isSubmitting = false }
        do {
            let user = try await appState.authService.importWebCookies(
                serverURL: normalizedWebLoginURL,
                cookies: cookies
            )
            await appState.completeSignIn(user: user, serverURL: normalizedWebLoginURL)
        } catch {
            errorMessage = "网页登录导入会话失败：\(SignInErrorFormatter.describe(error: error))"
            appState.hapticErrorNonce &+= 1
        }
    }
}

enum SignInErrorFormatter {
    static func describe(error: Error) -> String {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorSecureConnectionFailed:
                return "TLS 安全连接失败（握手被中断），请检查服务器 HTTPS 配置或网络环境后重试。"
            case NSURLErrorServerCertificateUntrusted,
                 NSURLErrorServerCertificateHasBadDate,
                 NSURLErrorServerCertificateHasUnknownRoot,
                 NSURLErrorServerCertificateNotYetValid:
                return "HTTPS 证书校验失败，请确认服务器证书有效，或改用「使用网页登录」。"
            case NSURLErrorAppTransportSecurityRequiresSecureConnection:
                return "系统安全策略拦截了明文 HTTP 请求，请使用 HTTPS 地址。"
            case NSURLErrorTimedOut:
                return "连接服务器超时，请检查网络或服务器地址后重试。"
            case NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed:
                return "无法解析或连接服务器，请检查域名、端口与网络状态。"
            case NSURLErrorNetworkConnectionLost:
                return "网络连接意外中断，请点击重试。"
            case NSURLErrorNotConnectedToInternet, NSURLErrorDataNotAllowed:
                return "当前无网络连接，请检查 Wi-Fi 或蜂窝数据。"
            default:
                break
            }
        }
        return describe(message: error.localizedDescription)
    }

    static func describe(message: String) -> String {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "网络请求失败，请稍后重试。" }
        let lower = trimmed.lowercased()
        if lower.contains("ssl error") || lower.contains("secure connection") || lower.contains("-1200") {
            return "TLS 安全连接失败（握手被中断），请检查服务器 HTTPS 配置或网络环境后重试。"
        }
        if lower.contains("certificate") || lower.contains("tls") && lower.contains("trust") {
            return "HTTPS 证书校验失败，请确认服务器证书有效，或改用「使用网页登录」。"
        }
        if lower.contains("app transport security") || lower.contains("-1022") {
            return "系统安全策略拦截了明文 HTTP 请求，请使用 HTTPS 地址。"
        }
        if lower.contains("timed out") || lower.contains("-1001") {
            return "连接服务器超时，请检查网络或服务器地址后重试。"
        }
        if lower.contains("network connection was lost") || lower.contains("-1005") {
            return "网络连接意外中断，请点击重试。"
        }
        if lower.contains("could not connect") || lower.contains("cannot find host") || lower.contains("hostname could not be found") {
            return "无法解析或连接服务器，请检查域名、端口与网络状态。"
        }
        return trimmed
    }
}
