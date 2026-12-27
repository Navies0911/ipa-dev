import SwiftUI
import UIKit

struct DevicesSheetView: View {
    @ObservedObject var appState: AppState
    var showDoneButton: Bool = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    @State private var isScannerPresented: Bool = false
    @State private var scannedCodeNote: String?

    var body: some View {
        List {
            Section("设备列表") {
                if appState.devices.isEmpty {
                    OCContentUnavailableView(
                        "暂无已注册设备",
                        systemImage: "desktopcomputer",
                        description: Text("在电脑上运行 LobeHub Desktop 或 @lobehub/cli 后将自动出现在这里")
                    )
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(appState.devices) { device in
                        deviceRow(device)
                            .listRowBackground(theme.bgElevated)
                            .listRowSeparatorTint(theme.divider)
                    }
                }
            }

            Section("连接指南") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("通过官方 CLI 启动设备代理")
                            .font(.system(size: 14, weight: .medium))
                        Text("在目标电脑终端运行以下命令并登录同一 LobeHub 账号：")
                            .font(.system(size: 12.5))
                            .foregroundStyle(theme.textMuted)
                        let cmd = "npm i -g @lobehub/cli && lobehub device start"
                        HStack {
                            Text(cmd)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(theme.textPrimary)
                                .textSelection(.enabled)
                            Spacer()
                            Button {
                                UIPasteboard.general.string = cmd
                                appState.hapticSuccessNonce &+= 1
                                appState.showToast("已复制命令")
                            } label: {
                                Image(systemName: "doc.on.doc")
                                    .foregroundStyle(theme.accentPrimary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(10)
                        .background(theme.codeBg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .padding(.vertical, 4)

                    Button {
                        isScannerPresented = true
                    } label: {
                        Label("扫描配对二维码", systemImage: "qrcode.viewfinder")
                    }

                    if let note = scannedCodeNote {
                        Text("已扫描：\(note)")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(theme.textMuted)
                            .lineLimit(2)
                    }
                }
                .listRowBackground(theme.bgElevated)
                .listRowSeparatorTint(theme.divider)
            }
            .scrollContentBackground(.hidden)
            .background(theme.bgCanvas.ignoresSafeArea())
            .refreshable {
                await appState.refreshDevicesAndStatus()
            }
            .navigationTitle("远程设备")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if showDoneButton {
                    ToolbarItem(placement: .ocTopBarTrailing) {
                        Button("完成") { dismiss() }
                    }
                }
            }
            .sheet(isPresented: $isScannerPresented) {
                QRScannerSheet(
                    onScanned: { code in
                        isScannerPresented = false
                        scannedCodeNote = code
                        UIPasteboard.general.string = code
                        appState.showToast("已扫描并复制二维码内容")
                    },
                    onCancel: {
                        isScannerPresented = false
                    }
                )
            }
    }

    private func deviceRow(_ device: DeviceItem) -> some View {
        let running = device.online ? (appState.deviceRunningCounts[device.deviceId] ?? 0) : 0
        return Button {
            guard device.online else { return }
            dismiss()
            appState.isSettingsPresented = false
            appState.openWorkspace(for: device.deviceId)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: platformIcon(device.platform))
                    .font(.system(size: 18))
                    .foregroundStyle(device.online ? theme.textPrimary : theme.textMuted)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(device.displayName)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(device.online ? theme.textPrimary : theme.textMuted)
                        Circle()
                            .fill(device.online ? theme.statusCompleted : theme.textSeparator)
                            .frame(width: 7, height: 7)
                    }
                    HStack(spacing: 6) {
                        Text(device.online ? "在线" : "离线 · \(Formatters.relativeTime(device.lastSeen))")
                        if let platform = device.platform {
                            Text("· \(platform)")
                        }
                        if running > 0 {
                            Text("· \(running) 运行中")
                                .foregroundStyle(theme.statusRunning)
                        }
                    }
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(theme.textMuted)
                }
                Spacer()
                if device.online {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textMuted)
                }
            }
            .contentShape(Rectangle())
            .opacity(device.online ? 1.0 : 0.48)
        }
        .buttonStyle(.plain)
        .disabled(!device.online)
    }

    private func platformIcon(_ platform: String?) -> String {
        switch platform?.lowercased() {
        case "darwin": return "laptopcomputer"
        case "win32": return "pc"
        case "linux": return "server.rack"
        default: return "desktopcomputer"
        }
    }
}
