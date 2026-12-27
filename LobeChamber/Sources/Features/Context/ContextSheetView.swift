import SwiftUI
import UniformTypeIdentifiers

struct ContextSheetView: View {
    @ObservedObject var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    private enum Tab: String, Hashable, Identifiable, CaseIterable {
        case files, memories
        var id: String { rawValue }
        var title: String { self == .files ? "知识库与文件" : "长期记忆" }
    }

    @State private var selectedTab: Tab = .files
    @State private var knowledgeBases: [KnowledgeBaseItem] = []
    @State private var recentFiles: [FileRecord] = []
    @State private var memories: [MemoryItem] = []
    @State private var isLoading: Bool = false
    @State private var isUploading: Bool = false
    @State private var isFileImporterPresented: Bool = false

    private let memoryKinds = ["context", "experience", "preference", "activity", "identity"]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    SegmentedPill(options: Tab.allCases, selection: $selectedTab) { $0.title }
                    Spacer()
                    if selectedTab == .files {
                        Button {
                            isFileImporterPresented = true
                        } label: {
                            HStack(spacing: 4) {
                                if isUploading { ProgressView().scaleEffect(0.65) }
                                Label("上传", systemImage: "arrow.up.doc")
                                    .font(.system(size: 13, weight: .medium))
                            }
                            .foregroundStyle(theme.accentPrimary)
                        }
                        .buttonStyle(.plain)
                        .disabled(isUploading || appState.isOffline)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if selectedTab == .files {
                    filesAndKBList
                } else {
                    memoriesList
                }
            }
            .background(theme.bgCanvas.ignoresSafeArea())
            .navigationTitle("知识与记忆")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .task {
                await loadAll()
            }
            .fileImporter(
                isPresented: $isFileImporterPresented,
                allowedContentTypes: [.item],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let url = urls.first {
                    Task { await uploadFile(url) }
                }
            }
        }
    }

    private var filesAndKBList: some View {
        List {
            if !knowledgeBases.isEmpty {
                Section("知识库") {
                    ForEach(knowledgeBases) { kb in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(kb.name)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(theme.textPrimary)
                            if let desc = kb.description, !desc.isEmpty {
                                Text(desc)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(theme.textMuted)
                                    .lineLimit(2)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
                .listRowBackground(theme.bgElevated)
                .listRowSeparatorTint(theme.divider)
            }

            Section("最近文件") {
                if recentFiles.isEmpty && !isLoading {
                    Text("暂无上传的文件")
                        .font(.system(size: 13.5))
                        .foregroundStyle(theme.textMuted)
                } else {
                    ForEach(recentFiles) { file in
                        Button {
                            let msgFile = MessageFileItem(id: file.id, name: file.name, url: file.url, fileType: file.fileType, size: file.size)
                            dismiss()
                            Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(320))
                                await appState.previewAttachment(msgFile)
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "doc")
                                    .foregroundStyle(theme.textSecondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(file.name)
                                        .font(.system(size: 14.5))
                                        .foregroundStyle(theme.textPrimary)
                                        .lineLimit(1)
                                    HStack(spacing: 6) {
                                        if let size = file.size {
                                            Text(Formatters.byteCount(size))
                                        }
                                        if let date = file.createdAt {
                                            Text("· \(Formatters.relativeTime(date))")
                                        }
                                    }
                                    .font(.system(size: 12).monospacedDigit())
                                    .foregroundStyle(theme.textMuted)
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .listRowBackground(theme.bgElevated)
            .listRowSeparatorTint(theme.divider)
        }
        .scrollContentBackground(.hidden)
        .background(theme.bgCanvas.ignoresSafeArea())
        .refreshable { await loadAll() }
    }

    private var memoriesList: some View {
        List {
            if memories.isEmpty && !isLoading {
                OCContentUnavailableView("暂无长期记忆", systemImage: "brain", description: Text("随着对话积累，助手会自动记录偏好与上下文"))
                    .listRowBackground(Color.clear)
            } else {
                ForEach(groupedMemories(), id: \.kind) { group in
                    Section(memoryKindLabel(group.kind)) {
                        ForEach(group.items) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                if let title = item.title, !title.isEmpty {
                                    Text(title)
                                        .font(.system(size: 14.5, weight: .medium))
                                        .foregroundStyle(theme.textPrimary)
                                }
                                if let summary = item.summary, !summary.isEmpty {
                                    Text(summary)
                                        .font(.system(size: 13))
                                        .foregroundStyle(theme.textSecondary)
                                }
                                if let date = item.createdAt {
                                    Text(Formatters.relativeTime(date))
                                        .font(.system(size: 11.5).monospacedDigit())
                                        .foregroundStyle(theme.textMuted)
                                }
                            }
                            .padding(.vertical, 2)
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    Task { await deleteMemory(item) }
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .listRowBackground(theme.bgElevated)
                    .listRowSeparatorTint(theme.divider)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(theme.bgCanvas.ignoresSafeArea())
        .refreshable { await loadAll() }
    }

    private func loadAll() async {
        guard !appState.isOffline else { return }
        isLoading = true
        defer { isLoading = false }
        async let kbTask = appState.api.listKnowledgeBases()
        async let filesTask = appState.api.recentFiles()
        async let memTask = appState.api.getMemories()
        knowledgeBases = (try? await kbTask) ?? knowledgeBases
        recentFiles = (try? await filesTask) ?? recentFiles
        memories = (try? await memTask) ?? memories
    }

    private func uploadFile(_ url: URL) async {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            appState.showToast("无法读取所选文件", isError: true)
            return
        }
        let filename = url.lastPathComponent
        let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        isUploading = true
        defer { isUploading = false }
        do {
            _ = try await appState.files.upload(data: data, filename: filename, mimeType: mime)
            appState.showToast("文件上传成功")
            await loadAll()
        } catch {
            appState.showToast("上传失败：\(error.localizedDescription)", isError: true)
        }
    }

    private func deleteMemory(_ item: MemoryItem) async {
        let backup = memories
        memories.removeAll { $0.id == item.id }
        do {
            try await appState.api.deleteMemory(kind: item.kind, id: item.id)
            appState.hapticSuccessNonce &+= 1
        } catch {
            memories = backup
            appState.showToast("删除记忆失败：\(error.localizedDescription)", isError: true)
        }
    }

    private func groupedMemories() -> [(kind: String, items: [MemoryItem])] {
        let dict = Dictionary(grouping: memories, by: { $0.kind.lowercased() })
        var ordered: [(String, [MemoryItem])] = []
        for k in memoryKinds {
            if let items = dict[k], !items.isEmpty { ordered.append((k, items)) }
        }
        for (k, items) in dict where !memoryKinds.contains(k) && !items.isEmpty {
            ordered.append((k, items))
        }
        return ordered
    }

    private func memoryKindLabel(_ kind: String) -> String {
        switch kind.lowercased() {
        case "context": return "上下文"
        case "experience": return "经验"
        case "preference": return "偏好"
        case "activity": return "活动"
        case "identity": return "身份"
        default: return kind.capitalized
        }
    }
}
