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
            .padding(.horizontal, 10)
            .frame(minHeight: 32)
            .background(isSelected ? theme.selectionFill : theme.bgTile, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func devicePill(_ device: DeviceItem) -> some View {
        let isSelected = appState.selectedDeviceId == device.deviceId
        let runningCount = appState.deviceRunningCounts[device.deviceId] ?? 0
        return Button {
            appState.openWorkspace(for: device.deviceId)
        } label: {
            HStack(spacing: 6) {
                if device.online {
                    Circle()
                        .fill(runningCount > 0 ? theme.statusRunning : theme.statusCompleted)
                        .frame(width: 6, height: 6)
                } else {
                    Circle()
                        .stroke(theme.textMuted, lineWidth: 1.2)
                        .frame(width: 6, height: 6)
                }
                Text(device.displayName)
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .lineLimit(1)
                if runningCount > 0 {
                    Text("\(runningCount)")
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(theme.statusRunning)
                }
            }
            .foregroundStyle(isSelected ? theme.textPrimary : (device.online ? theme.textSecondary : theme.textMuted))
            .padding(.horizontal, 10)
            .frame(minHeight: 32)
            .background(isSelected ? theme.selectionFill : theme.bgTile, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var addDevicePill: some View {
        Button {
            appState.isDevicesSheetPresented = true
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(theme.textMuted)
                .frame(width: 32, height: 32)
                .background(theme.bgTile, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("管理设备")
    }
}
