import SwiftUI
import UIKit

struct SettingsSheetView: View {
    @Bindable var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    @State private var dbSizeBytes: Int64 = 0
    @State private var previewSizeBytes: Int64 = 0
    @State private var isTestingConnection: Bool = false
    @State private var connectionStatusText: String?
    @State private var isSignOutConfirmPresented: Bool = false

    private var chatModels: [ModelItem] {
        appState.models.filter { $0.enabled && $0.type == "chat" }
    }

    private var appVersionString: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }

    var body: some View {
        NavigationStack {
            List {
                accountSection
                appearanceSection
                behaviorSection
                notificationsSection
                devicesSection
                storageSection
                aboutSection
                signOutSection
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .task {
                await refreshStorageSizes()
            }
            .confirmationDialog("确认退出登录？", isPresented: $isSignOutConfirmPresented, titleVisibility: .visible) {
                Button("退出并保留本地缓存", role: .destructive) {
                    Task { await appState.signOut(clearLocalCache: false) }
                }
                Button("退出并清除本地缓存", role: .destructive) {
                    Task { await appState.signOut(clearLocalCache: true) }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("退出后可切换其他 LobeHub 服务器重新登录。")
            }
        }
    }

    // MARK: - Sections
    private var accountSection: some View {
        Section("账号与服务器") {
            if let user = appState.currentUser {
                VStack(alignment: .leading, spacing: 2) {
                    Text(user.displayName)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                    if let email = user.email, !email.isEmpty {
                        Text(email)
                            .font(.system(size: 13))
                            .foregroundStyle(theme.textMuted)
                    }
                }
                .padding(.vertical, 2)
            }
            LabeledContent("服务器") {
                Text(appState.currentServerURL.isEmpty ? "未配置" : appState.currentServerURL)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
            }
            Button {
                Task { await testConnection() }
            } label: {
                HStack {
                    Text("测试连接")
                    Spacer()
                    if isTestingConnection {
                        ProgressView().scaleEffect(0.75)
                    } else if let status = connectionStatusText {
                        Text(status)
                            .font(.system(size: 13))
                            .foregroundStyle(status.contains("正常") ? theme.statusCompleted : theme.statusError)
                    }
                }
            }
            .disabled(isTestingConnection)
        }
    }

    private var appearanceSection: some View {
        Section("外观") {
            VStack(alignment: .leading, spacing: 10) {
                Text("主题风格")
                    .font(.system(size: 14))
                HStack(spacing: 10) {
                    themeSwatchCard(preset: .porcelain, title: "Porcelain", subtitle: "暖纸 × 曜石")
                    themeSwatchCard(preset: .studio, title: "Studio", subtitle: "冷瓷 × 石墨")
                }
            }
            .padding(.vertical, 4)

            Picker("外观模式", selection: Binding(
                get: { appState.settings.appearanceMode },
                set: { mode in appState.updateSettings { $0.appearanceMode = mode } }
            )) {
                Text("跟随系统").tag(AppearanceMode.system)
                Text("浅色").tag(AppearanceMode.light)
                Text("深色").tag(AppearanceMode.dark)
            }

            Picker("代码字号", selection: Binding(
                get: { appState.settings.codeFontScale },
                set: { scale in appState.updateSettings { $0.codeFontScale = scale } }
            )) {
                Text("紧凑").tag(CodeFontScale.compact)
                Text("标准").tag(CodeFontScale.standard)
                Text("大号").tag(CodeFontScale.large)
            }

            Toggle("触感反馈", isOn: Binding(
                get: { appState.settings.hapticsEnabled },
                set: { val in appState.updateSettings { $0.hapticsEnabled = val } }
            ))
        }
    }

    private func themeSwatchCard(preset: ThemePreset, title: String, subtitle: String) -> some View {
        let isSelected = appState.settings.themePreset == preset
        let lightTheme = AppTheme.resolve(preset: preset, colorScheme: .light)
        let darkTheme = AppTheme.resolve(preset: preset, colorScheme: .dark)
        return Button {
            appState.updateSettings { $0.themePreset = preset }
            appState.hapticSelectionNonce &+= 1
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 0) {
                    lightTheme.bgCanvas
                        .overlay(Circle().fill(lightTheme.accentPrimary).frame(width: 12, height: 12))
                    darkTheme.bgCanvas
                        .overlay(Circle().fill(darkTheme.accentPrimary).frame(width: 12, height: 12))
                }
                .frame(height: 36)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(theme.divider, lineWidth: 0.5)
                )
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.textMuted)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? theme.selectionFill : theme.bgTile, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(isSelected ? theme.accentPrimary : Color.clear, lineWidth: 1.5)
            )
        }
        .buttonStyle(.plain)
    }

    private var behaviorSection: some View {
        Section("模型与行为") {
            Picker("默认对话模型", selection: Binding(
                get: { appState.settings.preferredModelId ?? "" },
                set: { newId in
                    let match = chatModels.first(where: { $0.id == newId })
                    appState.updateSettings { s in
                        s.preferredModelId = newId.isEmpty ? nil : newId
                        s.preferredProviderId = match?.providerId
                    }
                }
            )) {
                Text("跟随助手默认").tag("")
                ForEach(chatModels) { model in
                    Text("\(model.displayName) (\(model.providerId))").tag(model.id)
                }
            }

            Picker("快速命名/辅助模型", selection: Binding(
                get: { appState.settings.fastModelOverrideId ?? "" },
                set: { newId in
                    let match = chatModels.first(where: { $0.id == newId })
                    appState.updateSettings { s in
                        s.fastModelOverrideId = newId.isEmpty ? nil : newId
                        s.fastProviderOverrideId = match?.providerId
                    }
                }
            )) {
                Text("自动选择 (推荐)").tag("")
                ForEach(chatModels) { model in
                    Text("\(model.displayName) (\(model.providerId))").tag(model.id)
                }
            }

            Toggle("自动根据首句即时命名", isOn: Binding(
                get: { appState.settings.autoNameTopics },
                set: { val in appState.updateSettings { $0.autoNameTopics = val } }
            ))

            Toggle("终端界面保持常亮", isOn: Binding(
                get: { appState.settings.keepAwakeInTerminal },
                set: { val in appState.updateSettings { $0.keepAwakeInTerminal = val } }
            ))
        }
    }

    private var notificationsSection: some View {
        Section {
            Toggle("后台完成时本地通知", isOn: Binding(
                get: { appState.settings.notifyOnCompletion },
                set: { enabled in
                    if enabled {
                        Task {
                            let granted = await appState.requestNotificationPermission()
                            appState.updateSettings { $0.notifyOnCompletion = granted }
                            if !granted {
                                appState.showToast("请在系统设置中开启通知权限", isError: true)
                            }
                        }
                    } else {
                        appState.updateSettings { $0.notifyOnCompletion = false }
                    }
                }
            ))
        } footer: {
            Text("自签名版本使用系统本地通知，无需付费开发者 APNs 推送证书。")
        }
    }

    private var devicesSection: some View {
        Section("远程设备") {
            NavigationLink {
                DevicesSheetView(appState: appState)
            } label: {
                LabeledContent("已注册设备") {
                    Text("\(appState.devices.filter(\.online).count) 在线 / 共 \(appState.devices.count)")
                        .foregroundStyle(theme.textSecondary)
                        .monospacedDigit()
                }
            }
        }
    }

    private var storageSection: some View {
        Section("存储与离线缓存") {
            LabeledContent("本地数据库", value: Formatters.byteCount(dbSizeBytes))
            LabeledContent("文件预览缓存", value: Formatters.byteCount(previewSizeBytes))
            LabeledContent("已缓存对话数", value: "\(appState.topics.count)")
            Button("清除缓存") {
                Task {
                    await appState.clearOfflineCache()
                    await refreshStorageSizes()
                }
            }
            .foregroundStyle(theme.statusError)
        }
    }

    private var aboutSection: some View {
        Section("关于与诊断") {
            LabeledContent("版本", value: appVersionString)
            NavigationLink("查看脱敏诊断日志") {
                DiagnosticsSheetView(appState: appState)
            }
        }
    }

    private var signOutSection: some View {
        Section {
            Button(role: .destructive) {
                isSignOutConfirmPresented = true
            } label: {
                Text("切换服务器 / 退出登录")
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
    }

    private func refreshStorageSizes() async {
        if let db = appState.database {
            dbSizeBytes = await db.databaseSizeBytes()
        }
        previewSizeBytes = appState.files.previewCacheSizeBytes()
    }

    private func testConnection() async {
        isTestingConnection = true
        connectionStatusText = nil
        defer { isTestingConnection = false }
        let ok = (try? await appState.authService.checkServerHealth(serverURL: appState.currentServerURL)) ?? false
        connectionStatusText = ok ? "连接正常" : "无法访问"
    }
}
