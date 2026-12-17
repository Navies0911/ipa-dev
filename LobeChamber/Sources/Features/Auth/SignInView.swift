import SwiftUI

struct SignInView: View {
    @Bindable var appState: AppState
    @Environment(\.appTheme) private var theme

    @State private var serverURLInput: String = ""
    @State private var email: String = ""
    @State private var password: String = ""
    @State private var showPassword: Bool = false
    @State private var isSubmitting: Bool = false
    @State private var isCheckingServer: Bool = false
    @State private var serverReachable: Bool?
    @State private var errorMessage: String?
    @State private var isWebLoginPresented: Bool = false
    @State private var normalizedWebLoginURL: String = ""
    @FocusState private var focusedField: Field?

    private enum Field { case server, email, password }

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                Spacer(minLength: 40)
                headerSection
                formCard
                actionsSection
                statusSlot
                footnoteSection
                Spacer(minLength: 24)
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: 440)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(theme.bgCanvas.ignoresSafeArea())
        .onAppear {
            if serverURLInput.isEmpty && !appState.currentServerURL.isEmpty {
                serverURLInput = appState.currentServerURL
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
        VStack(spacing: 14) {
            BrandMark(size: 56)
            VStack(spacing: 6) {
                Text("LobeChamber")
                    .font(.system(size: 26, weight: .semibold))
                    .tracking(-0.4)
                    .foregroundStyle(theme.textPrimary)
                Text("连接你的自托管 LobeHub 实例")
                    .font(.system(size: 14.5))
                    .foregroundStyle(theme.textMuted)
            }
        }
    }

    private var formCard: some View {
        VStack(spacing: 0) {
            serverRow
            Divider().overlay(theme.divider)
            emailRow
            Divider().overlay(theme.divider)
            passwordRow
        }
        .background(theme.bgElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .ocSurfaceRaised(cornerRadius: 16)
    }

    private var serverRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "globe")
                .font(.system(size: 15))
                .foregroundStyle(theme.textMuted)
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
                    Task { await verifyServer() }
                }
                .onChange(of: serverURLInput) { _, _ in
                    serverReachable = nil
                }
            if isCheckingServer {
                ProgressView().scaleEffect(0.75)
            } else if let reachable = serverReachable {
                Circle()
                    .fill(reachable ? theme.statusCompleted : theme.statusError)
                    .frame(width: 8, height: 8)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 50)
    }

    private var emailRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "envelope")
                .font(.system(size: 15))
                .foregroundStyle(theme.textMuted)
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
        .frame(minHeight: 50)
    }

    private var passwordRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock")
                .font(.system(size: 15))
                .foregroundStyle(theme.textMuted)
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
            .textContentType(.password)
            .submitLabel(.go)
            .focused($focusedField, equals: .password)
            .font(.system(size: 15))
            .foregroundStyle(theme.textPrimary)
            .onSubmit { Task { await submitSignIn() } }

            Button {
                showPassword.toggle()
            } label: {
                Image(systemName: showPassword ? "eye.slash" : "eye")
                    .font(.system(size: 14))
                    .foregroundStyle(theme.textMuted)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showPassword ? "隐藏密码" : "显示密码")
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 50)
    }

    private var actionsSection: some View {
        VStack(spacing: 12) {
            Button {
                Task { await submitSignIn() }
            } label: {
                ZStack {
                    Text("登录")
                        .font(.system(size: 15.5, weight: .semibold))
                        .opacity(isSubmitting ? 0 : 1)
                    if isSubmitting {
                        ProgressView()
                            .tint(theme.accentPrimaryFg)
                    }
                }
                .foregroundStyle(theme.accentPrimaryFg)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(
                    canSubmit ? theme.accentPrimary : theme.accentPrimary.opacity(0.45),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
            }
            .buttonStyle(.plain)
            .disabled(!canSubmit || isSubmitting)

            Button {
                openWebLogin()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "safari")
                        .font(.system(size: 14))
                    Text("使用网页登录（备用）")
                        .font(.system(size: 14, weight: .medium))
                }
                .foregroundStyle(theme.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .ocSurfaceButton(cornerRadius: 14)
            }
            .buttonStyle(.plain)
            .disabled(isSubmitting)
        }
    }

    private var statusSlot: some View {
        Group {
            if let errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(theme.statusError)
                    Text(errorMessage)
                        .font(.system(size: 13))
                        .foregroundStyle(theme.textPrimary)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(theme.statusErrorBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                Color.clear.frame(height: 20)
            }
        }
        .animation(OCMotion.popup, value: errorMessage)
    }

    private var footnoteSection: some View {
        Text("会话凭据与服务器地址仅保存在本机 iPhone 钥匙串中，不会硬编码或上传至第三方。")
            .font(.system(size: 12))
            .foregroundStyle(theme.textMuted)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 8)
    }

    private var canSubmit: Bool {
        !serverURLInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !password.isEmpty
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
        serverReachable = ok
    }

    private func submitSignIn() async {
        focusedField = nil
        errorMessage = nil
        isSubmitting = true
        defer { isSubmitting = false }

        do {
            let normalized = try appState.authService.normalizeServerURL(serverURLInput)
            serverURLInput = normalized
            let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
            let user = try await appState.authService.signInEmail(
                serverURL: normalized,
                email: trimmedEmail,
                password: password
            )
            serverReachable = true
            password = ""
            await appState.completeSignIn(user: user, serverURL: normalized)
        } catch {
            errorMessage = error.localizedDescription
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
            errorMessage = "网页登录导入会话失败：\(error.localizedDescription)"
            appState.hapticErrorNonce &+= 1
        }
    }
}
