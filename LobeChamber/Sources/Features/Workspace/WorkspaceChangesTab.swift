import SwiftUI

struct WorkspaceChangesTab: View {
    @ObservedObject var appState: AppState
    let deviceId: String
    let cwd: String

    @Environment(\.appTheme) private var theme
    @State private var status: GitStatusSummary?
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?
    @State private var presentedDiff: DiffSheetPayload?
    @State private var isLoadingDiff: Bool = false
    @State private var loadingDiffPath: String?

    private struct DiffSheetPayload: Identifiable {
        let id = UUID()
        let title: String
        let diffText: String
    }

    private var loadKey: String { "\(deviceId)|\(cwd)" }

    var body: some View {
        Group {
            if cwd.isEmpty {
                OCContentUnavailableView("未选择工作目录", systemImage: "folder.badge.questionmark", description: Text("请在上方选择或配置设备的工作目录"))
            } else if isLoading && status == nil {
                VStack(spacing: 8) {
                    ProgressView().tint(theme.accentPrimary)
                    Text("读取 Git 状态…")
                        .font(.system(size: 13))
                        .foregroundStyle(theme.textMuted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage, status == nil {
                VStack(spacing: 10) {
                    Text(errorMessage)
                        .font(.system(size: 13))
                        .foregroundStyle(theme.statusError)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                    Button("重试") {
                        Task { await loadGitStatus(targetDeviceId: deviceId, targetCwd: cwd) }
                    }
                    .font(.system(size: 13.5, weight: .medium))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        summaryBar
                        actionButtonsRow
                        if let files = status?.files, !files.isEmpty {
                            VStack(spacing: 4) {
                                ForEach(files) { file in
                                    fileChangeRow(file)
                                }
                            }
                        } else {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.circle")
                                    .foregroundStyle(theme.statusCompleted)
                                Text("工作区干净，暂无未提交变更")
                                    .font(.system(size: 13.5))
                                    .foregroundStyle(theme.textMuted)
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .ocTile(cornerRadius: 12)
                        }
                    }
                    .padding(14)
                }
                .refreshable {
                    await loadGitStatus(targetDeviceId: deviceId, targetCwd: cwd)
                }
            }
        }
        .task(id: loadKey) {
            status = nil
            errorMessage = nil
            await loadGitStatus(targetDeviceId: deviceId, targetCwd: cwd)
        }
        .sheet(item: $presentedDiff) { payload in
            NavigationStack {
                DiffViewer(
                    diffText: payload.diffText,
                    fontSize: max(11.5, appState.settings.codeFontScale.pointSize - 1),
                    isFramed: false
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(theme.codeBg.ignoresSafeArea())
                .navigationTitle(payload.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { presentedDiff = nil }
                    }
                }
            }
            .presentationDetents([.large])
            .presentationCornerRadius(24)
            .presentationBackground(theme.codeBg)
        }
    }

    private var summaryBar: some View {
        let totalAdd = status?.files.reduce(0) { $0 + $1.additions } ?? 0
        let totalDel = status?.files.reduce(0) { $0 + $1.deletions } ?? 0
        return HStack(spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 12))
                Text(status?.branch ?? "HEAD")
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .lineLimit(1)
            }
            .foregroundStyle(theme.textPrimary)

            if let s = status, (s.ahead > 0 || s.behind > 0) {
                Text("↑\(s.ahead) ↓\(s.behind)")
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(theme.textMuted)
            }

            Spacer()

            if totalAdd > 0 {
                Text("+\(totalAdd)")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(theme.statusCompleted)
            }
            if totalDel > 0 {
                Text("-\(totalDel)")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(theme.statusError)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .ocTile(cornerRadius: 12)
    }

    private var actionButtonsRow: some View {
        HStack(spacing: 8) {
            Button {
                Task { await openDiff(branchMode: false, title: "未提交变更", filterPath: nil) }
            } label: {
                HStack(spacing: 4) {
                    if isLoadingDiff && loadingDiffPath == nil { ProgressView().scaleEffect(0.6) }
                    Text("查看未提交 Diff")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .foregroundStyle(theme.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 34)
                .ocSurfaceButton(cornerRadius: 10)
            }
            .buttonStyle(.plain)
            .disabled(isLoadingDiff)

            Button {
                Task { await openDiff(branchMode: true, title: "分支 Diff", filterPath: nil) }
            } label: {
                Text("查看分支 Diff")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(theme.textPrimary)
                    .frame(maxWidth: .infinity, minHeight: 34)
                    .ocSurfaceButton(cornerRadius: 10)
            }
            .buttonStyle(.plain)
            .disabled(isLoadingDiff)
        }
    }

    private func fileChangeRow(_ file: GitFileChange) -> some View {
        Button {
            Task { await openDiff(branchMode: false, title: file.fileName, filterPath: file.path) }
        } label: {
            HStack(spacing: 10) {
                Text(file.status)
                    .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(statusColor(file.status))
                    .frame(width: 22, height: 22)
                    .background(theme.bgTileInset, in: RoundedRectangle(cornerRadius: 6, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(file.fileName)
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(theme.textPrimary)
                            .lineLimit(1)
                        if file.staged {
                            Text("已暂存")
                                .font(.system(size: 10.5))
                                .foregroundStyle(theme.statusCompleted)
                        }
                    }
                    if !file.directoryPath.isEmpty {
                        Text(file.directoryPath)
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.textMuted)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                }
                Spacer(minLength: 4)
                if loadingDiffPath == file.path {
                    ProgressView()
                        .scaleEffect(0.65)
                        .frame(width: 20, height: 20)
                } else {
                    HStack(spacing: 4) {
                        if file.additions > 0 {
                            Text("+\(file.additions)")
                                .foregroundStyle(theme.statusCompleted)
                        }
                        if file.deletions > 0 {
                            Text("-\(file.deletions)")
                                .foregroundStyle(theme.statusError)
                        }
                    }
                    .font(.system(size: 11.5, design: .monospaced))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(minHeight: 44)
            .ocTile(cornerRadius: 10)
        }
        .buttonStyle(.plain)
    }

    private func statusColor(_ code: String) -> Color {
        switch code.uppercased() {
        case "A", "?": return theme.statusCompleted
        case "D": return theme.statusError
        case "M", "R": return theme.statusAttention
        default: return theme.textSecondary
        }
    }

    private func loadGitStatus(targetDeviceId: String, targetCwd: String) async {
        guard !targetDeviceId.isEmpty, !targetCwd.isEmpty else { return }
        isLoading = true
        errorMessage = nil
        do {
            let result = try await appState.api.gitWorkingTreeStatus(deviceId: targetDeviceId, path: targetCwd)
            if deviceId == targetDeviceId && cwd == targetCwd {
                status = result
            }
        } catch let err as APIError where err.isUnauthorized {
            appState.handleUnauthorized(err)
        } catch {
            if deviceId == targetDeviceId && cwd == targetCwd {
                errorMessage = error.localizedDescription
            }
        }
        isLoading = false
    }

    private func openDiff(branchMode: Bool, title: String, filterPath: String?) async {
        guard !isLoadingDiff else { return }
        isLoadingDiff = true
        loadingDiffPath = filterPath
        defer {
            isLoadingDiff = false
            loadingDiffPath = nil
        }
        do {
            let raw: String
            if branchMode {
                raw = try await appState.api.getGitBranchDiff(deviceId: deviceId, path: cwd, baseRef: nil)
            } else {
                raw = try await appState.api.getGitWorkingTreePatches(deviceId: deviceId, path: cwd)
            }
            let finalText = filterPath.map { extractFileDiff(from: raw, path: $0) } ?? raw
            presentedDiff = DiffSheetPayload(title: title, diffText: finalText)
        } catch {
            appState.showToast("获取 Diff 失败：\(error.localizedDescription)", isError: true)
        }
    }

    private func extractFileDiff(from fullDiff: String, path: String) -> String {
        let chunks = fullDiff.components(separatedBy: "\ndiff --git ")
        if let match = chunks.first(where: { $0.contains(path) }) {
            return match.hasPrefix("diff --git ") ? match : "diff --git " + match
        }
        return fullDiff
    }
}
