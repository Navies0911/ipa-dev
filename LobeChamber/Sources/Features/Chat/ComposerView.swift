import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ComposerView: View {
    @Bindable var appState: AppState
    var keyboardHeight: CGFloat = 0
    @Environment(\.appTheme) private var theme

    @State private var dictation = SpeechDictationController()
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var isPhotoPickerPresented: Bool = false
    @State private var isFileImporterPresented: Bool = false
    @State private var isCameraPresented: Bool = false
    @State private var previewEffort: ReasoningEffort? = nil
    @FocusState private var isInputFocused: Bool

    private var modelAccent: ModelAccent {
        ModelAccent.resolve(modelId: appState.activeModel?.id, theme: theme)
    }

    private var displayedEffort: ReasoningEffort {
        previewEffort ?? appState.activeReasoningEffort
    }

    private var composerGlowIntensity: Double {
        guard appState.activeModel?.isDirectFlagship == true else { return 1.0 }
        let base = 0.85 + ReasoningEffortSlider.intensity(for: displayedEffort) * 0.40
        return previewEffort != nil ? min(1.32, base * 1.08) : base
    }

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
            } else if appState.isReasoningSliderPresented,
                      let model = appState.activeModel,
                      model.isDirectFlagship {
                ReasoningEffortSlider(
                    levels: model.supportedReasoningEfforts,
                    selection: appState.activeReasoningEffort,
                    accent: modelAccent,
                    compact: false,
                    showHeader: true,
                    showCloseButton: true,
                    hapticsEnabled: appState.settings.hapticsEnabled,
                    onPreviewChange: { previewEffort = $0 },
                    onDragStateChange: { appState.isSuppressingEdgeSwipe = $0 },
                    onClose: {
                        withAnimation(OCMotion.popup) {
                            appState.isReasoningSliderPresented = false
                            previewEffort = nil
                        }
                    },
                    onCommit: { chosen in
                        Task { await appState.setReasoningEffort(chosen) }
                    }
                )
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 13)
                .ocSurfaceRaised(
                    cornerRadius: 20,
                    isFocused: true,
                    accent: modelAccent,
                    glowIntensity: composerGlowIntensity
                )
                .padding(.horizontal, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.97, anchor: .bottom)))
                .zIndex(5)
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

            opaqueDualTierComposer
        }
        .padding(.top, 6)
        .padding(.bottom, keyboardHeight > 0 ? keyboardHeight + 8 : 10)
        .background(KeyboardKeepOpenRegion())
        .background(theme.bgCanvas)
        .animation(OCMotion.popup, value: shouldShowSlashPopover)
        .animation(OCMotion.popup, value: appState.isReasoningSliderPresented)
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
        .onChange(of: appState.activeModel?.id) { _, _ in
            previewEffort = nil
            if appState.activeModel?.isDirectFlagship != true {
                appState.isReasoningSliderPresented = false
            }
        }
        .onChange(of: appState.activeTopicId) { _, _ in
            previewEffort = nil
            appState.isReasoningSliderPresented = false
        }
        .onChange(of: shouldShowSlashPopover) { _, showing in
            if showing {
                appState.isReasoningSliderPresented = false
            }
        }
        .onDisappear {
            appState.isSuppressingEdgeSwipe = false
            appState.isReasoningSliderPresented = false
            previewEffort = nil
            if dictation.isRecording || dictation.isTranscribing {
                dictation.stop(cancelTranscription: true)
            }
        }
    }

    // MARK: - Opaque Dual-Tier Floating Composer
    private var opaqueDualTierComposer: some View {
        let isHighlighted = isInputFocused || appState.isReasoningSliderPresented
        return VStack(spacing: 0) {
            topContextStrips
            inputTierRow
            utilityTierRow
        }
        .ocSurfaceRaised(
            cornerRadius: 24,
            isFocused: isHighlighted,
            accent: modelAccent,
            isGlowingActive: appState.isCurrentChatRunning,
            glowIntensity: composerGlowIntensity
        )
        .animation(OCMotion.layout, value: isHighlighted)
        .animation(.easeInOut(duration: 0.34), value: modelAccent.key)
        .padding(.horizontal, 12)
    }

    @ViewBuilder
    private var topContextStrips: some View {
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
                        .foregroundStyle(modelAccent.primary)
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
        let isFailed: Bool = {
            if case .failed = item.status { return true }
            return false
        }()
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

        return ZStack(alignment: .topTrailing) {
            HStack(spacing: 6) {
                if let thumb = item.thumbnailData, let uiImg = UIImage(data: thumb) {
                    Image(uiImage: uiImg)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 34, height: 34)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                } else {
                    Image(systemName: isFailed ? "exclamationmark.triangle.fill" : (item.isImage ? "photo" : "doc.fill"))
                        .font(.system(size: 16))
                        .foregroundStyle(isFailed ? theme.statusError : theme.textSecondary)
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
                if isFailed {
                    Button {
                        appState.retryPendingAttachment(item.id)
                    } label: {
                        HStack(spacing: 2) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10, weight: .semibold))
                            Text("重试")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(theme.statusError)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(theme.bgElevated.opacity(0.9), in: Capsule())
                    }
                    .buttonStyle(OCTactileButtonStyle(pressedScale: 0.94))
                    .accessibilityLabel("重试上传 \(item.filename)")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(isFailed ? theme.statusErrorBg : theme.bgTile, in: shape)
            .overlay {
                if isFailed {
                    shape.strokeBorder(theme.statusError.opacity(0.35), lineWidth: OCMetrics.hairline)
                }
            }
            .contentShape(shape)
            .onTapGesture {
                if isFailed {
                    appState.retryPendingAttachment(item.id)
                }
            }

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
        case .uploading(let progress):
            HStack(spacing: 4) {
                ProgressView().scaleEffect(0.55).frame(width: 10, height: 10)
                let pct = Int(min(99, max(0, (progress * 100).rounded())))
                Text(pct >= 2 ? "上传中 \(pct)%" : "准备中…")
                    .font(.system(size: 10.5).monospacedDigit())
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
            .tint(modelAccent.primary)
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 6)
        }
    }

    // MARK: - Tier 2: Utility Row
    private var utilityTierRow: some View {
        let isRunning = appState.isCurrentChatRunning
        let canSend = hasText || hasReadyAttachments
        let showSteerSend = isRunning && canSend && appState.activeTopicId != nil
        let showDismissKeyboard = isInputFocused || keyboardHeight > 1
        let showDictation = !hasText || dictation.isRecording || dictation.isTranscribing

        return HStack(spacing: 6) {
            attachMenuButton
                .fixedSize()
            modelPickerButton
                .layoutPriority(0)
            if let model = appState.activeModel, model.isDirectFlagship {
                reasoningEffortButton(for: model)
                    .fixedSize()
            }
            Spacer(minLength: 4)
            if showDismissKeyboard {
                Button {
                    dismissKeyboard()
                } label: {
                    Image(systemName: "keyboard.chevron.compact.down")
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(theme.textSecondary)
                        .frame(width: 34, height: 34)
                        .background(theme.bgTile, in: Circle())
                }
                .buttonStyle(OCTactileButtonStyle(pressedScale: 0.94))
                .fixedSize()
                .transition(.scale(scale: 0.82).combined(with: .opacity))
                .accessibilityLabel("收起键盘")
            }
            if showDictation {
                dictationButton
                    .fixedSize()
                    .transition(.scale(scale: 0.82).combined(with: .opacity))
            }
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
        .animation(OCMotion.popup, value: showDictation)
        .animation(OCMotion.popup, value: showSteerSend)
        .animation(OCMotion.popup, value: showDismissKeyboard)
    }

    private var attachMenuButton: some View {
        Menu {
            Button {
                dismissKeyboard()
                isPhotoPickerPresented = true
            } label: {
                Label("照片图库", systemImage: "photo.on.rectangle")
            }
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button {
                    dismissKeyboard()
                    isCameraPresented = true
                } label: {
                    Label("拍摄照片", systemImage: "camera")
                }
            }
            Button {
                dismissKeyboard()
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
            appState.isReasoningSliderPresented = false
            dismissKeyboard()
            if isMissing {
                Task { await appState.refreshModels() }
            } else {
                appState.isModelPickerPresented = true
            }
        } label: {
            HStack(spacing: 5) {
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
                    ModelAccentDot(accent: modelAccent, size: 7, glowing: isInputFocused || appState.isCurrentChatRunning)
                    Text(model.friendlyLabel)
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .opacity(0.75)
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

    private func reasoningEffortButton(for model: ModelItem) -> some View {
        let active = displayedEffort
        let isCustom = active != .auto && active != .none
        let isOpen = appState.isReasoningSliderPresented
        let tinted = isCustom || isOpen
        return Button {
            guard !model.supportedReasoningEfforts.isEmpty else { return }
            withAnimation(OCMotion.popup) {
                appState.isReasoningSliderPresented.toggle()
            }
            appState.hapticSelectionNonce &+= 1
        } label: {
            HStack(spacing: 5) {
                ReasoningIntensityBars(
                    effort: active,
                    color: tinted ? modelAccent.primary : theme.textSecondary,
                    inactiveColor: theme.textSeparator.opacity(theme.isDark ? 0.5 : 0.65)
                )
                Text(active.shortLabel)
                    .font(.system(size: 12, weight: tinted ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(tinted ? modelAccent.primary : theme.textSecondary)
            .padding(.horizontal, 9)
            .frame(minHeight: 34)
            .background(
                tinted ? modelAccent.softBackground(isDark: theme.isDark) : theme.bgTile,
                in: Capsule()
            )
            .overlay {
                if isOpen {
                    Capsule()
                        .strokeBorder(modelAccent.primary.opacity(theme.isDark ? 0.5 : 0.35), lineWidth: 1.0)
                }
            }
        }
        .buttonStyle(OCTactileButtonStyle(pressedScale: 0.95))
        .accessibilityLabel("推理思考等级：\(active.label)，点击拖动调节")
    }

    private var dictationButton: some View {
        Button {
            let trpc = appState.trpc
            Task {
                await dictation.toggle(
                    currentText: appState.composerText,
                    transcribeAudio: { [trpc] data, mime in
                        try await trpc.transcribeAudio(data: data, mimeType: mime)
                    }
                ) { updated in
                    appState.composerText = updated
                }
            }
        } label: {
            Group {
                if dictation.isTranscribing {
                    ProgressView()
                        .scaleEffect(0.65)
                        .tint(theme.textSecondary)
                } else {
                    Image(systemName: dictation.isRecording ? "waveform" : "mic")
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(dictation.isRecording ? theme.statusError : theme.textSecondary)
                }
            }
            .frame(width: 34, height: 34)
            .background(dictation.isRecording ? theme.statusErrorBg : Color.clear, in: Circle())
            .ocPulse(dictation.isRecording)
        }
        .buttonStyle(.plain)
        .disabled(dictation.isTranscribing)
        .accessibilityLabel(
            dictation.isTranscribing ? "正在自动识别语言…" : (dictation.isRecording ? "停止语音输入" : "语音输入")
        )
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
            appState.isReasoningSliderPresented = false
            previewEffort = nil
            if showSteerSend {
                dismissKeyboard()
                if dictation.isRecording || dictation.isTranscribing { dictation.stop(cancelTranscription: true) }
                Task { await appState.sendCurrentComposer() }
            } else if isRunning {
                let key = appState.activeLiveRun?.runKey ?? appState.activeTopicId ?? appState.activeDraftKey ?? ""
                if !key.isEmpty {
                    Task { await appState.stopRun(key: key) }
                }
            } else {
                dismissKeyboard()
                if dictation.isRecording || dictation.isTranscribing { dictation.stop(cancelTranscription: true) }
                Task { await appState.sendCurrentComposer() }
            }
        } label: {
            let isStopOnly = isRunning && !showSteerSend
            Image(systemName: showSteerSend ? "arrow.up" : (isRunning ? "stop.fill" : "arrow.up"))
                .font(.system(size: isStopOnly ? 12 : 14.5, weight: .bold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(isEnabled ? (isStopOnly ? Color.white : modelAccent.foreground) : theme.textMuted)
                .frame(width: 34, height: 34)
                .background {
                    if !isEnabled {
                        Circle().fill(theme.bgTileInset)
                    } else if isStopOnly {
                        Circle().fill(theme.statusError)
                    } else {
                        Circle().fill(modelAccent.buttonGradient)
                    }
                }
                .shadow(
                    color: isEnabled
                        ? (isStopOnly ? theme.statusError : modelAccent.glow).opacity(theme.isDark ? 0.36 : 0.24)
                        : .clear,
                    radius: isEnabled ? 6 : 0,
                    x: 0,
                    y: 2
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

    private func dismissKeyboard() {
        isInputFocused = false
        dismissGlobalKeyboard()
    }

    private func handlePickedPhotos(_ items: [PhotosPickerItem]) async {
        selectedPhotoItems = []
        var failedCount = 0
        for item in items {
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    failedCount += 1
                    continue
                }
                let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
                let mime = item.supportedContentTypes.first?.preferredMIMEType ?? "image/jpeg"
                let filename = "image-\(UUID().uuidString.prefix(8)).\(ext)"
                appState.attachData(data, filename: filename, mimeType: mime)
            } catch {
                failedCount += 1
            }
        }
        if failedCount > 0 {
            appState.showToast("有 \(failedCount) 张照片读取失败，请重试", isError: true)
        }
    }

    private func handleImportedFiles(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            for url in urls {
                let filename = url.lastPathComponent.isEmpty ? "file-\(UUID().uuidString.prefix(8))" : url.lastPathComponent
                let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                appState.attachFile(at: url, filename: filename, mimeType: mime)
            }
        case .failure(let error):
            if (error as? CancellationError) == nil && (error as NSError).code != NSUserCancelledError {
                appState.showToast("选择文件失败：\(error.localizedDescription)", isError: true)
            }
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
