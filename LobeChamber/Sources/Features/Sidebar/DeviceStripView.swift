import SwiftUI

/// Elevated compact Local Devices dock card positioned cleanly above the `状态 | 项目` tabs
/// and history list — matching Lotus Studio Web's elevated device hierarchy.
struct DeviceStripView: View {
    @ObservedObject var appState: AppState
    @Environment(\.appTheme) private var theme

    @State private var expandedOverride: Bool? = nil
    @State private var isRefreshingDevices: Bool = false

    private var onlineDevices: [DeviceItem] {
        appState.devices.filter(\.online)
    }

    private var isExpanded: Bool {
        expandedOverride ?? !onlineDevices.isEmpty
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)

        VStack(spacing: 0) {
            dockHeader

            if isExpanded {
                OCHairline(opacity: 0.75)
                    .padding(.horizontal, 10)
                expandedContent
                    .padding(.top, 8)
                    .padding(.bottom, 9)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(theme.bgElevated.opacity(theme.isDark ? 0.86 : 0.96), in: shape)
        .overlay {
            shape.strokeBorder(
                theme.isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.075),
                lineWidth: OCMetrics.hairline
            )
        }
        .shadow(
            color: Color.black.opacity(theme.isDark ? 0.28 : 0.04),
            radius: 6,
            x: 0,
            y: 2
        )
        .padding(.horizontal, 12)
        .animation(OCMotion.layout, value: isExpanded)
    }

    private var dockHeader: some View {
        HStack(spacing: 6) {
            Button {
                withAnimation(OCMotion.layout) {
                    expandedOverride = !isExpanded
                }
                appState.hapticSelectionNonce &+= 1
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "laptopcomputer")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(onlineDevices.isEmpty ? theme.textMuted : theme.accentPrimary)

                    Text("本地设备")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)

                    statusBadge

                    Spacer(minLength: 4)
                }
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                guard !isRefreshingDevices else { return }
                isRefreshingDevices = true
                appState.hapticSelectionNonce &+= 1
                Task {
                    await appState.refreshDevicesAndStatus()
                    isRefreshingDevices = false
                }
            } label: {
                Group {
                    if isRefreshingDevices {
                        ProgressView()
                            .scaleEffect(0.6)
                            .tint(theme.textMuted)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(theme.textMuted)
                    }
                }
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("刷新本地设备")

            Button {
                appState.isDevicesSheetPresented = true
                appState.hapticSelectionNonce &+= 1
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(theme.textMuted)
                    .frame(width: 26, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("管理或配对设备")

            Button {
                withAnimation(OCMotion.layout) {
                    expandedOverride = !isExpanded
                }
                appState.hapticSelectionNonce &+= 1
            } label: {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(theme.textMuted)
                    .frame(width: 22, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isExpanded ? "收起本地设备" : "展开本地设备")
        }
        .padding(.leading, 11)
        .padding(.trailing, 6)
    }

    @ViewBuilder
    private var statusBadge: some View {
        if !onlineDevices.isEmpty {
            HStack(spacing: 4) {
                OCStatusDot(color: theme.statusCompleted, size: 5.5)
                Text("\(onlineDevices.count) 在线")
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
            }
            .foregroundStyle(theme.statusCompleted)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(theme.statusCompletedBg, in: Capsule())
        } else {
            HStack(spacing: 4) {
                Image(systemName: "cloud")
                    .font(.system(size: 9.5, weight: .medium))
                Text(appState.devices.isEmpty ? "云端" : "0 在线")
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
            }
            .foregroundStyle(theme.textMuted)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(theme.bgTileInset, in: Capsule())
        }
    }

    @ViewBuilder
    private var expandedContent: some View {
        if appState.devices.isEmpty {
            HStack(spacing: 8) {
                cloudPill
                Button {
                    appState.isDevicesSheetPresented = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "qrcode.viewfinder")
                            .font(.system(size: 11.5, weight: .medium))
                        Text("连接本地设备")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(theme.accentPrimary)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 30)
                    .background(theme.accentSoftBg, in: Capsule())
                }
                .buttonStyle(OCTactileButtonStyle(pressedScale: 0.96))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    cloudPill
                    ForEach(appState.devices) { device in
                        devicePill(device)
                    }
                }
                .padding(.horizontal, 10)
            }
        }
    }

    private var cloudPill: some View {
        let isSelected = appState.selectedDeviceId == nil
        return Button {
            appState.selectedDeviceId = nil
            appState.hapticSelectionNonce &+= 1
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "cloud")
                    .font(.system(size: 11.5, weight: .medium))
                Text("云端")
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
            }
            .foregroundStyle(isSelected ? theme.textPrimary : theme.textSecondary)
            .padding(.horizontal, 10)
            .frame(minHeight: 30)
            .background {
                if isSelected {
                    Capsule()
                        .fill(theme.selectionFill)
                        .overlay {
                            Capsule()
                                .strokeBorder(theme.accentBorder, lineWidth: OCMetrics.hairline)
                        }
                } else {
                    Capsule()
                        .fill(theme.bgTile)
                        .overlay {
                            Capsule().strokeBorder(theme.divider, lineWidth: OCMetrics.hairline)
                        }
                }
            }
        }
        .buttonStyle(OCTactileButtonStyle(pressedScale: 0.96))
    }

    private func devicePill(_ device: DeviceItem) -> some View {
        let isSelected = device.online && appState.selectedDeviceId == device.deviceId
        let runningCount = device.online ? (appState.deviceRunningCounts[device.deviceId] ?? 0) : 0
        return Button {
            guard device.online else { return }
            appState.openWorkspace(for: device.deviceId)
        } label: {
            HStack(spacing: 5) {
                OCStatusDot(
                    color: device.online ? (runningCount > 0 ? theme.statusRunning : theme.statusCompleted) : theme.textMuted,
                    size: 5.5,
                    isHollow: !device.online
                )
                Text(device.online ? device.displayName : "\(device.displayName) · 离线")
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)
                    .frame(maxWidth: 148, alignment: .leading)
                if runningCount > 0 {
                    Text("\(runningCount)")
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(theme.statusRunning)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(theme.statusRunningBg, in: Capsule())
                }
            }
            .foregroundStyle(isSelected ? theme.textPrimary : (device.online ? theme.textSecondary : theme.textMuted))
            .padding(.horizontal, 10)
            .frame(minHeight: 30)
            .background {
                if isSelected {
                    Capsule()
                        .fill(theme.selectionFill)
                        .overlay {
                            Capsule()
                                .strokeBorder(theme.accentBorder, lineWidth: OCMetrics.hairline)
                        }
                } else {
                    Capsule()
                        .fill(theme.bgTile)
                        .overlay {
                            Capsule().strokeBorder(theme.divider, lineWidth: OCMetrics.hairline)
                        }
                }
            }
            .opacity(device.online ? 1.0 : 0.48)
        }
        .buttonStyle(OCTactileButtonStyle(pressedScale: 0.96))
        .disabled(!device.online)
    }
}
