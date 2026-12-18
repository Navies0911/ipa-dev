import SwiftUI

struct DeviceStripView: View {
    @Bindable var appState: AppState
    @Environment(\.appTheme) private var theme

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                cloudPill
                ForEach(appState.devices) { device in
                    devicePill(device)
                }
                addDevicePill
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 2)
        }
    }

    private var cloudPill: some View {
        let isSelected = appState.selectedDeviceId == nil
        return Button {
            appState.selectedDeviceId = nil
            appState.hapticSelectionNonce &+= 1
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "cloud")
                    .font(.system(size: 12.5, weight: .medium))
                Text("云端")
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
            }
            .foregroundStyle(isSelected ? theme.textPrimary : theme.textSecondary)
            .padding(.horizontal, 11)
            .frame(minHeight: 34)
            .background {
                if isSelected {
                    Capsule()
                        .fill(theme.bgElevated)
                        .overlay {
                            Capsule()
                                .strokeBorder(
                                    Color.black.opacity(theme.isDark ? 0.52 : 0.10),
                                    lineWidth: OCMetrics.hairline
                                )
                        }
                        .shadow(color: Color.black.opacity(theme.isDark ? 0.34 : 0.06), radius: 2, x: 0, y: 1)
                } else {
                    Capsule().fill(theme.bgTile)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func devicePill(_ device: DeviceItem) -> some View {
        let isSelected = device.online && appState.selectedDeviceId == device.deviceId
        let runningCount = device.online ? (appState.deviceRunningCounts[device.deviceId] ?? 0) : 0
        return Button {
            guard device.online else { return }
            appState.openWorkspace(for: device.deviceId)
        } label: {
            HStack(spacing: 6) {
                OCStatusDot(
                    color: device.online ? (runningCount > 0 ? theme.statusRunning : theme.statusCompleted) : theme.textMuted,
                    size: 6,
                    isHollow: !device.online
                )
                Text(device.online ? device.displayName : "\(device.displayName) · 离线")
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .lineLimit(1)
                    .frame(maxWidth: 160, alignment: .leading)
                if runningCount > 0 {
                    Text("\(runningCount)")
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(theme.statusRunning)
                }
            }
            .foregroundStyle(isSelected ? theme.textPrimary : (device.online ? theme.textSecondary : theme.textMuted))
            .padding(.horizontal, 11)
            .frame(minHeight: 34)
            .background {
                if isSelected {
                    Capsule()
                        .fill(theme.bgElevated)
                        .overlay {
                            Capsule()
                                .strokeBorder(
                                    Color.black.opacity(theme.isDark ? 0.52 : 0.10),
                                    lineWidth: OCMetrics.hairline
                                )
                        }
                        .shadow(color: Color.black.opacity(theme.isDark ? 0.34 : 0.06), radius: 2, x: 0, y: 1)
                } else {
                    Capsule().fill(theme.bgTile)
                }
            }
            .opacity(device.online ? 1.0 : 0.48)
        }
        .buttonStyle(.plain)
        .disabled(!device.online)
    }

    private var addDevicePill: some View {
        Button {
            appState.isDevicesSheetPresented = true
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(theme.textMuted)
                .frame(width: 34, height: 34)
                .background(theme.bgTile, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("管理设备")
    }
}
