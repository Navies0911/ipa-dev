import SwiftUI

struct CapabilityLimitsSheet: View {
    @Bindable var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    private var device: DeviceItem? {
        appState.activeTopicDevice
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    statusHeader
                    capabilityCard(
                        title: "云端 · LobeHub",
                        isActive: device == nil,
                        supported: [
                            "随时随地发起对话与多话题并发",
                            "云端 MCP 连接器与联网检索",
                            "知识库、长期记忆与文件上传预览",
                            "HTML / SVG / Mermaid / LaTeX 可视化渲染"
                        ],
                        limited: [
                            "无法直接读写本地电脑文件系统",
                            "无法执行本地终端命令或查看 Git 变更"
                        ]
                    )

                    if let device {
                        capabilityCard(
                            title: "本地设备 · \(device.displayName)",
                            isActive: true,
                            supported: device.online
                                ? ["实时监看与派发本地 Agent 任务", "浏览项目文件与查看 Git Diff", "交互式终端与端口隧道"]
                                : ["查看已缓存的历史对话记录"],
                            limited: device.online
                                ? ["设备休眠或断网后将切换为离线只读"]
                                : ["当前离线，无法发送新消息或执行远程命令", "请启动 LobeHub Desktop 或 @lobehub/cli"]
                        )
                    }

                    HStack(spacing: 10) {
                        Button {
                            dismiss()
                            Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(320))
                                appState.isDevicesSheetPresented = true
                            }
                        } label: {
                            Text("管理设备")
                                .font(.system(size: 14.5, weight: .medium))
                                .foregroundStyle(theme.textPrimary)
                                .frame(maxWidth: .infinity, minHeight: 42)
                                .ocSurfaceButton(cornerRadius: 12)
                        }
                        .buttonStyle(.plain)

                        if device != nil {
                            Button {
                                dismiss()
                                appState.openWorkspace(for: device?.deviceId)
                            } label: {
                                Text("打开工作区")
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundStyle(theme.accentPrimaryFg)
                                    .frame(maxWidth: .infinity, minHeight: 42)
                                    .background(theme.accentPrimary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(16)
            }
            .background(theme.bgCanvas.ignoresSafeArea())
            .navigationTitle("执行能力与边界")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private var statusHeader: some View {
        HStack(spacing: 12) {
            Image(systemName: device == nil ? "cloud.fill" : "desktopcomputer")
                .font(.system(size: 22))
                .foregroundStyle(device?.online == true ? theme.statusCompleted : theme.accentPrimary)
                .frame(width: 44, height: 44)
                .ocSurfaceButton(cornerRadius: 12)
            VStack(alignment: .leading, spacing: 2) {
                Text(device?.displayName ?? "云端 · LobeHub")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                Text(statusDescription)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textMuted)
            }
            Spacer()
        }
        .padding(12)
        .ocTile(cornerRadius: 14)
    }

    private var statusDescription: String {
        guard let device else { return "所有回复在云端服务器执行" }
        return device.online
            ? "在线 · 支持远程代码与终端协同"
            : "离线 · 上次在线 \(Formatters.relativeTime(device.lastSeen))"
    }

    private func capabilityCard(title: String, isActive: Bool, supported: [String], limited: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                Spacer()
                if isActive {
                    Text("当前")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.accentPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(theme.bgTileInset, in: Capsule())
                }
            }
            ForEach(supported, id: \.self) { line in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(theme.statusCompleted)
                        .padding(.top, 2)
                    Text(line)
                        .font(.system(size: 13.5))
                        .foregroundStyle(theme.textSecondary)
                }
            }
            ForEach(limited, id: \.self) { line in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "minus.circle")
                        .font(.system(size: 13))
                        .foregroundStyle(theme.textMuted)
                        .padding(.top, 2)
                    Text(line)
                        .font(.system(size: 13.5))
                        .foregroundStyle(theme.textMuted)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .ocTile(cornerRadius: 14)
    }
}
