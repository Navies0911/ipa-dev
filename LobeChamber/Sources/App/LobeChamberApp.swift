import SwiftUI
import UserNotifications

final class AppNotificationDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    var onSelectTopic: (@Sendable (String) -> Void)?

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        if let topicId = response.notification.request.content.userInfo["topicId"] as? String,
           !topicId.isEmpty {
            onSelectTopic?(topicId)
        }
    }
}

@main
struct LobeChamberApp: App {
    @StateObject private var appState = AppState()
    @Environment(\.scenePhase) private var scenePhase
    private let notificationDelegate = AppNotificationDelegate()

    init() {
        UNUserNotificationCenter.current().delegate = notificationDelegate
    }

    var body: some Scene {
        WindowGroup {
            ThemeRootContainer(appState: appState)
                .preferredColorScheme(preferredScheme(for: appState.settings.appearanceMode))
                .task {
                    let state = appState
                    notificationDelegate.onSelectTopic = { topicId in
                        Task { @MainActor in
                            await state.selectTopic(topicId: topicId)
                        }
                    }
                    await appState.bootstrap()
                }
                .ocOnChange(of: scenePhase) { newPhase in
                    appState.handleScenePhaseChange(newPhase)
                }
                .onOpenURL { url in
                    appState.handleDeepLink(url)
                }
        }
    }

    private func preferredScheme(for mode: AppearanceMode) -> ColorScheme? {
        switch mode {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

private struct ThemeRootContainer: View {
    @ObservedObject var appState: AppState
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let theme = AppTheme.resolve(preset: appState.settings.themePreset, colorScheme: colorScheme)
        RootContentView(appState: appState)
            .environment(\.appTheme, theme)
            .tint(theme.accentPrimary)
    }
}

private struct RootContentView: View {
    @ObservedObject var appState: AppState
    @Environment(\.appTheme) private var theme

    var body: some View {
        Group {
            switch appState.authPhase {
            case .checking:
                checkingView
            case .signedOut:
                SignInView(appState: appState)
            case .signedIn:
                RootShellView(appState: appState)
            case .connectionError(let message):
                connectionErrorView(message: message)
            }
        }
        .background(theme.bgCanvas.ignoresSafeArea())
        .animation(OCMotion.layout, value: appState.authPhaseKey)
    }

    private var checkingView: some View {
        ZStack {
            theme.bgCanvas.ignoresSafeArea()
            theme.ambientGlow.ignoresSafeArea().allowsHitTesting(false)
            VStack(spacing: 16) {
                BrandBadge(size: 62, cornerRadius: 18)
                ProgressView()
                    .tint(theme.accentPrimary)
                Text("正在连接 Lotus Studio…")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(theme.textMuted)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func connectionErrorView(message: String) -> some View {
        ZStack {
            theme.bgCanvas.ignoresSafeArea()
            theme.ambientGlow.ignoresSafeArea().allowsHitTesting(false)
            VStack(spacing: 22) {
                BrandBadge(size: 58, cornerRadius: 17)
                VStack(spacing: 10) {
                    Text("无法连接服务器")
                        .font(.system(size: 20, weight: .semibold))
                        .tracking(-0.3)
                        .foregroundStyle(theme.textPrimary)
                    Text(SignInErrorFormatter.describe(message: message))
                        .font(.system(size: 13.5))
                        .foregroundStyle(theme.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(theme.statusErrorBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .padding(.horizontal, 24)
                }
                VStack(spacing: 10) {
                    Button {
                        Task { await appState.bootstrap() }
                    } label: {
                        Text("重试连接")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(theme.accentPrimaryFg)
                            .frame(maxWidth: 260, minHeight: 46)
                            .background(theme.accentPrimary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(OCTactileButtonStyle())
                    if appState.hasCachedSession {
                        Button {
                            appState.enterOfflineCachedMode()
                        } label: {
                            Text("进入离线缓存")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(theme.textPrimary)
                                .frame(maxWidth: 260, minHeight: 46)
                                .ocSurfaceButton(cornerRadius: 14)
                        }
                        .buttonStyle(OCTactileButtonStyle())
                    }
                    Button {
                        Task { await appState.signOut() }
                    } label: {
                        Text("切换服务器 / 退出登录")
                            .font(.system(size: 14))
                            .foregroundStyle(theme.textMuted)
                            .frame(minHeight: 36)
                            .padding(.top, 2)
                    }
                    .buttonStyle(OCTactileButtonStyle())
                }
            }
            .padding(.horizontal, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
