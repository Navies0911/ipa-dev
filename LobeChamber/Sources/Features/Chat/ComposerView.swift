import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ComposerView: View {
    @Bindable var appState: AppState
    @Environment(\.appTheme) private var theme

    @State private var dictation = SpeechDictationController()
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var isPhotoPickerPresented: Bool = false
    @State private var isFileImporterPresented: Bool = false
    @State private var isCameraPresented: Bool = false
    @State private var isPolishing: Bool = false
    @State private var prePolishBackup: String?
    @FocusState private var isInputFocused: Bool

    private var hasText: Bool {
        !appState.composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var hasReadyAttachments: Bool {
        appState.pendingAttachments.contains {
            if case .ready = $0.status { return true }
            return false
        }
    }

    private var shouldShowSlashPopover: Bool {
        let trimmed = appState.composerText.trimmingCharacters(in: .whitespaces)
        return trimmed.hasPrefix("/") && !trimmed.contains("\n") && !trimmed.contains(" ")
    }

    var body: some View {
        VStack(spacing: 8) {
            if shouldShowSlashPopover {
                SlashCommandPopover(query: appState.composerText) { cmd in
                    applySlashCommand(cmd)
                }
                .padding(.horizontal, 12)
            }

            if let speechErr = dictation.errorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "mic.slash")
                        .font(.system(size: 12.5))
                        .foregroundStyle(theme.statusError)
                    Text(speechErr)
                        .font(.system(size: 12.5))
                        .foregroundStyle(theme.textPrimary)
                    Spacer()
                    Button("关闭") { dictation.errorMessage = nil }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.textMuted)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(theme.statusErrorBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, 12)
            }

            if appState.isActiveTopicBoundToOfflineDevice {
                offlineReadOnlyBar
            } else {
                opaqueDualTierComposer
            }
        }
        .padding(.top, 6)
        .padding(.bottom, isInputFocused ? 8 : 10)
        .background(theme.bgCanvas)
        .animation(OCMotion.popup, value: shouldShowSlashPopover)
        .photosPicker(
            isPresented: $isPhotoPickerPresented,
            selection: $selectedPhotoItems,
            maxSelectionCount: 6,
            matching: .images
        )
        .onChange(of: selectedPhotoItems) { _, items in
            guard !items.isEmpty else { return }
            Task { await handlePickedPhotos(items) }
        }
        .fileImporter(
            isPresented: $isFileImporterPresented,
            allowedContentTypes: [.item],
            allowsMultipleSelection: true
        ) { result in
            handleImportedFiles(result)
        }
        .fullScreenCover(isPresented: $isCameraPresented) {
            CameraPickerView { image in
                isCameraPresented = false
                if let jpeg = image.jpegData(compressionQuality: 0.85) {
                    appState.attachData(jpeg, filename: "photo-\(Int(Date().timeIntervalSince1970)).jpg", mimeType: "image/jpeg")
                }
            } onCancel: {
                isCameraPresented = false
            }
            .ignoresSafeArea()
        }
        .onDisappear {
            if dictation.isRecording {
                dictation.stop()
            }
        }
    }

    // MARK: - Offline Read-Only Bar
    private var offlineReadOnlyBar: some View {
        let deviceName = appState.activeTopicDevice?.displayName ?? "目标设备"
        return VStack(spacing: 10) {
            HStack(spacing: 8) {
                Circle()
                    .stroke(theme.textMuted, lineWidth: 1.5)
                    .frame(width: 8, height: 8)
                Text("\(deviceName) 已离线 · 只读历史记录")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(theme.textSecondary)
                Spacer()
            }
            HStack(spacing: 8) {
                Button {
                    appState.openWorkspace(for: appState.activeTopicDevice?.deviceId, tab: .status)
                } label: {
                    Text("查看重连指南")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(theme.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .ocSurfaceButton(cornerRadius: 10)
                }
                .buttonStyle(OCTactileButtonStyle())

                Button {
                    appState.continueInCloudFromOfflineTopic()
                } label: {
                    Text("在云端继续新对话")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(theme.accentPrimaryFg)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(theme.accentPrimary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(OCTactileButtonStyle())
            }
        }
        .padding(14)
        .background(theme.bgTile, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 12)
    }

    // MARK: - Opaque Dual-Tier Floating Composer
    private var opaqueDualTierComposer: some View {
        VStack(spacing: 0) {
            topContextStrips
            inputTierRow
            utilityTierRow
        }
        .ocSurfaceRaised(cornerRadius: 24, isFocused: isInputFocused)
        .animation(OCMotion.layout, value: isInputFocused)
        .padding(.horizontal, 12)
    }

    @ViewBuilder
    private var topContextStrips: some View {
        if let _ = prePolishBackup {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.accentPrimary)
                Text("已润色提示词")
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.textSecondary)
                Spacer()
                Button("撤销") {
                    if let backup = prePolishBackup {
                        appState.composerText = backup
                        prePolishBackup = nil
                    }
                }
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(theme.accentPrimary)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 2)
        }

        if !appState.pendingAttachments.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(appState.pendingAttachments) { item in
                        attachmentChip(item)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .padding(.bottom, 4)
            }
        }

        if !appState.oneShotToolHints.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(appState.oneShotToolHints, id: \.self) { hint in
                        HStack(spacing: 4) {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 10))
                            Text(hint)
                                .font(.system(size: 12, weight: .medium))
                            Button {
                                appState.oneShotToolHints.removeAll { $0 == hint }
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .bold))
                            }
                            .buttonStyle(.plain)
                        }
                        .foregroundStyle(theme.accentPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(theme.bgTileInset, in: Capsule())
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 8)
            }
        }
    }

    private func attachmentChip(_ item: PendingAttachment) -> some View {
        ZStack(alignment: .topTrailing) {
            HStack(spacing: 6) {
                if let thumb = item.thumbnailData, let uiImg = UIImage(data: thumb) {
                    Image(uiImage: uiImg)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 34, height: 34)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                } else {
                    Image(systemName: "doc.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(theme.textSecondary)
                        .frame(width: 30, height: 34)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.filename)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                        .frame(maxWidth: 110, alignment: .leading)
                    attachmentStatusText(item.status, byteSize: item.byteSize)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(theme.bgTile, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            Button {
                appState.removePendingAttachment(item.id)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(theme.textMuted)
                    .background(theme.bgElevated, in: Circle())
                    .frame(width: 24, height: 24)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .offset(x: 4, y: -4)
        }
    }

    @ViewBuilder
    private func attachmentStatusText(_ status: AttachmentUploadStatus, byteSize: Int64) -> some View {
        switch status {
        case .uploading:
            HStack(spacing: 4) {
                ProgressView().scaleEffect(0.55).frame(width: 10, height: 10)
                Text("上传中…")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.textMuted)
            }
        case .ready:
            Text(Formatters.byteCount(byteSize))
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(theme.textMuted)
        case .failed:
            Text("上传失败")
                .font(.system(size: 10.5))
                .foregroundStyle(theme.statusError)
        }
    }

    // MARK: - Tier 1: Input Row
    private var inputTierRow: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(
                appState.isCurrentChatRunning ? "输入追问以引导当前任务…" : "提问、规划，或输入 / 使用指令…",
                text: $appState.composerText,
                axis: .vertical
            )
            .lineLimit(1...6)
            .font(.system(size: 16))
            .foregroundStyle(theme.textPrimary)
            .focused($isInputFocused)
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 6)
            .onChange(of: appState.composerText) { _, newValue in
                if prePolishBackup != nil && newValue.isEmpty {
                    prePolishBackup = nil
                }
            }
        }
    }

    // MARK: - Tier 2: Utility Row
    private var utilityTierRow: some View {
        let isRunning = appState.isCurrentChatRunning
        let canSend = hasText || hasReadyAttachments
        let showSteerSend = isRunning && canSend && appState.activeTopicId != nil

        return HStack(spacing: 6) {
            attachMenuButton
                .fixedSize()
            modelPickerButton
                .layoutPriority(0)
            toolsButton
                .fixedSize()
            visualModeButton
                .fixedSize()
            if hasText && !isRunning {
                polishButton
                    .fixedSize()
                    .transition(.scale(scale: 0.82).combined(with: .opacity))
            }
            Spacer(minLength: 4)
            dictationButton
                .fixedSize()
            if showSteerSend {
                secondaryStopButton
                    .fixedSize()
                    .transition(.scale(scale: 0.82).combined(with: .opacity))
            }
            primaryActionButton
                .fixedSize()
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
        .padding(.top, 2)
        .animation(OCMotion.popup, value: hasText)
        .animation(OCMotion.popup, value: showSteerSend)
    }

    private var attachMenuButton: some View {
        Menu {
            Button {
                isPhotoPickerPresented = true
            } label: {
                Label("照片图库", systemImage: "photo.on.rectangle")
            }
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button {
                    isCameraPresented = true
                } label: {
                    Label("拍摄照片", systemImage: "camera")
                }
            }
            Button {
                isFileImporterPresented = true
            } label: {
                Label("选择文件", systemImage: "doc")
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(theme.textSecondary)
                .frame(width: 34, height: 34)
                .background(theme.bgTile, in: Circle())
        }
        .accessibilityLabel("添加附件")
    }

    private var modelPickerButton: some View {
        let isLoading = appState.isLoadingModels && appState.activeModel == nil
        let isMissing = !isLoading && appState.activeModel == nil

        return Button {
            if isMissing {
                Task { await appState.refreshModels() }
            } else {
                appState.isModelPickerPresented = true
            }
        } label: {
            HStack(spacing: 4) {
                if isLoading {
                    ProgressView()
                        .scaleEffect(0.6)
                        .frame(width: 12, height: 12)
                    Text("加载模型…")
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1)
                } else if isMissing {
                    Image(systemName: "exclamationmark.circle")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("重载模型")
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1)
                } else if let model = appState.activeModel {
                    if model.id.lowercased().hasPrefix("group/") {
                        Image(systemName: "sparkles")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(theme.accentPrimary)
                    }
                    Text(model.shortLabel)
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                }
            }
            .foregroundStyle(isMissing ? theme.statusError : (isLoading ? theme.textMuted : theme.textSecondary))
            .padding(.horizontal, 10)
            .frame(minHeight: 34)
            .background(isMissing ? theme.statusErrorBg : theme.bgTile, in: Capsule())
        }
        .buttonStyle(OCTactileButtonStyle())
        .accessibilityLabel(isLoading ? "正在加载模型" : (isMissing ? "重新加载模型" : "切换模型"))
    }

    private var visualModeButton: some View {
        let enabled = appState.isVisualModeEnabled
        return Button {
            appState.isVisualModeEnabled.toggle()
            appState.hapticSelectionNonce &+= 1
        } label: {
            Image(systemName: "sparkles.rectangle.stack")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(enabled ? theme.accentPrimary : theme.textSecondary)
                .frame(width: 34, height: 34)
                .background(enabled ? theme.accentSoftBg : theme.bgTile, in: Circle())
        }
        .buttonStyle(OCTactileButtonStyle())
        .accessibilityLabel(enabled ? "关闭可视化卡片模式" : "开启可视化卡片模式")
    }

    private var toolsButton: some View {
        let count = appState.enabledToolBadgeCount
        return Button {
            appState.isToolsHubPresented = true
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "puzzlepiece.extension")
                    .font(.system(size: 12.5))
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                }
            }
            .foregroundStyle(count > 0 ? theme.accentPrimary : theme.textSecondary)
            .padding(.horizontal, count > 0 ? 9 : 8)
            .frame(minWidth: 34, minHeight: 34)
            .background(count > 0 ? theme.accentSoftBg : theme.bgTile, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("工具中心")
    }

    private var polishButton: some View {
        Button {
            guard !isPolishing else { return }
            isPolishing = true
            Task {
                if let backup = await appState.enhanceComposerPrompt() {
                    prePolishBackup = backup
                }
                isPolishing = false
            }
        } label: {
            Group {
                if isPolishing {
                    ProgressView().scaleEffect(0.65)
                } else {
                    Image(systemName: "sparkles")
                        .font(.system(size: 13))
                }
            }
            .foregroundStyle(theme.textSecondary)
            .frame(width: 34, height: 34)
            .background(theme.bgTile, in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(isPolishing)
        .accessibilityLabel("润色提示词")
    }

    private var dictationButton: some View {
        Button {
            Task {
                await dictation.toggle(currentText: appState.composerText) { updated in
                    appState.composerText = updated
                }
            }
        } label: {
            Image(systemName: dictation.isRecording ? "waveform" : "mic")
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(dictation.isRecording ? theme.statusError : theme.textSecondary)
                .frame(width: 34, height: 34)
                .background(dictation.isRecording ? theme.statusErrorBg : Color.clear, in: Circle())
                .ocPulse(dictation.isRecording)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(dictation.isRecording ? "停止语音输入" : "语音输入")
    }

    private var secondaryStopButton: some View {
        Button {
            let key = appState.activeLiveRun?.runKey ?? appState.activeTopicId ?? appState.activeDraftKey ?? ""
            if !key.isEmpty {
                Task { await appState.stopRun(key: key) }
            }
        } label: {
            Image(systemName: "stop.fill")
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(theme.textPrimary)
                .frame(width: 34, height: 34)
                .ocSurfaceButton(cornerRadius: 17)
        }
        .buttonStyle(OCTactileButtonStyle(pressedScale: 0.94))
        .accessibilityLabel("停止生成")
    }

    private var primaryActionButton: some View {
        let isRunning = appState.isCurrentChatRunning
        let canSend = hasText || hasReadyAttachments
        let showSteerSend = isRunning && canSend && appState.activeTopicId != nil
        let isEnabled = isRunning || canSend

        return Button {
            if showSteerSend {
                prePolishBackup = nil
                isInputFocused = false
                if dictation.isRecording { dictation.stop() }
                Task { await appState.sendCurrentComposer() }
            } else if isRunning {
                let key = appState.activeLiveRun?.runKey ?? appState.activeTopicId ?? appState.activeDraftKey ?? ""
                if !key.isEmpty {
                    Task { await appState.stopRun(key: key) }
                }
            } else {
                prePolishBackup = nil
                isInputFocused = false
                if dictation.isRecording { dictation.stop() }
                Task { await appState.sendCurrentComposer() }
            }
        } label: {
            Image(systemName: showSteerSend ? "arrow.up" : (isRunning ? "stop.fill" : "arrow.up"))
                .font(.system(size: isRunning && !showSteerSend ? 12 : 14.5, weight: .bold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(isEnabled ? theme.accentPrimaryFg : theme.textMuted)
                .frame(width: 34, height: 34)
                .background(
                    isEnabled ? theme.accentPrimary : theme.bgTileInset,
                    in: Circle()
                )
        }
        .buttonStyle(OCTactileButtonStyle(pressedScale: 0.94))
        .disabled(!isEnabled)
        .accessibilityLabel(showSteerSend ? "发送追问" : (isRunning ? "停止生成" : "发送"))
    }

    // MARK: - Handlers
    private func applySlashCommand(_ cmd: SlashCommand) {
        appState.composerText = cmd.template
        if let hint = cmd.toolHint, !hint.isEmpty, !appState.oneShotToolHints.contains(hint) {
            appState.oneShotToolHints.append(hint)
        }
        appState.hapticSelectionNonce &+= 1
    }

    private func handlePickedPhotos(_ items: [PhotosPickerItem]) async {
        selectedPhotoItems = []
        for item in items {
            guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
            let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
            let mime = item.supportedContentTypes.first?.preferredMIMEType ?? "image/jpeg"
            let filename = "image-\(UUID().uuidString.prefix(8)).\(ext)"
            appState.attachData(data, filename: filename, mimeType: mime)
        }
    }

    private func handleImportedFiles(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result else { return }
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { continue }
            let filename = url.lastPathComponent
            let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            appState.attachData(data, filename: filename, mimeType: mime)
        }
    }
}

private struct CameraPickerView: UIViewControllerRepresentable {
    let onCapture: (UIImage) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCapture: onCapture, onCancel: onCancel)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let onCapture: (UIImage) -> Void
        let onCancel: () -> Void
        init(onCapture: @escaping (UIImage) -> Void, onCancel: @escaping () -> Void) {
            self.onCapture = onCapture
            self.onCancel = onCancel
        }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage {
                onCapture(image)
            } else {
                onCancel()
            }
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onCancel()
        }
    }
}
