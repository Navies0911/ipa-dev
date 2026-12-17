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
    @State private var appState = AppState()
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
                .onChange(of: scenePhase) { _, newPhase in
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
    @Bindable var appState: AppState
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let theme = AppTheme.resolve(preset: appState.settings.themePreset, colorScheme: colorScheme)
        RootContentView(appState: appState)
            .environment(\.appTheme, theme)
            .tint(theme.accentPrimary)
    }
}

private struct RootContentView: View {
    @Bindable var appState: AppState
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
        VStack(spacing: 16) {
            BrandMark(size: 52)
            ProgressView()
                .tint(theme.accentPrimary)
            Text("正在连接 LobeHub…")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(theme.textMuted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.bgCanvas.ignoresSafeArea())
    }

    private func connectionErrorView(message: String) -> some View {
        VStack(spacing: 20) {
            BrandMark(size: 48)
            VStack(spacing: 8) {
                Text("无法连接服务器")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                Text(message)
                    .font(.system(size: 14))
                    .foregroundStyle(theme.textMuted)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
            VStack(spacing: 10) {
                Button {
                    Task { await appState.bootstrap() }
                } label: {
                    Text("重试连接")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(theme.accentPrimaryFg)
                        .frame(maxWidth: 240, minHeight: 44)
                        .background(theme.accentPrimary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                if appState.hasCachedSession {
                    Button {
                        appState.enterOfflineCachedMode()
                    } label: {
                        Text("进入离线缓存")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(theme.textPrimary)
                            .frame(maxWidth: 240, minHeight: 44)
                            .ocSurfaceButton(cornerRadius: 12)
                    }
                }
                Button {
                    Task { await appState.signOut() }
                } label: {
                    Text("切换服务器 / 退出登录")
                        .font(.system(size: 14))
                        .foregroundStyle(theme.textMuted)
                        .padding(.top, 4)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.bgCanvas.ignoresSafeArea())
    }
}
