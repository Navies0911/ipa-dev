import SwiftUI

struct EmptyChatView: View {
    @ObservedObject var appState: AppState
    @Environment(\.appTheme) private var theme

    private struct StarterPrompt: Identifiable {
        let id: String
        let icon: String
        let title: String
        let subtitle: String
        let prompt: String
    }

    private static let starters: [StarterPrompt] = [
        StarterPrompt(
            id: "summarize",
            icon: "doc.text.magnifyingglass",
            title: "总结文档要点",
            subtitle: "提炼核心结论、风险点与行动项",
            prompt: "请帮我提炼下面这段材料的核心结论、风险点和下一步行动项："
        ),
        StarterPrompt(
            id: "debug",
            icon: "chevron.left.forwardslash.chevron.right",
            title: "排查代码问题",
            subtitle: "定位报错根因并给出最小修复",
            prompt: "帮我分析这段报错信息的根因，并给出最小化修复方案："
        ),
        StarterPrompt(
            id: "plan",
            icon: "list.bullet.rectangle",
            title: "制定执行计划",
            subtitle: "拆解阶段步骤、标准与时间估算",
            prompt: "帮我把下面这个目标拆解为清晰的阶段步骤、验收标准与时间估算："
        ),
        StarterPrompt(
            id: "polish",
            icon: "character.book.closed",
            title: "中英专业润色",
            subtitle: "保持原意，优化自然表达与语气",
            prompt: "请将以下内容润色得更自然专业，保持原意并给出简短修改说明："
        ),
    ]

    private var selectedProject: ProjectItem? {
        guard let pid = appState.selectedProjectId else { return nil }
        return appState.projects.first(where: { $0.id == pid })
    }

    private var selectedDevice: DeviceItem? {
        guard let did = appState.selectedDeviceId else { return nil }
        return appState.devices.first(where: { $0.deviceId == did && $0.online })
    }

    private var timeGreeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 0..<5: return "夜深了，想先推进哪件事？"
        case 5..<11: return "上午好，今天想一起完成什么？"
        case 11..<14: return "中午好，有什么需要帮忙的？"
        case 14..<18: return "下午好，继续推进你的想法"
        default: return "晚上好，今天想一起完成什么？"
        }
    }

    var body: some View {
        ZStack {
            theme.ambientGlow
                .allowsHitTesting(false)

            if theme.preset == .studio {
                RadialGradient(
                    colors: [
                        Color(hex: "#6366F1", opacity: theme.isDark ? 0.09 : 0.045),
                        .clear,
                    ],
                    center: UnitPoint(x: 0.78, y: 0.24),
                    startRadius: 10,
                    endRadius: 280
                )
                .allowsHitTesting(false)
            }

            VStack(spacing: 0) {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 24) {
                        Spacer(minLength: 28)

                        VStack(spacing: 12) {
                            BrandBadge(size: 54, cornerRadius: 16)
                            if let project = selectedProject {
                                Text("在 \(project.name) 中处理什么？")
                                    .font(.system(size: 24, weight: .semibold))
                                    .tracking(-0.4)
                                    .foregroundStyle(theme.textPrimary)
                                    .multilineTextAlignment(.center)
                            } else {
                                Text(timeGreeting)
                                    .font(OCTypography.displayEmpty)
                                    .tracking(-0.4)
                                    .foregroundStyle(theme.textPrimary)
                                    .multilineTextAlignment(.center)
                            }
                            contextSubtitle
                        }
                        .padding(.horizontal, 24)

                        LazyVGrid(
                            columns: [
                                GridItem(.flexible(), spacing: 10),
                                GridItem(.flexible(), spacing: 10),
                            ],
                            spacing: 10
                        ) {
                            ForEach(Self.starters) { item in
                                starterBentoCard(item)
                            }
                        }
                        .padding(.horizontal, 16)

                        Spacer(minLength: 16)
                    }
                    .frame(maxWidth: 540)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.immediately)

                targetPickersRow
                    .padding(.top, 4)
                    .padding(.bottom, 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func starterBentoCard(_ item: StarterPrompt) -> some View {
        Button {
            appState.composerText = item.prompt
            appState.hapticSelectionNonce &+= 1
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: item.icon)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(theme.accentPrimary)
                    .frame(width: 28, height: 28)
                    .background(theme.accentSoftBg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                    Text(item.subtitle)
                        .font(.system(size: 11.5))
                        .lineSpacing(2)
                        .foregroundStyle(theme.textMuted)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 98, alignment: .topLeading)
            .ocTile(cornerRadius: 16)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(OCTactileButtonStyle())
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
                        Label("云端", systemImage: "checkmark")
                    } else {
                        Label("云端", systemImage: "cloud")
                    }
                }
                if !appState.devices.isEmpty {
                    Divider()
                    ForEach(appState.devices) { device in
                        Button {
                            guard device.online else { return }
                            appState.selectedDeviceId = device.deviceId
                        } label: {
                            let suffix = device.online ? "在线" : "离线"
                            if device.online && appState.selectedDeviceId == device.deviceId {
                                Label("\(device.displayName) (\(suffix))", systemImage: "checkmark")
                            } else {
                                Text("\(device.displayName) (\(suffix))")
                            }
                        }
                        .disabled(!device.online)
                    }
                }
            } label: {
                pickerChip(
                    icon: selectedDevice == nil ? "cloud" : "desktopcomputer",
                    label: selectedDevice?.displayName ?? "云端",
                    dotColor: selectedDevice.map { $0.online ? theme.statusCompleted : theme.textMuted },
                    dotHollow: selectedDevice.map { !$0.online } ?? false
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

    private func pickerChip(icon: String, label: String, dotColor: Color? = nil, dotHollow: Bool = false) -> some View {
        HStack(spacing: 5) {
            if let dotColor {
                OCStatusDot(color: dotColor, size: 6, isHollow: dotHollow)
            } else {
                Image(systemName: icon)
                    .font(.system(size: 12))
            }
            Text(label)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.system(size: 10))
        }
        .foregroundStyle(theme.textSecondary)
        .padding(.horizontal, 11)
        .frame(minHeight: 34)
        .background(theme.bgTile, in: Capsule())
    }
}
