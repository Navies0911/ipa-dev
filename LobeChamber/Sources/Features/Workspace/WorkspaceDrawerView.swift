import SwiftUI
import UIKit

struct WorkspaceDrawerView: View {
    @ObservedObject var appState: AppState
    @Environment(\.appTheme) private var theme
    @State private var activeCwd: String = ""
    @State private var lastBoundDeviceId: String = ""

    private var device: DeviceItem? {
        appState.workspaceTargetDevice
    }

    private var candidateDirs: [String] {
        var seen = Set<String>()
        var dirs: [String] = []
        func appendIfNew(_ path: String?) {
            guard let p = path?.trimmingCharacters(in: .whitespacesAndNewlines), !p.isEmpty else { return }
            if seen.insert(p).inserted { dirs.append(p) }
        }
        if let dev = device {
            appendIfNew(dev.defaultCwd)
            for wd in dev.workingDirs { appendIfNew(wd.path) }
            for list in appState.workingDirsByProject.values {
                for pwd in list where pwd.deviceId == dev.deviceId {
                    appendIfNew(pwd.path)
                }
            }
        }
        return dirs
    }

    private var candidateDirsKey: String {
        candidateDirs.joined(separator: "\0")
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            deviceAndDirBar
            OCHairline()
            contentBody
        }
        .background(theme.bgSidebar.ignoresSafeArea())
        .onAppear {
            syncCwdForCurrentDevice(forceReset: activeCwd.isEmpty)
        }
        .ocOnChange(of: device?.deviceId ?? "") { newId in
            guard newId != lastBoundDeviceId else { return }
            syncCwdForCurrentDevice(forceReset: true)
        }
        .ocOnChange(of: candidateDirsKey) { _ in
            if activeCwd.isEmpty || (!candidateDirs.isEmpty && !candidateDirs.contains(activeCwd)) {
                syncCwdForCurrentDevice(forceReset: false)
            }
        }
    }

    private var headerBar: some View {
        MobileHeaderBar(backgroundColor: theme.bgSidebar, centerAlignment: .center) {
            Button {
                withAnimation(OCMotion.layout) {
                    appState.isRightDrawerOpen = false
                }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(theme.textSecondary)
                    .frame(width: 34, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭工作区")
        } center: {
            SegmentedPill(
                options: WorkspaceTab.allCases,
                selection: $appState.activeWorkspaceTab,
                horizontalPadding: 8,
                font: .system(size: 12.5, weight: .medium)
            ) { $0.title }
        } trailing: {
            Button {
                Task { await appState.refreshDevicesAndStatus() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 15))
                    .foregroundStyle(theme.textSecondary)
                    .frame(width: 34, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("刷新设备状态")
        }
    }

    private var deviceAndDirBar: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(appState.devices) { dev in
                    Button {
                        appState.selectedDeviceId = dev.deviceId
                    } label: {
                        let tag = dev.online ? "在线" : "离线"
                        if dev.deviceId == device?.deviceId {
                            Label("\(dev.displayName) (\(tag))", systemImage: "checkmark")
                        } else {
                            Text("\(dev.displayName) (\(tag))")
                        }
                    }
                }
                if appState.devices.isEmpty {
                    Text("暂无已注册设备")
                }
                Divider()
                Button {
                    appState.isDevicesSheetPresented = true
                } label: {
                    Label("管理与配对设备", systemImage: "desktopcomputer")
                }
            } label: {
                HStack(spacing: 6) {
                    if let device {
                        Circle()
                            .fill(device.online ? theme.statusCompleted : theme.textSeparator)
                            .frame(width: 7, height: 7)
                        Text(device.displayName)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(theme.textPrimary)
                            .lineLimit(1)
                    } else {
                        Image(systemName: "cloud")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.textMuted)
                        Text("未选择设备")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(theme.textMuted)
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9.5))
                        .foregroundStyle(theme.textMuted)
                }
                .padding(.horizontal, 10)
                .frame(minHeight: 32)
                .background(theme.bgTile, in: Capsule())
            }

            if let device, device.online, !candidateDirs.isEmpty {
                Menu {
                    ForEach(candidateDirs, id: \.self) { dir in
                        Button {
                            activeCwd = dir
                            appState.selectedWorkingDirPath = dir
                        } label: {
                            if dir == activeCwd {
                                Label((dir as NSString).lastPathComponent, systemImage: "checkmark")
                            } else {
                                Text(dir)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "folder")
                            .font(.system(size: 11))
                        Text((activeCwd as NSString).lastPathComponent.isEmpty ? activeCwd : (activeCwd as NSString).lastPathComponent)
                            .font(.system(size: 12))
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9))
                    }
                    .foregroundStyle(theme.textSecondary)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 30)
                    .background(theme.bgTileInset, in: Capsule())
                }
            } else if let device, device.online {
                Text("未配置目录")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.textMuted)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 28)
                    .background(theme.bgTileInset, in: Capsule())
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    @ViewBuilder
    private var contentBody: some View {
        if let device, device.online {
            let effectiveCwd = (lastBoundDeviceId == device.deviceId && !activeCwd.isEmpty)
                ? activeCwd
                : (candidateDirs.first ?? "")
            switch appState.activeWorkspaceTab {
            case .status:
                WorkspaceStatusTab(appState: appState, device: device, cwd: effectiveCwd)
            case .changes:
                WorkspaceChangesTab(appState: appState, deviceId: device.deviceId, cwd: effectiveCwd)
            case .files:
                WorkspaceFilesTab(appState: appState, deviceId: device.deviceId, rootPath: effectiveCwd)
            case .terminal:
                WorkspaceTerminalTab(appState: appState, deviceId: device.deviceId, isOnline: device.online, cwd: effectiveCwd)
            }
        } else {
            offlineOrEmptyView(device: device)
        }
    }

    private func offlineOrEmptyView(device: DeviceItem?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: device == nil ? "desktopcomputer.trianglebadge.exclamationmark" : "bolt.horizontal.circle")
                            .font(.system(size: 18))
                            .foregroundStyle(theme.statusAttention)
                        Text(device == nil ? "尚未连接远程设备" : "\(device?.displayName ?? "设备") 当前离线")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(theme.textPrimary)
                    }
                    if let lastSeen = device?.lastSeen {
                        Text("上次在线：\(Formatters.relativeTime(lastSeen))（\(lastSeen.formatted(date: .abbreviated, time: .shortened))）")
                            .font(.system(size: 13))
                            .foregroundStyle(theme.textMuted)
                    } else {
                        Text("远程文件浏览、Git 变更与终端仅在目标设备运行 LobeHub Desktop 或 @lobehub/cli 时可用。")
                            .font(.system(size: 13))
                            .foregroundStyle(theme.textMuted)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.statusAttentionBg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                VStack(alignment: .leading, spacing: 12) {
                    Text("重连步骤")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                    stepRow(number: "1", title: "方式 A：启动 LobeHub Desktop", detail: "在目标电脑打开已登录同一账号的 LobeHub Desktop 客户端，设备会自动上线。")
                    stepRow(number: "2", title: "方式 B：运行 @lobehub/cli", detail: "在电脑终端中安装并登录官方 CLI：")
                    copyableCommand("npm i -g @lobehub/cli && lobehub device start")
                }
                .padding(14)
                .ocTile(cornerRadius: 14)

                VStack(spacing: 10) {
                    Button {
                        Task { await appState.refreshDevicesAndStatus() }
                    } label: {
                        Text("重新检测设备状态")
                            .font(.system(size: 14.5, weight: .medium))
                            .foregroundStyle(theme.textPrimary)
                            .frame(maxWidth: .infinity, minHeight: 42)
                            .ocSurfaceButton(cornerRadius: 12)
                    }
                    .buttonStyle(OCTactileButtonStyle())

                    Button {
                        appState.continueInCloudFromOfflineTopic()
                    } label: {
                        Text("在云端继续新对话")
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(theme.accentPrimaryFg)
                            .frame(maxWidth: .infinity, minHeight: 42)
                            .background(theme.accentPrimary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(OCTactileButtonStyle())
                }
            }
            .padding(14)
        }
    }

    private func stepRow(number: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(number)
                .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                .foregroundStyle(theme.textSecondary)
                .frame(width: 20, height: 20)
                .background(theme.bgTileInset, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(theme.textPrimary)
                Text(detail)
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.textMuted)
            }
        }
    }

    private func copyableCommand(_ cmd: String) -> some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                Text(cmd)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(theme.textPrimary)
                    .textSelection(.enabled)
            }
            Button {
                UIPasteboard.general.string = cmd
                appState.hapticSuccessNonce &+= 1
                appState.showToast("已复制命令")
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textSecondary)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("复制命令")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(theme.codeBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(theme.divider, lineWidth: 0.5)
        )
    }

    private func syncCwdForCurrentDevice(forceReset: Bool) {
        let devId = device?.deviceId ?? ""
        lastBoundDeviceId = devId
        if forceReset {
            activeCwd = candidateDirs.first ?? ""
        } else if activeCwd.isEmpty {
            activeCwd = candidateDirs.first ?? ""
        }
        appState.selectedWorkingDirPath = activeCwd
    }
}
