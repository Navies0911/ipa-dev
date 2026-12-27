import SwiftUI

struct WorkspaceStatusTab: View {
    @ObservedObject var appState: AppState
    let device: DeviceItem
    let cwd: String

    @Environment(\.appTheme) private var theme
    @State private var activity: DeviceActivity = DeviceActivity()
    @State private var scannedAgents: [String] = []
    @State private var isLoading: Bool = false
    @State private var isScanning: Bool = false
    @State private var errorMessage: String?
    @State private var dispatchPrompt: String = ""
    @State private var isDispatching: Bool = false

    private var runningCount: Int {
        appState.deviceRunningCounts[device.deviceId] ?? activity.runningTopics.count
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                machineInfoCard
                runningTasksCard
                agentsCard
                quickDispatchCard
            }
            .padding(14)
        }
        .refreshable {
            await loadStatus(includeScan: true)
        }
        .task(id: "\(device.deviceId)|\(appState.isRightDrawerOpen)") {
            guard appState.isRightDrawerOpen else { return }
            await loadStatus(includeScan: true)
        }
    }

    private var machineInfoCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("设备概览")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                Spacer()
                HStack(spacing: 5) {
                    Circle().fill(theme.statusCompleted).frame(width: 6, height: 6)
                    Text("在线")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.statusCompleted)
                }
            }
            infoLine("名称", device.displayName)
            if let platform = device.platform {
                let arch = device.architecture.map { " (\($0))" } ?? ""
                infoLine("平台", "\(platform)\(arch)")
            }
            if let version = device.appVersion {
                infoLine("客户端版本", version)
            }
            if !cwd.isEmpty {
                infoLine("当前目录", cwd)
            }
            infoLine("运行中任务", "\(runningCount)")
        }
        .padding(12)
        .ocTile(cornerRadius: 12)
    }

    private func infoLine(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.system(size: 12.5))
                .foregroundStyle(theme.textMuted)
                .frame(width: 72, alignment: .leading)
            Text(value)
                .font(.system(size: 12.5))
                .foregroundStyle(theme.textSecondary)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
    }

    private var runningTasksCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("活跃本地任务")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                Spacer()
                if isLoading {
                    ProgressView().scaleEffect(0.7)
                }
            }
            if activity.runningTopics.isEmpty {
                Text("当前没有正在执行的远程任务")
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textMuted)
            } else {
                ForEach(activity.runningTopics) { topic in
                    Button {
                        appState.isRightDrawerOpen = false
                        Task { await appState.selectTopic(topicId: topic.id) }
                    } label: {
                        HStack(spacing: 8) {
                            StatusIndicator(bucket: .running, tick: appState.isRightDrawerOpen ? appState.clock.fastTick : 0, size: 11)
                            Text(topic.displayTitle)
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(theme.textPrimary)
                                .lineLimit(1)
                            Spacer()
                            Text(Formatters.relativeTime(topic.updatedAt))
                                .font(.system(size: 11.5).monospacedDigit())
                                .foregroundStyle(theme.textMuted)
                        }
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.statusError)
            }
        }
        .padding(12)
        .ocTile(cornerRadius: 12)
    }

    private var agentsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("已发现的本地 Agent")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                Spacer()
                Button {
                    Task { await scanLocalAgents() }
                } label: {
                    if isScanning {
                        ProgressView().scaleEffect(0.65)
                    } else {
                        Text("重新扫描")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(theme.accentPrimary)
                    }
                }
                .buttonStyle(.plain)
                .disabled(isScanning)
            }
            let combined = scannedAgents.isEmpty ? activity.scannedAgentNames : scannedAgents
            if combined.isEmpty {
                Text("未检测到额外的本地 Agent")
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textMuted)
            } else {
                FlowLayout(spacing: 6) {
                    ForEach(combined, id: \.self) { name in
                        Text(name)
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundStyle(theme.textPrimary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(theme.bgTileInset, in: Capsule())
                    }
                }
            }
        }
        .padding(12)
        .ocTile(cornerRadius: 12)
    }

    private var quickDispatchCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("在此设备发起任务")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(theme.textPrimary)
            TextField("例如：运行测试并总结失败原因…", text: $dispatchPrompt, axis: .vertical)
                .lineLimit(2...5)
                .font(.system(size: 14))
                .padding(10)
                .background(theme.bgElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(theme.divider, lineWidth: OCMetrics.hairline)
                )
            let canDispatch = !dispatchPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isDispatching
            Button {
                let text = dispatchPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty, !isDispatching else { return }
                isDispatching = true
                dispatchPrompt = ""
                Task {
                    await appState.dispatchDeviceTask(deviceId: device.deviceId, prompt: text)
                    isDispatching = false
                }
            } label: {
                HStack(spacing: 6) {
                    if isDispatching { ProgressView().scaleEffect(0.7).tint(theme.accentPrimaryFg) }
                    Text("派发到 \(device.displayName)")
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(canDispatch ? theme.accentPrimaryFg : theme.textMuted)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(
                    canDispatch ? theme.accentPrimary : theme.bgTileInset,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
            }
            .buttonStyle(.plain)
            .disabled(!canDispatch)
        }
        .padding(12)
        .ocTile(cornerRadius: 12)
    }

    private func loadStatus(includeScan: Bool) async {
        isLoading = true
        errorMessage = nil
        do {
            activity = try await appState.api.getDeviceActivity(deviceId: device.deviceId)
            await appState.refreshDevicesAndStatus()
        } catch let err as APIError where err.isUnauthorized {
            appState.handleUnauthorized(err)
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
        if includeScan {
            await scanLocalAgents()
        }
    }

    private func scanLocalAgents() async {
        isScanning = true
        defer { isScanning = false }
        if let names = try? await appState.api.scanAgents(deviceId: device.deviceId) {
            scannedAgents = names
        }
    }
}
