import SwiftUI
import UIKit

struct WorkspaceFilesTab: View {
    @ObservedObject var appState: AppState
    let deviceId: String
    let rootPath: String

    @Environment(\.appTheme) private var theme
    @State private var relativePath: String = ""
    @State private var entries: [RemoteDirectoryEntry] = []
    @State private var filterText: String = ""
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?
    @State private var previewPayload: FilePreviewPayload?
    @State private var isLoadingPreview: Bool = false
    @State private var loadingEntryPath: String?

    private struct FilePreviewPayload: Identifiable {
        let id = UUID()
        let name: String
        let preview: RemoteFilePreview
    }

    private var rootKey: String { "\(deviceId)|\(rootPath)" }

    private var breadcrumbs: [(label: String, path: String)] {
        var result: [(String, String)] = [("/", "")]
        let parts = relativePath.split(separator: "/").map(String.init)
        var acc = ""
        for part in parts {
            acc = acc.isEmpty ? part : "\(acc)/\(part)"
            result.append((part, acc))
        }
        return result
    }

    private var filteredEntries: [RemoteDirectoryEntry] {
        let sorted = entries.sorted { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory && !b.isDirectory }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return sorted }
        return sorted.filter { $0.name.lowercased().contains(q) }
    }

    var body: some View {
        VStack(spacing: 0) {
            if rootPath.isEmpty {
                OCContentUnavailableView("未选择工作目录", systemImage: "folder", description: Text("请在上方选择设备的工作目录"))
            } else {
                searchAndBreadcrumbBar
                Rectangle().fill(theme.divider).frame(height: OCMetrics.hairline)
                fileListBody
            }
        }
        .task(id: rootKey) {
            relativePath = ""
            filterText = ""
            entries = []
            await loadDirectory(targetDeviceId: deviceId, targetRoot: rootPath, targetRel: "")
        }
        .sheet(item: $previewPayload) { payload in
            filePreviewSheet(payload)
                .presentationDetents([.large])
                .presentationCornerRadius(24)
                .presentationBackground(theme.bgCanvas)
        }
    }

    private var searchAndBreadcrumbBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textMuted)
                TextField("筛选当前目录…", text: $filterText)
                    .font(.system(size: 13.5))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !filterText.isEmpty {
                    Button { filterText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(theme.textMuted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 34)
            .background(theme.bgTile, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(breadcrumbs.enumerated()), id: \.offset) { idx, crumb in
                        if idx > 0 {
                            Text("/")
                                .font(.system(size: 12))
                                .foregroundStyle(theme.textSeparator)
                        }
                        Button {
                            navigate(to: crumb.path)
                        } label: {
                            Text(crumb.label)
                                .font(.system(size: 12.5, weight: idx == breadcrumbs.count - 1 ? .semibold : .regular))
                                .foregroundStyle(idx == breadcrumbs.count - 1 ? theme.textPrimary : theme.textMuted)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 2)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var fileListBody: some View {
        if isLoading && entries.isEmpty {
            VStack(spacing: 8) {
                ProgressView().tint(theme.accentPrimary)
                Text("加载目录中…")
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textMuted)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let errorMessage, entries.isEmpty {
            VStack(spacing: 10) {
                Text(errorMessage)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.statusError)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                Button("重试") {
                    Task { await loadDirectory(targetDeviceId: deviceId, targetRoot: rootPath, targetRel: relativePath) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(filteredEntries) { entry in
                        entryRow(entry)
                    }
                    if filteredEntries.isEmpty {
                        Text(filterText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "目录为空" : "无匹配文件")
                            .font(.system(size: 13))
                            .foregroundStyle(theme.textMuted)
                            .padding(.vertical, 36)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
            .refreshable {
                await loadDirectory(targetDeviceId: deviceId, targetRoot: rootPath, targetRel: relativePath)
            }
        }
    }

    private func entryRow(_ entry: RemoteDirectoryEntry) -> some View {
        Button {
            if entry.isDirectory {
                navigate(to: entry.relativePath)
            } else {
                Task { await openFile(entry) }
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: entry.isDirectory ? "folder.fill" : iconForFile(entry.name))
                    .font(.system(size: 15))
                    .foregroundStyle(entry.isDirectory ? theme.accentPrimary : theme.textSecondary)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name)
                        .font(.system(size: 14))
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                    if !entry.isDirectory, let size = entry.size {
                        Text(Formatters.byteCount(size))
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(theme.textMuted)
                    }
                }
                Spacer(minLength: 4)
                if loadingEntryPath == entry.relativePath {
                    ProgressView()
                        .scaleEffect(0.65)
                        .frame(width: 20, height: 20)
                } else if entry.isDirectory {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.textMuted)
                }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func filePreviewSheet(_ payload: FilePreviewPayload) -> some View {
        let ext = (payload.name as NSString).pathExtension.lowercased()
        let content = payload.preview.content ?? ""
        return NavigationStack {
            Group {
                if payload.preview.isBinary {
                    if let b64 = payload.preview.base64Data,
                       let data = Data(base64Encoded: b64),
                       let uiImg = UIImage(data: data) {
                        ScrollView([.horizontal, .vertical]) {
                            Image(uiImage: uiImg)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: .infinity)
                                .padding()
                        }
                        .background(theme.bgCanvas)
                    } else {
                        OCContentUnavailableView("二进制文件", systemImage: "doc.zipper", description: Text("暂不支持直接预览此类型文件"))
                    }
                } else {
                    ScrollView([.vertical, .horizontal]) {
                        VStack(alignment: .leading, spacing: 0) {
                            if payload.preview.truncated {
                                Text("文件较大，仅展示前部分预览")
                                    .font(.system(size: 12))
                                    .foregroundStyle(theme.statusAttention)
                                    .padding(.bottom, 8)
                            }
                            Text(SyntaxHighlighter.highlight(
                                code: content,
                                language: ext,
                                theme: theme,
                                fontSize: appState.settings.codeFontScale.pointSize
                            ))
                            .lineSpacing(OCTypography.codeLineSpacing)
                            .fixedSize(horizontal: true, vertical: true)
                            .textSelection(.enabled)
                        }
                        .padding(14)
                    }
                    .background(theme.codeBg)
                }
            }
            .navigationTitle(payload.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .ocTopBarLeading) {
                    Button("关闭") { previewPayload = nil }
                }
                if !payload.preview.isBinary && !content.isEmpty {
                    ToolbarItem(placement: .ocTopBarTrailing) {
                        HStack(spacing: 12) {
                            Button {
                                UIPasteboard.general.string = content
                                appState.hapticSuccessNonce &+= 1
                                appState.showToast("已复制文件内容")
                            } label: {
                                Image(systemName: "doc.on.doc")
                            }
                            ShareLink(item: content) {
                                Image(systemName: "square.and.arrow.up")
                            }
                        }
                    }
                }
            }
        }
    }

    private func navigate(to rel: String) {
        relativePath = rel
        filterText = ""
        Task { await loadDirectory(targetDeviceId: deviceId, targetRoot: rootPath, targetRel: rel) }
    }

    private func loadDirectory(targetDeviceId: String, targetRoot: String, targetRel: String) async {
        guard !targetDeviceId.isEmpty, !targetRoot.isEmpty else { return }
        isLoading = true
        errorMessage = nil
        do {
            let items = try await appState.api.listProjectDirectory(
                deviceId: targetDeviceId,
                root: targetRoot,
                relativePath: targetRel
            )
            if deviceId == targetDeviceId && rootPath == targetRoot && relativePath == targetRel {
                entries = items
            }
        } catch let err as APIError where err.isUnauthorized {
            appState.handleUnauthorized(err)
        } catch {
            if deviceId == targetDeviceId && rootPath == targetRoot {
                errorMessage = error.localizedDescription
            }
        }
        isLoading = false
    }

    private func openFile(_ entry: RemoteDirectoryEntry) async {
        guard !isLoadingPreview else { return }
        isLoadingPreview = true
        loadingEntryPath = entry.relativePath
        defer {
            isLoadingPreview = false
            loadingEntryPath = nil
        }
        let sep = rootPath.contains("\\") ? "\\" : "/"
        let normalizedRel = entry.relativePath.replacingOccurrences(of: sep == "\\" ? "/" : "\\", with: sep)
        let fullPath = rootPath.hasSuffix(sep) ? "\(rootPath)\(normalizedRel)" : "\(rootPath)\(sep)\(normalizedRel)"
        do {
            let preview = try await appState.api.readProjectFile(
                deviceId: deviceId,
                path: fullPath,
                workingDirectory: rootPath
            )
            previewPayload = FilePreviewPayload(name: entry.name, preview: preview)
        } catch {
            appState.showToast("读取文件失败：\(error.localizedDescription)", isError: true)
        }
    }

    private func iconForFile(_ name: String) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "swift", "ts", "tsx", "js", "jsx", "py", "go", "rs", "c", "cpp", "h": return "doc.text"
        case "json", "yml", "yaml", "toml", "xml", "plist": return "curlybraces"
        case "md", "txt", "rtf": return "doc.plaintext"
        case "png", "jpg", "jpeg", "gif", "webp", "svg": return "photo"
        case "pdf": return "doc.richtext"
        default: return "doc"
        }
    }
}
