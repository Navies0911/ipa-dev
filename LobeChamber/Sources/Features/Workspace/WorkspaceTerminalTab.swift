import SwiftUI
import UIKit

struct WorkspaceTerminalTab: View {
    @Bindable var appState: AppState
    let deviceId: String
    let isOnline: Bool
    let cwd: String

    @Environment(\.appTheme) private var theme
    @State private var session: RemoteTerminalSession?
    @State private var outputText: String = ""
    @State private var cursor: Int = 0
    @State private var commandInput: String = ""
    @State private var autoFollow: Bool = true
    @State private var isStarting: Bool = false
    @State private var errorMessage: String?
    @State private var pollTask: Task<Void, Never>?

    private var shouldPoll: Bool {
        appState.isRightDrawerOpen
            && appState.activeWorkspaceTab == .terminal
            && appState.isSceneActive
            && isOnline
            && session != nil
            && session?.deviceId == deviceId
    }

    var body: some View {
        VStack(spacing: 0) {
            if session == nil {
                startPlaceholder
            } else {
                terminalOutputArea
                touchControlBar
                commandInputRow
            }
        }
        .onChange(of: deviceId) { _, newId in
            if let existing = session, existing.deviceId != newId {
                Task { await closeSession(remoteClose: true) }
            }
        }
        .onChange(of: shouldPoll) { _, active in
            updatePolling(active: active)
            updateIdleTimer()
        }
        .onDisappear {
            pollTask?.cancel()
            pollTask = nil
            UIApplication.shared.isIdleTimerDisabled = false
            if let existing = session {
                let api = appState.api
                session = nil
                Task { try? await api.closeTerminal(deviceId: existing.deviceId, sessionId: existing.id) }
            }
        }
    }

