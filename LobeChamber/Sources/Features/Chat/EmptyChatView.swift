import SwiftUI

struct EmptyChatView: View {
    @Bindable var appState: AppState
    @Environment(\.appTheme) private var theme

    private struct StarterPrompt: Identifiable {
        let id = UUID()
        let icon: String
        let title: String
        let prompt: String
    }

    private let starters: [StarterPrompt] = [
        StarterPrompt(icon: "doc.text.magnifyingglass", title: "总结文档要点", prompt: "请帮我提炼下面这段材料的核心结论、风险点和下一步行动项："),
        StarterPrompt(icon: "chevron.left.forwardslash.chevron.right", title: "排查代码问题", prompt: "帮我分析这段报错信息的根因，并给出最小化修复方案："),
        StarterPrompt(icon: "list.bullet.rectangle", title: "制定执行计划", prompt: "帮我把下面这个目标拆解为清晰的阶段步骤、验收标准与时间估算："),
        StarterPrompt(icon: "character.book.closed", title: "中英专业润色", prompt: "请将以下内容润色得更自然专业，保持原意并给出简短修改说明：")
    ]

    private var selectedProject: ProjectItem? {
        guard let pid = appState.selectedProjectId else { return nil }
        return appState.projects.first(where: { $0.id == pid })
    }

    private var selectedDevice: DeviceItem? {
        guard let did = appState.selectedDeviceId else { return nil }
        return appState.devices.first(where: { $0.deviceId == did })
    }

    var body: some View {
        VStack(spacing: 24) {
            Spacer(minLength: 36)

            VStack(spacing: 12) {
                BrandMark(size: 40)
                if let project = selectedProject {
                    Text("在 \(project.name) 中处理什么？")
                        .font(.system(size: 24, weight: .semibold))
                        .tracking(-0.4)
                        .foregroundStyle(theme.textPrimary)
                        .multilineTextAlignment(.center)
                } else {
                    Text("今天想推进什么？")
                        .font(.system(size: 26, weight: .semibold))
                        .tracking(-0.4)
                        .foregroundStyle(theme.textPrimary)
                }
                contextSubtitle
            }
            .padding(.horizontal, 24)

            FlowLayout(spacing: 8) {
                ForEach(starters) { item in
                    Button {
                        appState.composerText = item.prompt
                        appState.hapticSelectionNonce &+= 1
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: item.icon)
                                .font(.system(size: 13))
                                .foregroundStyle(theme.textSecondary)
                            Text(item.title)
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(theme.textPrimary)
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 38)
                        .background(theme.bgTile, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)

            Spacer(minLength: 24)

            targetPickersRow
                .padding(.bottom, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var contextSubtitle: some View {
        HStack(spacing: 6) {
            if let device = selectedDevice {
                Circle()
                    .fill(device.online ? theme.statusCompleted : theme.textSeparator)
                    .frame(width: 6, height: 6)
                Text(device.online ? "远程设备 · \(device.displayName)" : "\(device.displayName)（离线）")
            } else {
                Image(systemName: "cloud")
                    .font(.system(size: 12))
                Text("云端执行 · 随时随地可用")
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(theme.textMuted)
    }

    private var targetPickersRow: some View {
        HStack(spacing: 10) {
            Menu {
                Button {
                    appState.selectedDeviceId = nil
                } label: {
                    if appState.selectedDeviceId == nil {
                        Label("云端 · LobeHub", systemImage: "checkmark")
                    } else {
                        Label("云端 · LobeHub", systemImage: "cloud")
                    }
                }
                if !appState.devices.isEmpty {
                    Divider()
                    ForEach(appState.devices) { device in
                        Button {
                            appState.selectedDeviceId = device.deviceId
                        } label: {
                            let suffix = device.online ? "在线" : "离线"
                            if appState.selectedDeviceId == device.deviceId {
                                Label("\(device.displayName) (\(suffix))", systemImage: "checkmark")
                            } else {
                                Text("\(device.displayName) (\(suffix))")
                            }
                        }
                    }
                }
            } label: {
                pickerChip(
                    icon: selectedDevice == nil ? "cloud" : "desktopcomputer",
                    label: selectedDevice?.displayName ?? "云端"
                )
            }

            if !appState.projects.isEmpty {
                Menu {
                    Button {
                        appState.selectedProjectId = nil
                    } label: {
                        if appState.selectedProjectId == nil {
                            Label("不关联项目", systemImage: "checkmark")
                        } else {
                            Text("不关联项目")
                        }
                    }
                    Divider()
                    ForEach(appState.projects) { project in
                        Button {
                            appState.selectedProjectId = project.id
                        } label: {
                            if appState.selectedProjectId == project.id {
                                Label(project.name, systemImage: "checkmark")
                            } else {
                                Text(project.name)
                            }
                        }
                    }
                } label: {
                    pickerChip(
                        icon: "folder",
                        label: selectedProject?.name ?? "项目"
                    )
                }
            }
        }
    }

    private func pickerChip(icon: String, label: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 12))
            Text(label)
                .font(.system(size: 13))
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.system(size: 10))
        }
        .foregroundStyle(theme.textSecondary)
        .padding(.horizontal, 10)
        .frame(minHeight: 32)
        .background(theme.bgTile, in: Capsule())
    }
}