    private var startPlaceholder: some View {
        VStack(spacing: 14) {
            Image(systemName: "terminal")
                .font(.system(size: 30))
                .foregroundStyle(theme.textMuted)
            Text("远程交互终端")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(theme.textPrimary)
            Text("通过 LobeHub Device Gateway 创建 PTY 会话，切换标签页、关闭抽屉或退到后台时将自动暂停轮询。")
                .font(.system(size: 13))
                .foregroundStyle(theme.textMuted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.statusError)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
            }
            Button {
                Task { await startSession() }
            } label: {
                HStack(spacing: 6) {
                    if isStarting { ProgressView().scaleEffect(0.75).tint(theme.accentPrimaryFg) }
                    Text("启动终端会话")
                        .font(.system(size: 14.5, weight: .semibold))
                }
                .foregroundStyle(theme.accentPrimaryFg)
                .padding(.horizontal, 20)
                .frame(minHeight: 42)
                .background(theme.accentPrimary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isStarting || !isOnline)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var terminalOutputArea: some View {
        ZStack(alignment: .topTrailing) {
            ANSITerminalView(
                text: outputText.isEmpty ? "$ 会话已连接…\n" : outputText,
                fontSize: max(11.5, appState.settings.codeFontScale.pointSize - 1),
                autoFollow: $autoFollow
            )
            .background(theme.codeBg)

            Button {
                autoFollow.toggle()
            } label: {
                Text(autoFollow ? "跟随" : "已暂停")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(autoFollow ? theme.statusCompleted : theme.textMuted)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(theme.bgElevated.opacity(0.9), in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(8)
        }
        .overlay(
            Rectangle()
                .frame(height: 0.5)
                .foregroundStyle(theme.divider),
            alignment: .bottom
        )
    }

    private var touchControlBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                keyChip("Ctrl+C") { sendRaw("\u{03}") }
                keyChip("Tab") { sendRaw("\t") }
                keyChip("Esc") { sendRaw("\u{1B}") }
                keyChip("↑") { sendRaw("\u{1B}[A") }
                keyChip("↓") { sendRaw("\u{1B}[B") }
                keyChip("Clear") {
                    outputText = ""
                    sendRaw("clear\n")
                }
                Button {
                    Task { await closeSession(remoteClose: true) }
                } label: {
                    Text("关闭会话")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.statusError)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 30)
                        .background(theme.statusErrorBg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .background(theme.bgSidebar)
    }

    private func keyChip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(theme.textPrimary)
                .padding(.horizontal, 10)
                .frame(minHeight: 30)
                .background(theme.bgTile, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var commandInputRow: some View {
        HStack(spacing: 8) {
            TextField("输入命令…", text: $commandInput)
                .font(.system(size: 14, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.send)
                .padding(.horizontal, 10)
                .frame(minHeight: 38)
                .background(theme.bgElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .onSubmit { submitCommand() }

            Button {
                submitCommand()
            } label: {
                Image(systemName: "return")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.accentPrimaryFg)
                    .frame(width: 38, height: 38)
                    .background(theme.accentPrimary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
        .padding(.top, 2)
        .background(theme.bgSidebar)
    }

    private func startSession() async {
        guard !isStarting, isOnline else { return }
        isStarting = true
        errorMessage = nil
        let targetDeviceId = deviceId
        let targetCwd = cwd.isEmpty ? nil : cwd
        do {
            let created = try await appState.api.createTerminalSession(
                deviceId: targetDeviceId,
                cols: 100,
                rows: 30,
                cwd: targetCwd
            )
            // Guard against closing drawer or switching devices mid-await
            let stillValid = appState.isRightDrawerOpen
                && appState.activeWorkspaceTab == .terminal
                && deviceId == targetDeviceId
                && isOnline
            guard stillValid else {
                try? await appState.api.closeTerminal(deviceId: targetDeviceId, sessionId: created.id)
                isStarting = false
                return
            }
            session = created
            outputText = ""
            cursor = 0
            updatePolling(active: shouldPoll)
            updateIdleTimer()
        } catch let err as APIError where err.isUnauthorized {
            appState.handleUnauthorized(err)
        } catch {
            errorMessage = "启动终端失败：\(error.localizedDescription)"
        }
        isStarting = false
    }

    private func closeSession(remoteClose: Bool) async {
        pollTask?.cancel()
        pollTask = nil
        let existing = session
        session = nil
        UIApplication.shared.isIdleTimerDisabled = false
        if remoteClose, let existing {
            try? await appState.api.closeTerminal(deviceId: existing.deviceId, sessionId: existing.id)
        }
    }

    private func submitCommand() {
        let cmd = commandInput
        commandInput = ""
        sendRaw(cmd + "\n")
    }

    private func sendRaw(_ data: String) {
        guard let existing = session else { return }
        Task {
            do {
                try await appState.api.writeTerminal(deviceId: existing.deviceId, sessionId: existing.id, data: data)
            } catch let err as APIError where err.isUnauthorized {
                await closeSession(remoteClose: false)
                appState.handleUnauthorized(err)
            } catch {
                appState.showToast("写入终端失败", isError: true)
            }
        }
    }

    private func updatePolling(active: Bool) {
        pollTask?.cancel()
        pollTask = nil
        guard active, let current = session else { return }
        let api = appState.api
        pollTask = Task {
            while !Task.isCancelled {
                do {
                    let result = try await api.readTerminal(
                        deviceId: current.deviceId,
                        sessionId: current.id,
                        cursor: cursor
                    )
                    guard !Task.isCancelled else { break }
                    if !result.output.isEmpty {
                        outputText.append(result.output)
                        if outputText.count > 120_000 {
                            outputText = String(outputText.suffix(100_000))
                        }
                    }
                    cursor = result.cursor
                    if result.closed {
                        await closeSession(remoteClose: false)
                        break
                    }
                } catch let err as APIError where err.isUnauthorized {
                    await closeSession(remoteClose: false)
                    appState.handleUnauthorized(err)
                    break
                } catch {
                    // Transient read error; wait and retry while visible
                }
                try? await Task.sleep(for: .milliseconds(1200))
            }
        }
    }

    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = appState.settings.keepAwakeInTerminal && shouldPoll
    }
}
