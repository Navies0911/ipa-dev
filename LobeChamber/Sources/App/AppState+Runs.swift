import Foundation
import SwiftUI
import UIKit

extension AppState {
    // MARK: - Attachments
    func attachData(_ data: Data, filename: String, mimeType: String) {
        let size = Int64(data.count)
        if size > FileTransferService.hardMaxFileBytes {
            showToast("单个文件不能超过 200 MB（当前约 \(FileTransferService.formatMB(size)) MB）", isError: true)
            return
        }
        if size > FileTransferService.recommendedMaxFileBytes {
            showToast("大文件（约 \(FileTransferService.formatMB(size)) MB），超过 100 MB 将在分析后更快自动清理（内置解析上限 64 MB）")
        }

        let pending = PendingAttachment(
            filename: filename,
            mimeType: mimeType,
            byteSize: size,
            thumbnailData: nil,
            localFileURL: nil,
            status: .uploading(progress: 0.01)
        )
        pendingAttachments.append(pending)
        let attachmentId = pending.id
        let isImageHint = pending.isImage

        uploadTasks[attachmentId] = Task { [weak self] in
            guard let self else { return }
            do {
                let prepared = try await Task.detached(priority: .userInitiated) {
                    () throws -> (url: URL, filename: String, mimeType: String, byteSize: Int64, thumbnail: Data?, isImage: Bool) in
                    try Task.checkCancellation()
                    if isImageHint && size <= FileTransferService.inlineImageTranscodeLimitBytes {
                        let isHEIC = ImageTranscoder.isHEICOrHEIF(filename: filename, mimeType: mimeType)
                        let out = ImageTranscoder.prepareForUpload(
                            data: data,
                            filename: filename,
                            mimeType: mimeType,
                            maxDimension: 2048,
                            quality: isHEIC ? 0.88 : 0.85
                        )
                        let staged = try FileTransferService.stageData(out.data, id: attachmentId, filename: out.filename)
                        return (staged, out.filename, out.mimeType, Int64(out.data.count), out.thumbnail, true)
                    } else {
                        let staged = try FileTransferService.stageData(data, id: attachmentId, filename: filename)
                        return (staged, filename, mimeType, size, nil, isImageHint)
                    }
                }.value
                guard !Task.isCancelled else {
                    FileTransferService.removeStagedFile(at: prepared.url)
                    return
                }
                if let idx = self.pendingAttachments.firstIndex(where: { $0.id == attachmentId }) {
                    self.pendingAttachments[idx].filename = prepared.filename
                    self.pendingAttachments[idx].mimeType = prepared.mimeType
                    self.pendingAttachments[idx].byteSize = prepared.byteSize
                    self.pendingAttachments[idx].thumbnailData = prepared.thumbnail
                    self.pendingAttachments[idx].localFileURL = prepared.url
                    self.pendingAttachments[idx].status = .uploading(progress: 0.03)
                } else {
                    FileTransferService.removeStagedFile(at: prepared.url)
                    return
                }
                await self.performStagedUpload(
                    attachmentId: attachmentId,
                    fileURL: prepared.url,
                    filename: prepared.filename,
                    mimeType: prepared.mimeType,
                    byteSize: prepared.byteSize,
                    isImage: prepared.isImage,
                    thumbnailData: prepared.thumbnail
                )
            } catch is CancellationError {
                self.uploadTasks.removeValue(forKey: attachmentId)
            } catch {
                self.uploadTasks.removeValue(forKey: attachmentId)
                if let idx = self.pendingAttachments.firstIndex(where: { $0.id == attachmentId }) {
                    self.pendingAttachments[idx].status = .failed(error.localizedDescription)
                }
                self.showToast("附件处理失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func attachFile(at sourceURL: URL, filename: String, mimeType: String) {
        let pending = PendingAttachment(
            filename: filename,
            mimeType: mimeType,
            byteSize: 0,
            thumbnailData: nil,
            localFileURL: nil,
            status: .uploading(progress: 0.01)
        )
        pendingAttachments.append(pending)
        let attachmentId = pending.id
        let isImageHint = pending.isImage

        uploadTasks[attachmentId] = Task { [weak self] in
            guard let self else { return }
            do {
                let prepared = try await Task.detached(priority: .userInitiated) {
                    () throws -> (url: URL, filename: String, mimeType: String, byteSize: Int64, thumbnail: Data?, isImage: Bool) in
                    let accessing = sourceURL.startAccessingSecurityScopedResource()
                    defer {
                        if accessing { sourceURL.stopAccessingSecurityScopedResource() }
                    }
                    try Task.checkCancellation()
                    if let preSize = FileTransferService.fileSizeBytes(at: sourceURL),
                       preSize > FileTransferService.hardMaxFileBytes {
                        throw APIError.preconditionFailed(
                            "单个文件不能超过 200 MB（当前约 \(FileTransferService.formatMB(preSize)) MB）"
                        )
                    }
                    var staged = try FileTransferService.stageFile(from: sourceURL, id: attachmentId, filename: filename)
                    let actualSize = FileTransferService.fileSizeBytes(at: staged) ?? 0
                    if actualSize > FileTransferService.hardMaxFileBytes {
                        FileTransferService.removeStagedFile(at: staged)
                        throw APIError.preconditionFailed(
                            "单个文件不能超过 200 MB（当前约 \(FileTransferService.formatMB(actualSize)) MB）"
                        )
                    }
                    try Task.checkCancellation()
                    if isImageHint && actualSize > 0 && actualSize <= FileTransferService.inlineImageTranscodeLimitBytes,
                       let rawData = try? Data(contentsOf: staged) {
                        let isHEIC = ImageTranscoder.isHEICOrHEIF(filename: filename, mimeType: mimeType)
                        let out = ImageTranscoder.prepareForUpload(
                            data: rawData,
                            filename: filename,
                            mimeType: mimeType,
                            maxDimension: 2048,
                            quality: isHEIC ? 0.88 : 0.85
                        )
                        if out.filename != filename || out.data.count != rawData.count {
                            FileTransferService.removeStagedFile(at: staged)
                            staged = try FileTransferService.stageData(out.data, id: attachmentId, filename: out.filename)
                        }
                        return (staged, out.filename, out.mimeType, Int64(out.data.count), out.thumbnail, true)
                    }
                    return (staged, filename, mimeType, actualSize, nil, isImageHint)
                }.value

                guard !Task.isCancelled else {
                    FileTransferService.removeStagedFile(at: prepared.url)
                    return
                }
                if prepared.byteSize > FileTransferService.recommendedMaxFileBytes {
                    self.showToast("大文件（约 \(FileTransferService.formatMB(prepared.byteSize)) MB），超过 100 MB 将在分析后更快自动清理（内置解析上限 64 MB）")
                }
                if let idx = self.pendingAttachments.firstIndex(where: { $0.id == attachmentId }) {
                    self.pendingAttachments[idx].filename = prepared.filename
                    self.pendingAttachments[idx].mimeType = prepared.mimeType
                    self.pendingAttachments[idx].byteSize = prepared.byteSize
                    self.pendingAttachments[idx].thumbnailData = prepared.thumbnail
                    self.pendingAttachments[idx].localFileURL = prepared.url
                    self.pendingAttachments[idx].status = .uploading(progress: 0.03)
                } else {
                    FileTransferService.removeStagedFile(at: prepared.url)
                    return
                }
                await self.performStagedUpload(
                    attachmentId: attachmentId,
                    fileURL: prepared.url,
                    filename: prepared.filename,
                    mimeType: prepared.mimeType,
                    byteSize: prepared.byteSize,
                    isImage: prepared.isImage,
                    thumbnailData: prepared.thumbnail
                )
            } catch is CancellationError {
                self.uploadTasks.removeValue(forKey: attachmentId)
            } catch let apiErr as APIError {
                self.uploadTasks.removeValue(forKey: attachmentId)
                if case .preconditionFailed = apiErr {
                    self.pendingAttachments.removeAll { $0.id == attachmentId }
                } else if let idx = self.pendingAttachments.firstIndex(where: { $0.id == attachmentId }) {
                    self.pendingAttachments[idx].status = .failed(apiErr.localizedDescription)
                }
                self.showToast(apiErr.localizedDescription, isError: true)
            } catch {
                self.uploadTasks.removeValue(forKey: attachmentId)
                if let idx = self.pendingAttachments.firstIndex(where: { $0.id == attachmentId }) {
                    self.pendingAttachments[idx].status = .failed(error.localizedDescription)
                }
                self.showToast("读取附件失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func retryPendingAttachment(_ id: UUID) {
        guard let idx = pendingAttachments.firstIndex(where: { $0.id == id }) else { return }
        let item = pendingAttachments[idx]
        guard let localURL = item.localFileURL,
              FileManager.default.fileExists(atPath: localURL.path) else {
            pendingAttachments[idx].status = .failed("本地缓存已失效，请重新选择")
            showToast("本地缓存已失效，请重新选择该文件", isError: true)
            return
        }
        uploadTasks.removeValue(forKey: id)?.cancel()
        pendingAttachments[idx].status = .uploading(progress: 0.02)
        hapticSelectionNonce &+= 1
        uploadTasks[id] = Task { [weak self] in
            guard let self else { return }
            await self.performStagedUpload(
                attachmentId: id,
                fileURL: localURL,
                filename: item.filename,
                mimeType: item.mimeType,
                byteSize: item.byteSize,
                isImage: item.isImage,
                thumbnailData: item.thumbnailData
            )
        }
    }

    private func performStagedUpload(
        attachmentId: UUID,
        fileURL: URL,
        filename: String,
        mimeType: String,
        byteSize: Int64,
        isImage: Bool,
        thumbnailData: Data?
    ) async {
        let uploadService = files
        let serverBase = currentServerURL
        defer { uploadTasks.removeValue(forKey: attachmentId) }
        do {
            let uploaded = try await uploadService.uploadFile(
                at: fileURL,
                filename: filename,
                mimeType: mimeType,
                byteSize: byteSize > 0 ? byteSize : nil
            ) { [weak self] progress in
                Task { @MainActor [weak self] in
                    guard let self,
                          let idx = self.pendingAttachments.firstIndex(where: { $0.id == attachmentId }) else { return }
                    if case .uploading = self.pendingAttachments[idx].status {
                        self.pendingAttachments[idx].status = .uploading(progress: progress)
                    }
                }
            }
            guard !Task.isCancelled else { return }
            if isImage {
                let fileId = uploaded.fileId
                let remoteUrl = uploaded.url
                Task.detached(priority: .utility) {
                    var cachedImage: UIImage?
                    if byteSize <= 20 * 1024 * 1024, let data = try? Data(contentsOf: fileURL) {
                        cachedImage = UIImage(data: data)
                    }
                    if cachedImage == nil, let thumb = thumbnailData {
                        cachedImage = UIImage(data: thumb)
                    }
                    if let cachedImage {
                        Self.storeImageInCache(cachedImage, fileId: fileId, remoteUrl: remoteUrl, serverBaseURL: serverBase)
                    }
                }
            }
            if let idx = pendingAttachments.firstIndex(where: { $0.id == attachmentId }) {
                pendingAttachments[idx].status = .ready(fileId: uploaded.fileId, remoteUrl: uploaded.url)
            }
        } catch is CancellationError {
            return
        } catch {
            if let idx = pendingAttachments.firstIndex(where: { $0.id == attachmentId }) {
                pendingAttachments[idx].status = .failed(error.localizedDescription)
            }
            showToast("附件上传失败：\(error.localizedDescription)", isError: true)
        }
    }

    private nonisolated static func storeImageInCache(
        _ image: UIImage,
        fileId: String,
        remoteUrl: String?,
        serverBaseURL: String
    ) {
        let cache = AuthenticatedImageCache.shared
        cache.store(image, forKey: "file:\(fileId)")
        let rel = "/f/\(fileId)"
        cache.store(image, forKey: rel)
        let resolvedRel = AuthenticatedImageFetcher.resolveURLString(rel, serverBaseURL: serverBaseURL)
        if !resolvedRel.isEmpty {
            cache.store(image, forKey: resolvedRel)
        }
        if let remoteUrl, !remoteUrl.isEmpty {
            cache.store(image, forKey: remoteUrl)
            let resolvedRemote = AuthenticatedImageFetcher.resolveURLString(remoteUrl, serverBaseURL: serverBaseURL)
            if !resolvedRemote.isEmpty {
                cache.store(image, forKey: resolvedRemote)
            }
        }
    }

    func removePendingAttachment(_ id: UUID) {
        uploadTasks.removeValue(forKey: id)?.cancel()
        if let existing = pendingAttachments.first(where: { $0.id == id }) {
            FileTransferService.removeStagedFile(at: existing.localFileURL)
        }
        pendingAttachments.removeAll { $0.id == id }
    }

    // MARK: - Send / Steer / Edit / Regenerate
    func sendCurrentComposer() async {
        let raw = composerText.trimmingCharacters(in: .whitespacesAndNewlines)

        let uploading = pendingAttachments.contains {
            if case .uploading = $0.status { return true }
            return false
        }
        if uploading {
            showToast("请等待附件上传完成")
            return
        }

        let hasFailed = pendingAttachments.contains {
            if case .failed = $0.status { return true }
            return false
        }
        if hasFailed {
            showToast("有附件上传失败，请点击「重试」或移除后再发送", isError: true)
            return
        }

        guard !raw.isEmpty || !readyAttachmentIds().isEmpty else { return }

        if isActiveTopicBoundToOfflineDevice {
            showToast("目标设备离线，无法发送。可在云端继续新对话。", isError: true)
            return
        }

        // Verify or lazy-fetch agentId BEFORE clearing composerText & attachments!
        var resolvedAgentId = activeTopic?.agentId
            ?? (activeAgentId.isEmpty ? (agents.first(where: { $0.slug == "inbox" })?.id ?? agents.first?.id ?? "") : activeAgentId)
        if resolvedAgentId.isEmpty {
            _ = await fetchAndApplyAgents()
            resolvedAgentId = activeTopic?.agentId
                ?? (activeAgentId.isEmpty ? (agents.first(where: { $0.slug == "inbox" })?.id ?? agents.first?.id ?? "") : activeAgentId)
        }
        guard !resolvedAgentId.isEmpty else {
            hapticErrorNonce &+= 1
            showToast("助手尚未就绪，请检查网络或重试加载", isError: true)
            return
        }

        let fileIds = readyAttachmentIds()
        let attachmentsSnapshot = pendingAttachments
        let hints = oneShotToolHints
        let finalPrompt = raw.isEmpty ? "请分析附件内容" : raw

        var optimisticImages: [MessageImageItem] = []
        var optimisticFiles: [MessageFileItem] = []
        var stagedURLsToClean: [URL] = []
        let serverBase = currentServerURL
        for item in attachmentsSnapshot {
            if let localURL = item.localFileURL {
                stagedURLsToClean.append(localURL)
            }
            guard case .ready(let fileId, let remoteUrl) = item.status else { continue }
            if item.isImage {
                if AuthenticatedImageCache.shared.image(forKey: "file:\(fileId)") == nil,
                   let thumb = item.thumbnailData,
                   let uiImg = UIImage(data: thumb) {
                    Self.storeImageInCache(uiImg, fileId: fileId, remoteUrl: remoteUrl, serverBaseURL: serverBase)
                }
                optimisticImages.append(MessageImageItem(id: fileId, url: "/f/\(fileId)", alt: item.filename))
            } else {
                optimisticFiles.append(MessageFileItem(
                    id: fileId,
                    name: item.filename,
                    url: remoteUrl ?? "/f/\(fileId)",
                    fileType: item.mimeType,
                    size: item.byteSize
                ))
            }
        }

        composerText = ""
        pendingAttachments = []
        oneShotToolHints = []
        isVisualModeEnabled = false
        hapticSendNonce &+= 1

        let isSteer = isCurrentChatRunning && activeTopicId != nil
        await startAgentRun(
            prompt: finalPrompt,
            displayPrompt: raw,
            topicId: activeTopicId,
            fileIds: fileIds,
            toolHints: hints,
            parentMessageId: nil,
            steer: isSteer,
            restoreDraftOnFailure: (raw, attachmentsSnapshot),
            optimisticImages: optimisticImages,
            optimisticFiles: optimisticFiles,
            stagedURLsToCleanOnSuccess: stagedURLsToClean
        )
    }

    func regenerateTurn(_ turn: NormalizedTurn) async {
        guard let tid = activeTopicId else { return }
        guard !isCurrentChatRunning else { return }
        guard let userTurn = findPrecedingUserTurn(before: turn) else {
            showToast("未找到对应的用户提问", isError: true)
            return
        }
        let agentId = activeTopic?.agentId ?? activeAgentId
        let preservedIds = preservedAttachmentIds(forMessageId: userTurn.id, inTopicId: tid)
        let nextBranchIdx = preparePendingBranch(forUserMessageId: userTurn.id, topicId: tid)
        if !agentId.isEmpty {
            try? await api.updateMessageMetadata(
                id: userTurn.id,
                value: ["activeBranchIndex": .int(nextBranchIdx)],
                agentId: agentId,
                topicId: tid
            )
        }
        await startAgentRun(
            prompt: userTurn.content,
            topicId: tid,
            fileIds: preservedIds,
            toolHints: [],
            parentMessageId: userTurn.id,
            steer: false
        )
    }

    func deleteTurn(_ turn: NormalizedTurn) async {
        guard let tid = activeTopicId else { return }
        let agentId = activeTopic?.agentId ?? activeAgentId
        let idsToDelete = turn.sourceMessageIds.isEmpty ? [turn.id] : turn.sourceMessageIds
        let backup = messagesByTopic[tid] ?? []
        let current = MessageNormalizer.removingMessages(ids: Set(idsToDelete), in: backup)
        storeMessagesInMemory(current, forTopicId: tid)
        do {
            for mid in idsToDelete {
                try await api.removeMessage(id: mid, agentId: agentId, topicId: tid)
            }
            persistMessages(current, forTopicId: tid)
        } catch {
            storeMessagesInMemory(backup, forTopicId: tid)
            showToast("删除消息失败", isError: true)
        }
    }

    func switchBranch(for turn: NormalizedTurn, toIndex newIndex: Int) async {
        guard let tid = activeTopicId else { return }
        guard newIndex >= 0 && newIndex < turn.branchCount else { return }
        let agentId = activeTopic?.agentId ?? activeAgentId
        if let holderId = turn.branchHolderId {
            let current = messagesByTopic[tid] ?? []
            if MessageNormalizer.findMessage(id: holderId, in: current) != nil {
                let updated = MessageNormalizer.updatingMessage(id: holderId, in: current) {
                    $0.activeBranchIndex = newIndex
                }
                storeMessagesInMemory(updated, forTopicId: tid)
            }
            try? await api.updateMessageMetadata(
                id: holderId,
                value: ["activeBranchIndex": .int(newIndex)],
                agentId: agentId,
                topicId: tid
            )
        } else {
            rootBranchIndexByTopic[tid] = newIndex
        }
        hapticSelectionNonce &+= 1
    }

    func beginEditingMessage(id: String, content: String) {
        guard !isCurrentChatRunning, !isActiveTopicBoundToOfflineDevice else { return }
        guard !id.hasPrefix("local-") else { return }
        editingMessageId = id
        editingText = content
        editError = nil
        isSavingEdit = false
    }

    func cancelEditingMessage() {
        editingMessageId = nil
        editingText = ""
        editError = nil
        isSavingEdit = false
    }

    func saveEditedMessage(onlySave: Bool) async {
        guard !isSavingEdit, !isCurrentChatRunning else { return }
        guard let msgId = editingMessageId, let tid = activeTopicId else { return }
        let trimmed = editingText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            editError = "消息内容不能为空"
            return
        }

        let agentId = activeTopic?.agentId ?? activeAgentId
        guard !agentId.isEmpty else {
            editError = "助手尚未就绪，请稍后重试"
            return
        }

        let backup = messagesByTopic[tid] ?? []
        let preservedIds = preservedAttachmentIds(forMessageId: msgId, inTopicId: tid)
        isSavingEdit = true
        editError = nil

        // Update in memory immediately for instant feedback (supports messages inside compressedMessages)
        let updated = MessageNormalizer.updatingMessage(id: msgId, in: backup) {
            $0.content = trimmed
            $0.updatedAt = Date()
        }
        storeMessagesInMemory(updated, forTopicId: tid)

        do {
            try await api.updateMessage(
                id: msgId,
                content: trimmed,
                agentId: agentId,
                topicId: tid,
                clearEditorData: true
            )
            persistMessages(messagesByTopic[tid] ?? updated, forTopicId: tid)
        } catch let err as APIError where err.isUnauthorized {
            storeMessagesInMemory(backup, forTopicId: tid)
            isSavingEdit = false
            handleUnauthorized(err)
            return
        } catch {
            storeMessagesInMemory(backup, forTopicId: tid)
            isSavingEdit = false
            editError = SignInErrorFormatter.describe(error: error)
            hapticErrorNonce &+= 1
            return
        }

        if onlySave {
            cancelEditingMessage()
            hapticSuccessNonce &+= 1
            showToast("已保存修改")
            return
        }

        // 保存并重新发送: advance activeBranchIndex, hide old reply while streaming (startAgentRun enforces model sync)
        let nextBranchIdx = preparePendingBranch(forUserMessageId: msgId, topicId: tid)
        try? await api.updateMessageMetadata(
            id: msgId,
            value: ["activeBranchIndex": .int(nextBranchIdx)],
            agentId: agentId,
            topicId: tid
        )
        cancelEditingMessage()
        hapticSendNonce &+= 1
        await startAgentRun(
            prompt: trimmed,
            topicId: tid,
            fileIds: preservedIds,
            toolHints: [],
            parentMessageId: msgId,
            steer: false
        )
    }

    // Legacy wrappers kept in case any call site still uses them
    func startEditingTurn(_ turn: NormalizedTurn) {
        beginEditingMessage(id: turn.id, content: turn.content)
    }

    func cancelEditing() {
        cancelEditingMessage()
    }

    // MARK: - Dispatch Remote Device Task
    func dispatchDeviceTask(deviceId: String, prompt: String, projectId: String? = nil) async {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        selectedDeviceId = deviceId
        isRightDrawerOpen = false
        await startAgentRun(
            prompt: trimmed,
            topicId: nil,
            fileIds: [],
            toolHints: [],
            parentMessageId: nil,
            steer: false,
            overrideDeviceId: deviceId,
            overrideProjectId: projectId ?? selectedProjectId,
            requireDevice: true
        )
    }

    // MARK: - Core Concurrent RunPool Manager
    func startAgentRun(
        prompt: String,
        displayPrompt: String? = nil,
        topicId: String?,
        fileIds: [String],
        toolHints: [String],
        parentMessageId: String?,
        steer: Bool,
        overrideDeviceId: String? = nil,
        overrideProjectId: String? = nil,
        requireDevice: Bool = false,
        restoreDraftOnFailure: (String, [PendingAttachment])? = nil,
        optimisticImages: [MessageImageItem] = [],
        optimisticFiles: [MessageFileItem] = [],
        stagedURLsToCleanOnSuccess: [URL] = []
    ) async {
        let visiblePrompt = displayPrompt ?? prompt
        let runModel = activeModel
        let runModelId = runModel?.id
        let runProviderId = runModel?.providerId ?? ""
        let runEffort = activeReasoningEffort
        let runModelSupportsEffort = runModel?.isDirectFlagship ?? false

        var agentId = (topicId.flatMap { tid in topics.first(where: { $0.id == tid })?.agentId })
            ?? (activeAgentId.isEmpty ? (agents.first(where: { $0.slug == "inbox" })?.id ?? agents.first?.id ?? "") : activeAgentId)
        if agentId.isEmpty {
            _ = await fetchAndApplyAgents()
            agentId = (topicId.flatMap { tid in topics.first(where: { $0.id == tid })?.agentId })
                ?? (activeAgentId.isEmpty ? (agents.first(where: { $0.slug == "inbox" })?.id ?? agents.first?.id ?? "") : activeAgentId)
        }
        guard !agentId.isEmpty else {
            if let restore = restoreDraftOnFailure, composerText.isEmpty && pendingAttachments.isEmpty {
                composerText = restore.0
                pendingAttachments = restore.1
            }
            showToast("请先等待助手加载完成", isError: true)
            return
        }

        let isNewTopic = (topicId == nil)
        var currentKey = topicId ?? "draft-\(UUID().uuidString)"
        let titleSeed = visiblePrompt.isEmpty
            ? (optimisticFiles.first?.name ?? optimisticImages.first?.alt ?? prompt)
            : visiblePrompt
        let placeholder = isNewTopic ? TopicNaming.placeholderTitle(from: titleSeed) : nil
        let targetDeviceId = overrideDeviceId ?? (isNewTopic ? selectedDeviceId : activeTopic?.metadata?.effectiveDeviceId)
        let targetProjectId = overrideProjectId ?? (isNewTopic ? selectedProjectId : activeTopic?.projectId)
        let targetDirId = targetProjectId.flatMap { workingDirsByProject[$0]?.first?.id }

        var optimisticLocalMessageId: String?
        if steer, let tid = topicId {
            // Appending steer message without destroying existing stream
            optimisticLocalMessageId = appendOptimisticUserMessage(
                prompt: visiblePrompt,
                topicId: tid,
                images: optimisticImages,
                files: optimisticFiles
            )
        } else {
            // NEVER append optimistic user message when branching/editing/regenerating (parentMessageId != nil)!
            if let tid = topicId, parentMessageId == nil {
                optimisticLocalMessageId = appendOptimisticUserMessage(
                    prompt: visiblePrompt,
                    topicId: tid,
                    images: optimisticImages,
                    files: optimisticFiles
                )
            } else if topicId == nil {
                activeDraftKey = currentKey
            }
            let runState = LiveRunState(
                runKey: currentKey,
                operationId: "",
                topicId: topicId ?? "",
                agentId: agentId,
                model: runModelId,
                promptPreview: visiblePrompt,
                placeholderTitle: placeholder,
                branchParentId: parentMessageId,
                status: .connecting,
                deviceId: targetDeviceId,
                projectId: targetProjectId,
                startedAt: Date(),
                optimisticImages: optimisticImages,
                optimisticFiles: optimisticFiles,
                isSettling: false
            )
            liveRuns[currentKey] = runState
            updateClockState()
            scrollToBottomNonce &+= 1
        }

        let taskKey = currentKey
        let capturedOptimisticMsgId = optimisticLocalMessageId
        let knownTopicIdsBeforeSend: Set<String> = isNewTopic ? Set(topics.map(\.id)) : []
        let previousOperationId: String? = topicId.flatMap { tid in
            let liveOp = liveRuns[tid]?.operationId
            if let liveOp, !liveOp.isEmpty { return liveOp }
            return topics.first(where: { $0.id == tid })?.metadata?.runningOperation?.operationId
        }
        let task = Task { [weak self] in
            guard let self else { return }
            var didStartRemoteRun = false
            do {
                // Ensure the HTTP/2 connection is warm before sending mutations after an idle pause.
                _ = await self.trpc.ensureWarmConnection(maxIdleSeconds: 6.5, timeout: 5.0)
                try Task.checkCancellation()

                // Warm the persistent gateway WebSocket concurrently while syncing/executing.
                Task { [weak self] in
                    guard let self else { return }
                    await self.ensureAgentGatewayURL()
                    if case .signedIn = self.authPhase,
                       let gw = self.serverConfig.agentGatewayUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !gw.isEmpty {
                        await self.gatewayHub.prewarm(gatewayUrl: gw)
                    }
                }

                // Ensure any pending selectModel write finishes before validating server state.
                await self.modelSyncTask?.value
                try Task.checkCancellation()

                if let runModelId, !runModelId.isEmpty {
                    let desiredRef = ModelRef(model: runModelId, provider: runProviderId)
                    if !isNewTopic, let tid = topicId, !tid.hasPrefix("draft-") {
                        if self.confirmedTopicModels[tid] != desiredRef {
                            try await self.api.updateTopicModel(id: tid, model: runModelId, provider: runProviderId)
                            try Task.checkCancellation()
                            self.confirmedTopicModels[tid] = desiredRef
                            self.protectedTopicModelUntil[tid] = (desiredRef, Date().addingTimeInterval(25))
                            if let idx = self.topics.firstIndex(where: { $0.id == tid }) {
                                self.topics[idx].model = runModelId
                                self.topics[idx].provider = runProviderId
                            }
                        }
                    }

                    let agObj = self.agents.first(where: { $0.id == agentId })
                    let curEnabled: Bool = {
                        if case .object(let cfg) = agObj?.chatConfig { return cfg["enableReasoningEffort"]?.boolValue ?? false }
                        return false
                    }()
                    let curVal: String? = {
                        if case .object(let p) = agObj?.params { return p["reasoning_effort"]?.stringValue }
                        return nil
                    }()
                    let desiredEnabled = runModelSupportsEffort && runEffort != .auto
                    let needsEffortSync = agObj?.chatConfig == nil
                        || curEnabled != desiredEnabled
                        || (desiredEnabled && curVal != runEffort.rawValue)
                    let needsAgentModelSync = isNewTopic || self.confirmedAgentModels[agentId] != desiredRef
                    let modelProvider = runModel?.providerId ?? ""
                    let effectiveProvider = !runProviderId.isEmpty
                        ? runProviderId
                        : (!modelProvider.isEmpty ? modelProvider : self.defaultProviderId)
                    let needsModelEffortSync = runModelSupportsEffort
                        && !effectiveProvider.isEmpty
                        && self.confirmedModelEfforts["\(effectiveProvider)/\(runModelId)"] != runEffort

                    if needsAgentModelSync || needsEffortSync || needsModelEffortSync {
                        try await self.syncAgentModelAndEffort(
                            agentId: agentId,
                            modelId: runModelId,
                            providerId: effectiveProvider,
                            effort: runEffort,
                            updateModel: needsAgentModelSync
                        )
                        try Task.checkCancellation()
                    }
                }

                if self.connectors.isEmpty {
                    await self.refreshConnectors()
                    try Task.checkCancellation()
                }
                let hintIds = toolHints.compactMap { hint -> String? in
                    self.connectors.first(where: {
                        $0.identifier.lowercased().contains(hint.lowercased()) || $0.name.lowercased().contains(hint.lowercased())
                    })?.identifier
                }
                let resolvedTools = AutoToolRouter.resolveToolIds(
                    prompt: visiblePrompt,
                    hasFiles: !fileIds.isEmpty,
                    pinnedToolIds: hintIds,
                    connectors: self.connectors,
                    autoEnabled: true
                )
                let request = ExecAgentRequest(
                    agentId: agentId,
                    prompt: prompt,
                    topicId: topicId,
                    title: placeholder,
                    projectId: targetProjectId,
                    projectWorkingDirectoryId: targetDirId,
                    deviceId: targetDeviceId,
                    requireDevice: requireDevice,
                    fileIds: fileIds,
                    selectedToolIds: resolvedTools,
                    parentMessageId: parentMessageId,
                    steer: steer
                )

                let sendStartedAt = Date()
                let response = try await self.executeAgentWithRecovery(
                    request: request,
                    startedAt: sendStartedAt,
                    isNewTopic: isNewTopic,
                    placeholder: placeholder,
                    knownTopicIdsBeforeSend: knownTopicIdsBeforeSend,
                    previousOperationId: previousOperationId
                )
                didStartRemoteRun = true
                let resolvedTopicId = response.topicId
                let opId = response.operationId

                if !stagedURLsToCleanOnSuccess.isEmpty {
                    let urls = stagedURLsToCleanOnSuccess
                    Task.detached(priority: .utility) {
                        for u in urls { FileTransferService.removeStagedFile(at: u) }
                    }
                }

                // Check if user aborted the draft while execAgent was in flight!
                if isNewTopic && (self.cancelledDraftKeys.contains(taskKey) || Task.isCancelled) {
                    self.cancelledDraftKeys.remove(taskKey)
                    self.selectedModelOverrideByTopic.removeValue(forKey: taskKey)
                    self.liveRuns.removeValue(forKey: taskKey)
                    self.execTasks.removeValue(forKey: taskKey)
                    if self.activeDraftKey == taskKey { self.activeDraftKey = nil }
                    try? await self.api.interruptTask(operationId: opId, topicId: resolvedTopicId)
                    self.updateClockState()
                    return
                }

                // Atomic draft -> real topicId migration
                if isNewTopic && currentKey != resolvedTopicId {
                    if let runModelId, !runModelId.isEmpty {
                        let initialRef = ModelRef(model: runModelId, provider: runProviderId)
                        self.confirmedTopicModels[resolvedTopicId] = initialRef
                    }
                    let draftOverride = self.selectedModelOverrideByTopic.removeValue(forKey: currentKey)
                    let effectiveModelId = draftOverride?.model ?? runModelId
                    let effectiveProviderId = draftOverride?.provider ?? runProviderId

                    if var run = self.liveRuns.removeValue(forKey: currentKey) {
                        run.runKey = resolvedTopicId
                        run.topicId = resolvedTopicId
                        run.operationId = opId
                        run.assistantMessageId = response.assistantMessageId
                        run.status = .running
                        self.liveRuns[resolvedTopicId] = run
                    }
                    if let existingExec = self.execTasks.removeValue(forKey: currentKey) {
                        self.execTasks[resolvedTopicId] = existingExec
                    }
                    if self.activeDraftKey == currentKey {
                        self.activeDraftKey = nil
                        self.activeTopicId = resolvedTopicId
                    }
                    // Insert optimistic topic row immediately
                    let newTopic = TopicItem(
                        id: resolvedTopicId,
                        title: placeholder,
                        agentId: agentId,
                        projectId: targetProjectId,
                        projectWorkingDirectoryId: targetDirId,
                        status: .running,
                        model: effectiveModelId,
                        provider: effectiveProviderId.isEmpty ? nil : effectiveProviderId,
                        createdAt: Date(),
                        updatedAt: Date(),
                        metadata: TopicMetadata(
                            runningOperation: RunningOperationMeta(operationId: opId, status: "running", assistantMessageId: response.assistantMessageId),
                            deviceId: targetDeviceId,
                            boundDeviceId: targetDeviceId
                        )
                    )
                    if !self.topics.contains(where: { $0.id == resolvedTopicId }) {
                        self.topics.insert(newTopic, at: 0)
                    }
                    if let placeholder, !placeholder.isEmpty {
                        self.protectedTitleUntil[resolvedTopicId] = (placeholder, Date().addingTimeInterval(20))
                    }
                    if let draftOverride {
                        self.selectedModelOverrideByTopic[resolvedTopicId] = draftOverride
                        self.protectedTopicModelUntil[resolvedTopicId] = (draftOverride, Date().addingTimeInterval(25))
                        if draftOverride.model != runModelId || draftOverride.provider != runProviderId {
                            Task { [weak self] in
                                guard let self else { return }
                                if (try? await self.api.updateTopicModel(
                                    id: resolvedTopicId,
                                    model: draftOverride.model,
                                    provider: draftOverride.provider
                                )) != nil {
                                    self.confirmedTopicModels[resolvedTopicId] = draftOverride
                                }
                            }
                        }
                    }
                    _ = self.appendOptimisticUserMessage(
                        prompt: visiblePrompt,
                        topicId: resolvedTopicId,
                        images: optimisticImages,
                        files: optimisticFiles
                    )
                    currentKey = resolvedTopicId
                    self.persistTopics()
                } else {
                    if var run = self.liveRuns[currentKey] {
                        run.operationId = opId
                        run.topicId = resolvedTopicId
                        run.assistantMessageId = response.assistantMessageId
                        run.status = .running
                        self.liveRuns[currentKey] = run
                    }
                    if let idx = self.topics.firstIndex(where: { $0.id == resolvedTopicId }) {
                        self.topics[idx].status = .running
                        self.topics[idx].updatedAt = Date()
                    }
                }

                // Trigger immediate user-prompt-only naming (non-blocking)
                if self.shouldTriggerAutoNaming(topicId: resolvedTopicId, prompt: visiblePrompt, isNewTopic: isNewTopic) {
                    Task { [weak self] in
                        await self?.triggerImmediateTopicNaming(topicId: resolvedTopicId, prompt: visiblePrompt, force: false)
                    }
                }

                // Connect Gateway WS stream (or safety polling inside GatewayStreamClient).
                // When an ambiguous-send recovery detects the run already settled without an active opId,
                // refresh messages directly instead of opening an empty operation stream.
                if opId.isEmpty {
                    await self.loadMessages(forTopicId: resolvedTopicId, forceRemote: true)
                    self.liveRuns.removeValue(forKey: currentKey)
                    await self.refreshTopicsOnly(silent: true)
                } else {
                    await self.ensureAgentGatewayURL()
                    if !steer || self.streamClients[resolvedTopicId] == nil {
                        self.startGatewayStream(
                            topicId: resolvedTopicId,
                            operationId: opId,
                            initialToken: response.token
                        )
                    }
                }
                self.execTasks.removeValue(forKey: currentKey)
                self.updateClockState()
            } catch is CancellationError {
                self.execTasks.removeValue(forKey: currentKey)
                if !didStartRemoteRun, let tid = topicId, let localId = capturedOptimisticMsgId {
                    self.removeLocalMessage(id: localId, inTopicId: tid)
                }
                if isNewTopic {
                    self.cancelledDraftKeys.insert(taskKey)
                    self.selectedModelOverrideByTopic.removeValue(forKey: taskKey)
                }
                self.liveRuns.removeValue(forKey: currentKey)
                if self.activeDraftKey == taskKey { self.activeDraftKey = nil }
                self.updateClockState()
            } catch let err as APIError where err.isUnauthorized {
                self.execTasks.removeValue(forKey: currentKey)
                if !didStartRemoteRun, let tid = topicId, let localId = capturedOptimisticMsgId {
                    self.removeLocalMessage(id: localId, inTopicId: tid)
                }
                self.liveRuns.removeValue(forKey: currentKey)
                self.handleUnauthorized(err)
            } catch {
                self.execTasks.removeValue(forKey: currentKey)
                self.pendingBranchParentIds.removeValue(forKey: currentKey)
                if !didStartRemoteRun {
                    if let tid = topicId, let localId = capturedOptimisticMsgId {
                        self.removeLocalMessage(id: localId, inTopicId: tid)
                    }
                    self.liveRuns.removeValue(forKey: currentKey)
                    if isNewTopic && self.activeDraftKey == taskKey {
                        self.activeDraftKey = nil
                    }
                } else {
                    if var run = self.liveRuns[currentKey] {
                        run.status = .error
                        run.errorMessage = SignInErrorFormatter.describe(error: error)
                        run.completedAt = Date()
                        self.liveRuns[currentKey] = run
                    }
                    if !currentKey.hasPrefix("draft-"),
                       let idx = self.topics.firstIndex(where: { $0.id == currentKey }) {
                        self.topics[idx].status = .failed
                    }
                }
                if let restore = restoreDraftOnFailure,
                   self.composerText.isEmpty && self.pendingAttachments.isEmpty {
                    self.composerText = restore.0
                    self.pendingAttachments = restore.1
                }
                self.hapticErrorNonce &+= 1
                self.showToast("发送失败：\(SignInErrorFormatter.describe(error: error))", isError: true)
                self.updateClockState()
            }
        }
        execTasks[taskKey] = task
    }

    private enum AmbiguousSendProbeResult {
        case found(ExecAgentResponse)
        case notStarted
        case unreachable
    }

    /// Executes `aiAgent.execAgent` with deduplication-safe recovery on ambiguous transport
    /// drops (e.g. -1005 on a silently-closed idle HTTP/2 socket or -1001/502/503/504).
    /// Always checks server state before retrying so a message is never double-submitted.
    private func executeAgentWithRecovery(
        request: ExecAgentRequest,
        startedAt: Date,
        isNewTopic: Bool,
        placeholder: String?,
        knownTopicIdsBeforeSend: Set<String>,
        previousOperationId: String?
    ) async throws -> ExecAgentResponse {
        let maxAttempts = 3
        for attempt in 1...maxAttempts {
            do {
                if attempt > 1 {
                    _ = await trpc.ensureWarmConnection(maxIdleSeconds: 2.0, timeout: 5.0)
                    try Task.checkCancellation()
                }
                return try await api.execAgent(request)
            } catch {
                if error is CancellationError || Task.isCancelled {
                    throw error
                }
                if let apiErr = error as? APIError, apiErr.isUnauthorized {
                    throw apiErr
                }
                guard attempt < maxAttempts, TRPCClient.isAmbiguousTransportError(error) else {
                    throw error
                }
                await DiagnosticsLogger.shared.log(
                    "exec",
                    "execAgent transport drop (attempt \(attempt)/\(maxAttempts)): \(error.localizedDescription); verifying server state"
                )
                await trpc.flushIdleConnections()
                try await Task.sleep(for: .milliseconds(350))
                try Task.checkCancellation()

                _ = await trpc.probeWarmConnection(timeout: 5.0)
                try Task.checkCancellation()

                var probe = await probeAlreadyStartedRun(
                    request: request,
                    startedAt: startedAt,
                    isNewTopic: isNewTopic,
                    placeholder: placeholder,
                    knownTopicIdsBeforeSend: knownTopicIdsBeforeSend,
                    previousOperationId: previousOperationId
                )
                if case .unreachable = probe {
                    try await Task.sleep(for: .milliseconds(600))
                    try Task.checkCancellation()
                    await trpc.flushIdleConnections()
                    _ = await trpc.probeWarmConnection(timeout: 5.0)
                    probe = await probeAlreadyStartedRun(
                        request: request,
                        startedAt: startedAt,
                        isNewTopic: isNewTopic,
                        placeholder: placeholder,
                        knownTopicIdsBeforeSend: knownTopicIdsBeforeSend,
                        previousOperationId: previousOperationId
                    )
                }

                switch probe {
                case .found(let recovered):
                    await DiagnosticsLogger.shared.log(
                        "exec",
                        "Recovered already-started run topic=\(recovered.topicId) op=\(recovered.operationId)"
                    )
                    return recovered
                case .notStarted:
                    await DiagnosticsLogger.shared.log(
                        "exec",
                        "Confirmed not started on server; retrying execAgent (\(attempt + 1)/\(maxAttempts))"
                    )
                    continue
                case .unreachable:
                    throw error
                }
            }
        }
        throw APIError.networkError("发送失败，请重试。")
    }

    private func probeAlreadyStartedRun(
        request: ExecAgentRequest,
        startedAt: Date,
        isNewTopic: Bool,
        placeholder: String?,
        knownTopicIdsBeforeSend: Set<String>,
        previousOperationId: String?
    ) async -> AmbiguousSendProbeResult {
        let cutoff = startedAt.addingTimeInterval(-5)
        let trimmedPrompt = request.prompt.trimmingCharacters(in: .whitespacesAndNewlines)

        if !isNewTopic, let tid = request.topicId, !tid.isEmpty {
            let recentTopics = try? await api.getRecentTopics(limit: 15)
            let remoteMessages = try? await api.getMessages(agentId: request.agentId, topicId: tid)
            if recentTopics == nil && remoteMessages == nil {
                return .unreachable
            }
            if let topic = recentTopics?.first(where: { $0.id == tid }),
               let ro = topic.metadata?.runningOperation,
               !ro.operationId.isEmpty,
               ro.operationId != previousOperationId,
               !settledOperationIds.contains(ro.operationId) {
                return .found(ExecAgentResponse(
                    operationId: ro.operationId,
                    topicId: tid,
                    assistantMessageId: ro.assistantMessageId
                ))
            }
            if let remoteMessages {
                let flatRemote = MessageNormalizer.flattenRaw(remoteMessages)
                let recentUser = flatRemote.reversed().first { msg in
                    msg.role == "user"
                        && (msg.createdAt ?? .distantPast) >= cutoff
                        && (trimmedPrompt.isEmpty || msg.content.trimmingCharacters(in: .whitespacesAndNewlines) == trimmedPrompt)
                }
                let recentAssistant = flatRemote.reversed().first { msg in
                    msg.role == "assistant"
                        && (msg.createdAt ?? .distantPast) >= cutoff
                }
                if recentUser != nil && (recentAssistant != nil || request.steer) {
                    return .found(ExecAgentResponse(
                        operationId: "",
                        topicId: tid,
                        assistantMessageId: recentAssistant?.id,
                        userMessageId: recentUser?.id
                    ))
                }
                if let parentId = request.parentMessageId,
                   let branchAssistant = recentAssistant,
                   branchAssistant.parentId == parentId {
                    return .found(ExecAgentResponse(
                        operationId: "",
                        topicId: tid,
                        assistantMessageId: branchAssistant.id
                    ))
                }
            }
            return .notStarted
        }

        guard let recentTopics = try? await api.getRecentTopics(limit: 10) else {
            return .unreachable
        }
        let candidates = recentTopics.filter { topic in
            !knownTopicIdsBeforeSend.contains(topic.id)
                && (topic.createdAt ?? topic.updatedAt ?? .distantPast) >= cutoff
        }
        for topic in candidates {
            if let ro = topic.metadata?.runningOperation,
               !ro.operationId.isEmpty,
               !settledOperationIds.contains(ro.operationId) {
                return .found(ExecAgentResponse(
                    operationId: ro.operationId,
                    topicId: topic.id,
                    assistantMessageId: ro.assistantMessageId
                ))
            }
            if let placeholder, !placeholder.isEmpty,
               topic.title?.trimmingCharacters(in: .whitespacesAndNewlines) == placeholder {
                return .found(ExecAgentResponse(operationId: "", topicId: topic.id))
            }
            if let msgs = try? await api.getMessages(agentId: request.agentId, topicId: topic.id),
               MessageNormalizer.flattenRaw(msgs).contains(where: { $0.role == "user" && $0.content.trimmingCharacters(in: .whitespacesAndNewlines) == trimmedPrompt }) {
                return .found(ExecAgentResponse(operationId: "", topicId: topic.id))
            }
        }
        return .notStarted
    }

    func attachToExistingOperation(topicId: String, operationId: String) {
        guard !operationId.isEmpty, !settledOperationIds.contains(operationId) else { return }
        if streamClients[topicId] != nil { return }
        let topic = topics.first(where: { $0.id == topicId })
        liveRuns[topicId] = LiveRunState(
            runKey: topicId,
            operationId: operationId,
            topicId: topicId,
            agentId: topic?.agentId ?? activeAgentId,
            model: topic?.model,
            assistantMessageId: topic?.metadata?.runningOperation?.assistantMessageId,
            status: topic?.status == .waitingForHuman ? .waitingForHuman : .connecting,
            deviceId: topic?.metadata?.effectiveDeviceId,
            projectId: topic?.projectId,
            startedAt: topic?.updatedAt ?? Date()
        )
        startGatewayStream(topicId: topicId, operationId: operationId, initialToken: nil)
        updateClockState()
    }

    func reconcileRemoteRunningTopics(_ list: [TopicItem]) {
        for topic in list {
            guard isTopicVisible(topic),
                  topic.status == .running || topic.status == .waitingForHuman,
                  let opId = topic.metadata?.runningOperation?.operationId,
                  !opId.isEmpty,
                  !settledOperationIds.contains(opId),
                  liveRuns[topic.id] == nil else { continue }
            if topic.status == .waitingForHuman {
                Task { await fetchInterventions(operationId: opId) }
            }
            if topic.id == activeTopicId {
                attachToExistingOperation(topicId: topic.id, operationId: opId)
            }
        }
    }

    private func startGatewayStream(topicId: String, operationId: String, initialToken: String?) {
        nextStreamGeneration &+= 1
        let generation = nextStreamGeneration
        streamGenerations[topicId] = generation

        streamTasks[topicId]?.cancel()
        if let oldClient = streamClients[topicId] {
            Task { await oldClient.stop() }
        }

        if let tok = initialToken, !tok.isEmpty {
            let hub = gatewayHub
            Task { await hub.updateToken(tok) }
        }

        let client = GatewayStreamClient(
            gatewayUrl: serverConfig.agentGatewayUrl,
            operationId: operationId,
            topicId: topicId,
            initialToken: initialToken,
            api: api,
            urlSession: trpc.wsSession,
            hub: gatewayHub
        )
        streamClients[topicId] = client

        streamTasks[topicId] = Task { [weak self] in
            let stream = await client.start()
            for await event in stream {
                guard !Task.isCancelled, let self, self.streamGenerations[topicId] == generation else { break }
                self.handleStreamEvent(event, topicId: topicId, operationId: operationId)
            }
            guard let self, self.streamGenerations[topicId] == generation else { return }
            self.flushStreamBuffers(for: topicId)
            self.streamClients.removeValue(forKey: topicId)
            self.streamTasks.removeValue(forKey: topicId)

            // Reconcile if the stream ended unexpectedly while the run still appears active.
            if !Task.isCancelled,
               let run = self.liveRuns[topicId],
               run.operationId == operationId,
               !run.isSettling,
               (run.status == .running || run.status == .connecting) {
                await self.reconcileEndedStream(topicId: topicId, operationId: operationId, generation: generation)
            }
            self.updateClockState()
        }
    }

    private func reconcileEndedStream(topicId: String, operationId: String, generation: UInt64) async {
        guard !operationId.isEmpty, streamGenerations[topicId] == generation else { return }
        do {
            guard let status = try await api.getOperationStatus(operationId: operationId) else {
                guard streamGenerations[topicId] == generation else { return }
                handleStreamEvent(.completed(reason: "completed"), topicId: topicId, operationId: operationId)
                return
            }
            guard streamGenerations[topicId] == generation else { return }
            var parser = GatewayStreamParser(operationId: operationId)
            let output = parser.evaluateOperationStatus(status)
            for event in output.events {
                handleStreamEvent(event, topicId: topicId, operationId: operationId)
            }
            if output.action == nil,
               let run = liveRuns[topicId],
               !run.isSettling,
               (run.status == .running || run.status == .connecting),
               streamClients[topicId] == nil {
                startGatewayStream(topicId: topicId, operationId: operationId, initialToken: nil)
            }
        } catch let err as APIError where err.isUnauthorized {
            handleUnauthorized(err)
        } catch {
            guard streamGenerations[topicId] == generation else { return }
            await loadMessages(forTopicId: topicId, forceRemote: true)
        }
    }

    private func scheduleStreamFlush(for topicId: String) {
        if streamFlushTasks[topicId] != nil { return }
        let delayMs = (liveRuns[topicId]?.streamingText.count ?? 0) < 10_000 ? 32 : 60
        streamFlushTasks[topicId] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard !Task.isCancelled, let self else { return }
            self.flushStreamBuffers(for: topicId)
        }
    }

    private func flushStreamBuffers(for topicId: String) {
        streamFlushTasks.removeValue(forKey: topicId)?.cancel()
        let pendingText = pendingStreamText.removeValue(forKey: topicId)
        let pendingReason = pendingStreamReasoning.removeValue(forKey: topicId)
        guard pendingText != nil || pendingReason != nil else { return }
        guard var run = liveRuns[topicId] else { return }
        run.status = .running
        if let pt = pendingText {
            run.streamingText = pt.replace ? pt.text : (run.streamingText + pt.text)
        }
        if let pr = pendingReason {
            run.streamingReasoning = pr.replace ? pr.text : (run.streamingReasoning + pr.text)
        }
        liveRuns[topicId] = run
    }

    private func clearStreamBuffers(for topicId: String) {
        streamFlushTasks.removeValue(forKey: topicId)?.cancel()
        pendingStreamText.removeValue(forKey: topicId)
        pendingStreamReasoning.removeValue(forKey: topicId)
    }

    private func handleStreamEvent(_ event: GatewayStreamEvent, topicId: String, operationId: String) {
        switch event {
        case .connected:
            if var run = liveRuns[topicId], run.status == .connecting {
                run.status = .running
                liveRuns[topicId] = run
            }
        case .text(let chunk, let replace):
            if replace {
                pendingStreamText[topicId] = PendingStreamChunk(text: chunk, replace: true)
            } else if var existing = pendingStreamText[topicId] {
                existing.text += chunk
                pendingStreamText[topicId] = existing
            } else {
                pendingStreamText[topicId] = PendingStreamChunk(text: chunk, replace: false)
            }
            if !chunk.isEmpty && (liveRuns[topicId]?.streamingText.isEmpty ?? true) {
                flushStreamBuffers(for: topicId)
            } else {
                scheduleStreamFlush(for: topicId)
            }
        case .reasoning(let chunk, let replace):
            if replace {
                pendingStreamReasoning[topicId] = PendingStreamChunk(text: chunk, replace: true)
            } else if var existing = pendingStreamReasoning[topicId] {
                existing.text += chunk
                pendingStreamReasoning[topicId] = existing
            } else {
                pendingStreamReasoning[topicId] = PendingStreamChunk(text: chunk, replace: false)
            }
            if !chunk.isEmpty && (liveRuns[topicId]?.streamingReasoning.isEmpty ?? true) {
                flushStreamBuffers(for: topicId)
            } else {
                scheduleStreamFlush(for: topicId)
            }
        case .toolUpdate(let tool):
            flushStreamBuffers(for: topicId)
            if var run = liveRuns[topicId] {
                run.status = .running
                if let idx = run.activeTools.firstIndex(where: { $0.id == tool.id }) {
                    run.activeTools[idx] = tool
                } else {
                    run.activeTools.append(tool)
                }
                liveRuns[topicId] = run
            }
        case .step(let count):
            flushStreamBuffers(for: topicId)
            if var run = liveRuns[topicId] {
                run.stepCount = count
                liveRuns[topicId] = run
            }
        case .syncNeeded:
            flushStreamBuffers(for: topicId)
            let now = Date()
            if let last = lastSyncNeededAt[topicId], now.timeIntervalSince(last) < 1.2 {
                return
            }
            lastSyncNeededAt[topicId] = now
            Task { await loadMessages(forTopicId: topicId, forceRemote: true) }
        case .needsHumanInput:
            flushStreamBuffers(for: topicId)
            let wasAlreadyWaiting = liveRuns[topicId]?.status == .waitingForHuman
            if var run = liveRuns[topicId] {
                run.status = .waitingForHuman
                liveRuns[topicId] = run
            }
            if let idx = topics.firstIndex(where: { $0.id == topicId }) {
                topics[idx].status = .waitingForHuman
            }
            if !wasAlreadyWaiting {
                Task { await fetchInterventions(operationId: operationId) }
                let title = topics.first(where: { $0.id == topicId })?.displayTitle ?? "对话"
                scheduleLocalNotification(title: "需要你的确认", body: "「\(title)」正在等待人工审批", topicId: topicId)
                if activeTopicId != topicId {
                    showToast("「\(title)」等待你的确认", topicId: topicId)
                }
            }
            updateClockState()
        case .completed(let reason):
            flushStreamBuffers(for: topicId)
            if !operationId.isEmpty {
                settledOperationIds.insert(operationId)
            }
            let isInterrupted = reason.lowercased().contains("interrupt") || reason.lowercased().contains("cancel")
            let isViewing = (activeTopicId == topicId && isSceneActive)
            let streamedTextSnapshot = liveRuns[topicId]?.streamingText.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let streamedReasoningSnapshot = liveRuns[topicId]?.streamingReasoning.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let streamedToolsCount = liveRuns[topicId]?.activeTools.count ?? 0
            let expectedAssistantId = liveRuns[topicId]?.assistantMessageId
            let expectedBranchParent = liveRuns[topicId]?.branchParentId
            let runStartedAt = liveRuns[topicId]?.startedAt ?? Date()
            let runModelId = liveRuns[topicId]?.model
            let runAgentId = liveRuns[topicId]?.agentId

            if var run = liveRuns[topicId] {
                if isInterrupted {
                    run.status = .interrupted
                }
                // Stop spinner immediately while keeping streamed text visible during DB handoff.
                run.isSettling = true
                run.completedAt = Date()
                liveRuns[topicId] = run
            }
            pendingInterventions.removeValue(forKey: operationId)
            if let idx = topics.firstIndex(where: { $0.id == topicId }) {
                topics[idx].status = isInterrupted ? .active : (isViewing ? .active : .unread)
                topics[idx].updatedAt = Date()
                var meta = topics[idx].metadata ?? TopicMetadata()
                meta.runningOperation = nil
                if !operationId.isEmpty {
                    meta.lastSettledOperationId = operationId
                }
                topics[idx].metadata = meta
            }
            persistTopics()
            updateClockState()

            if isViewing && !isInterrupted {
                Task { [weak self] in
                    try? await self?.api.markTopicRead(id: topicId)
                }
            }

            let title = topics.first(where: { $0.id == topicId })?.displayTitle ?? "对话"
            completionTasks[topicId]?.cancel()
            completionTasks[topicId] = Task { [weak self] in
                guard let self else { return }
                let delaysMs: [UInt64] = [0, 250, 450, 750, 1100, 1500]
                var foundReply = isInterrupted
                for delay in delaysMs {
                    if Task.isCancelled { return }
                    if delay > 0 {
                        try? await Task.sleep(for: .milliseconds(delay))
                        if Task.isCancelled { return }
                    }
                    await self.loadMessages(forTopicId: topicId, forceRemote: true)
                    if isInterrupted {
                        foundReply = true
                        break
                    }
                    let rawPersisted = (self.messagesByTopic[topicId] ?? []).filter { !$0.id.hasPrefix("local-") }
                    let flatPersisted = MessageNormalizer.flattenRaw(rawPersisted)
                    let isMeaningful: (ChatMessage) -> Bool = { m in
                        let trimmed = m.content.trimmingCharacters(in: .whitespacesAndNewlines)
                        let hasText = !trimmed.isEmpty && !MessageNormalizer.isLoadingPlaceholder(trimmed)
                        return hasText || !m.tools.isEmpty || m.errorMessage != nil
                    }
                    let hasExpectedId = expectedAssistantId.map { eid in
                        flatPersisted.contains { $0.id == eid && isMeaningful($0) }
                    } ?? false
                    let hasNewAssistant = flatPersisted.contains {
                        $0.role == "assistant"
                            && ($0.createdAt ?? $0.updatedAt ?? .distantPast) >= runStartedAt.addingTimeInterval(-5)
                            && isMeaningful($0)
                    }
                    let hasNewBranchChild = expectedBranchParent.map { pid in
                        flatPersisted.contains { $0.parentId == pid && $0.role == "assistant" && isMeaningful($0) }
                    } ?? false
                    let hasNormalizedAssistant: Bool = {
                        let normalized = MessageNormalizer.normalize(rawPersisted)
                        guard let lastTurn = normalized.last, lastTurn.role == "assistant" else { return false }
                        let trimmed = lastTurn.content.trimmingCharacters(in: .whitespacesAndNewlines)
                        let hasText = !trimmed.isEmpty && !MessageNormalizer.isLoadingPlaceholder(trimmed)
                        let meaningful = hasText || !lastTurn.tools.isEmpty || lastTurn.errorMessage != nil
                        guard meaningful else { return false }
                        if let eid = expectedAssistantId, lastTurn.id == eid || lastTurn.sourceMessageIds.contains(eid) {
                            return true
                        }
                        if let created = lastTurn.createdAt, created >= runStartedAt.addingTimeInterval(-5) {
                            return true
                        }
                        return false
                    }()
                    if hasExpectedId || hasNewAssistant || hasNewBranchChild || hasNormalizedAssistant {
                        foundReply = true
                        break
                    }
                }
                guard !Task.isCancelled else { return }
                let isSameRun = self.liveRuns[topicId] == nil
                    || self.liveRuns[topicId]?.operationId == operationId
                    || self.liveRuns[topicId]?.operationId.isEmpty == true
                if isSameRun {
                    if !foundReply && !isInterrupted && (!streamedTextSnapshot.isEmpty || streamedToolsCount > 0) {
                        self.patchFallbackAssistantMessage(
                            topicId: topicId,
                            operationId: operationId,
                            expectedAssistantId: expectedAssistantId,
                            branchParentId: expectedBranchParent,
                            content: streamedTextSnapshot,
                            reasoning: streamedReasoningSnapshot.isEmpty ? nil : streamedReasoningSnapshot,
                            model: runModelId,
                            agentId: runAgentId
                        )
                        Task { [weak self] in
                            try? await Task.sleep(for: .seconds(3))
                            guard !Task.isCancelled, let self else { return }
                            await self.loadMessages(forTopicId: topicId, forceRemote: true)
                        }
                    }
                    self.pendingBranchParentIds.removeValue(forKey: topicId)
                    let currentlyViewing = (self.activeTopicId == topicId)
                    if currentlyViewing || isInterrupted {
                        self.liveRuns.removeValue(forKey: topicId)
                        if currentlyViewing && !isViewing && !isInterrupted {
                            Task { [weak self] in
                                try? await self?.api.markTopicRead(id: topicId)
                            }
                        }
                    } else if var finished = self.liveRuns[topicId] {
                        finished.status = .completed
                        finished.isSettling = false
                        self.liveRuns[topicId] = finished
                    }
                }
                self.completionTasks.removeValue(forKey: topicId)
                self.updateClockState()
            }
            if !isInterrupted {
                hapticCompleteNonce &+= 1
                if !isViewing {
                    showToast("「\(title)」已完成回复", topicId: topicId)
                    scheduleLocalNotification(title: "任务已完成", body: "「\(title)」已有新回复", topicId: topicId)
                }
            }
        case .failed(let message):
            flushStreamBuffers(for: topicId)
            if !operationId.isEmpty {
                settledOperationIds.insert(operationId)
            }
            pendingBranchParentIds.removeValue(forKey: topicId)
            if var run = liveRuns[topicId] {
                run.status = .error
                run.isSettling = false
                run.errorMessage = message
                run.completedAt = Date()
                liveRuns[topicId] = run
            }
            if let idx = topics.firstIndex(where: { $0.id == topicId }) {
                topics[idx].status = .failed
                topics[idx].updatedAt = Date()
                var meta = topics[idx].metadata ?? TopicMetadata()
                meta.runningOperation = nil
                topics[idx].metadata = meta
            }
            persistTopics()
            hapticErrorNonce &+= 1
            let title = topics.first(where: { $0.id == topicId })?.displayTitle ?? "对话"
            showToast("「\(title)」执行失败", isError: true, topicId: topicId)
            scheduleLocalNotification(title: "任务执行失败", body: "「\(title)」：\(message)", topicId: topicId)
            updateClockState()
        case .unauthorized:
            clearStreamBuffers(for: topicId)
            handleUnauthorized(APIError.unauthorized("Gateway unauthorized"))
        }
    }

    func stopRun(key: String) async {
        hapticSendNonce &+= 1
        if key.hasPrefix("draft-") {
            cancelledDraftKeys.insert(key)
            execTasks[key]?.cancel()
            execTasks.removeValue(forKey: key)
            liveRuns.removeValue(forKey: key)
            if activeDraftKey == key { activeDraftKey = nil }
            updateClockState()
            return
        }

        let opId = liveRuns[key]?.operationId ?? topics.first(where: { $0.id == key })?.metadata?.runningOperation?.operationId
        if let opId, !opId.isEmpty {
            settledOperationIds.insert(opId)
        }
        nextStreamGeneration &+= 1
        streamGenerations[key] = nextStreamGeneration
        completionTasks.removeValue(forKey: key)?.cancel()
        clearStreamBuffers(for: key)
        streamTasks[key]?.cancel()
        streamTasks.removeValue(forKey: key)
        if let client = streamClients.removeValue(forKey: key) {
            await client.stop()
        }
        execTasks[key]?.cancel()
        execTasks.removeValue(forKey: key)
        liveRuns.removeValue(forKey: key)
        pendingBranchParentIds.removeValue(forKey: key)
        if let idx = topics.firstIndex(where: { $0.id == key }) {
            topics[idx].status = .active
            var meta = topics[idx].metadata ?? TopicMetadata()
            meta.runningOperation = nil
            topics[idx].metadata = meta
        }
        updateClockState()

        do {
            try await api.interruptTask(operationId: opId?.isEmpty == false ? opId : nil, topicId: key)
            await loadMessages(forTopicId: key, forceRemote: true)
        } catch {
            showToast("停止任务失败：\(error.localizedDescription)", isError: true)
        }
    }

    func stopAllLiveRuns() {
        for (_, task) in streamFlushTasks { task.cancel() }
        streamFlushTasks.removeAll()
        for (_, task) in completionTasks { task.cancel() }
        completionTasks.removeAll()
        streamGenerations.removeAll()
        pendingStreamText.removeAll()
        pendingStreamReasoning.removeAll()
        for (_, task) in execTasks { task.cancel() }
        execTasks.removeAll()
        for (_, task) in streamTasks { task.cancel() }
        streamTasks.removeAll()
        let clients = Array(streamClients.values)
        streamClients.removeAll()
        Task {
            for client in clients { await client.stop() }
        }
    }

    // MARK: - Interventions
    func fetchInterventions(operationId: String) async {
        guard !operationId.isEmpty else { return }
        if let items = try? await api.getPendingInterventions(operationId: operationId) {
            pendingInterventions[operationId] = items
        }
    }

    func pollInterventionsForActiveRuns() async {
        let waitingOps = liveRuns.values
            .filter { $0.status == .waitingForHuman && !$0.operationId.isEmpty }
            .map(\.operationId)
        for opId in waitingOps {
            await fetchInterventions(operationId: opId)
        }
    }

    func resolveIntervention(_ item: PendingIntervention, approved: Bool, responseText: String? = nil) async {
        guard let opId = item.operationId ?? activeLiveRun?.operationId, !opId.isEmpty else { return }
        do {
            try await api.resolveIntervention(
                operationId: opId,
                toolCallId: item.toolCallId,
                approved: approved,
                responseText: responseText
            )
            pendingInterventions[opId]?.removeAll { $0.id == item.id }
            if let entry = liveRuns.first(where: { $0.value.operationId == opId }) {
                var run = entry.value
                run.status = .running
                liveRuns[entry.key] = run
                if let idx = topics.firstIndex(where: { $0.id == entry.key }) {
                    topics[idx].status = .running
                }
            }
            hapticSuccessNonce &+= 1
            updateClockState()
        } catch {
            showToast("提交审批失败：\(error.localizedDescription)", isError: true)
        }
    }

    // MARK: - Immediate User-Prompt-Only Topic Naming
    private func shouldTriggerAutoNaming(topicId: String, prompt: String, isNewTopic: Bool) -> Bool {
        guard settings.autoNameTopics else { return false }
        guard !settings.manuallyRenamedTopicIds.contains(topicId) else { return false }
        guard !TopicNaming.isGreetingOrFiller(prompt) else { return false }
        if isNewTopic { return true }
        // Re-check if the earlier topic only had a greeting/default title and this is the first substantive turn
        if let currentTitle = topics.first(where: { $0.id == topicId })?.title?.trimmingCharacters(in: .whitespacesAndNewlines),
           !currentTitle.isEmpty {
            let looksDefault = currentTitle == "New Chat" || currentTitle == "新对话" || TopicNaming.isGreetingOrFiller(currentTitle)
            if !looksDefault { return false }
        }
        return true
    }

    func triggerImmediateTopicNaming(topicId: String, prompt: String, force: Bool) async {
        if !force && settings.manuallyRenamedTopicIds.contains(topicId) { return }
        guard let fast = resolveFastModel() else { return }
        let startVersion = (titleVersions[topicId] ?? 0) + 1
        titleVersions[topicId] = startVersion
        namingTopicIds.insert(topicId)
        defer { namingTopicIds.remove(topicId) }

        do {
            guard let raw = try await api.summarizeTopicTitle(
                prompt: prompt,
                topicId: topicId,
                provider: fast.provider,
                model: fast.model
            ) else { return }
            let cleaned = TopicNaming.cleanGeneratedTitle(raw)
            guard !cleaned.isEmpty else { return }
            guard titleVersions[topicId] == startVersion else { return }
            if !force && settings.manuallyRenamedTopicIds.contains(topicId) { return }

            protectedTitleUntil[topicId] = (cleaned, Date().addingTimeInterval(20))
            if let idx = topics.firstIndex(where: { $0.id == topicId }) {
                topics[idx].title = cleaned
                persistTopics()
            }
            try? await api.updateTopic(id: topicId, title: cleaned)
        } catch {
            await DiagnosticsLogger.shared.log("naming", "Auto-name failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Private Helpers
    private func readyAttachmentIds() -> [String] {
        pendingAttachments.compactMap { item in
            if case .ready(let fileId, _) = item.status { return fileId }
            return nil
        }
    }

    @discardableResult
    private func appendOptimisticUserMessage(
        prompt: String,
        topicId: String,
        images: [MessageImageItem] = [],
        files: [MessageFileItem] = []
    ) -> String {
        var current = messagesByTopic[topicId] ?? []
        let activeTurns = MessageNormalizer.normalize(
            current,
            rootBranchIndex: rootBranchIndexByTopic[topicId],
            allowPendingBranch: pendingBranchParentIds[topicId] != nil
        )
        let tailParentId = activeTurns.last?.sourceMessageIds.last
            ?? activeTurns.last?.id
            ?? current.last(where: { $0.role != "tool" })?.id
        let localId = "local-\(UUID().uuidString)"
        let optimistic = ChatMessage(
            id: localId,
            role: "user",
            content: prompt,
            createdAt: Date(),
            parentId: tailParentId,
            topicId: topicId,
            imageList: images,
            fileList: files
        )
        current.append(optimistic)
        storeMessagesInMemory(current, forTopicId: topicId)
        return localId
    }

    private func removeLocalMessage(id: String, inTopicId topicId: String) {
        guard var current = messagesByTopic[topicId] else { return }
        let before = current.count
        current.removeAll { $0.id == id }
        if current.count != before {
            storeMessagesInMemory(current, forTopicId: topicId)
        }
    }

    private func patchFallbackAssistantMessage(
        topicId: String,
        operationId: String,
        expectedAssistantId: String?,
        branchParentId: String?,
        content: String,
        reasoning: String?,
        model: String?,
        agentId: String?
    ) {
        var current = messagesByTopic[topicId] ?? []
        if let eid = expectedAssistantId, MessageNormalizer.findMessage(id: eid, in: current) != nil {
            let updated = MessageNormalizer.updatingMessage(id: eid, in: current) {
                $0.content = content
                if let reasoning { $0.reasoning = MessageReasoning(content: reasoning) }
            }
            storeMessagesInMemory(updated, forTopicId: topicId)
            return
        }
        let flat = MessageNormalizer.flattenRaw(current)
        let parentId = branchParentId ?? flat.last(where: { $0.role == "user" })?.id ?? flat.last?.id
        let fallbackId = expectedAssistantId?.isEmpty == false ? expectedAssistantId! : "local-assistant-\(operationId)"
        let fallback = ChatMessage(
            id: fallbackId,
            role: "assistant",
            content: content,
            createdAt: Date(),
            model: model,
            parentId: parentId,
            topicId: topicId,
            agentId: agentId,
            reasoning: reasoning.map { MessageReasoning(content: $0) }
        )
        current.append(fallback)
        storeMessagesInMemory(current, forTopicId: topicId)
    }

    private func preservedAttachmentIds(forMessageId messageId: String, inTopicId topicId: String) -> [String] {
        guard let msg = MessageNormalizer.findMessage(id: messageId, in: messagesByTopic[topicId] ?? []) else {
            return []
        }
        let rawIds = msg.fileList.map(\.id) + msg.imageList.map(\.id)
        var seen = Set<String>()
        return rawIds.filter { id in
            let t = id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty, !t.hasPrefix("http://"), !t.hasPrefix("https://"), !t.hasPrefix("/") else { return false }
            return seen.insert(t).inserted
        }
    }

    private func preparePendingBranch(forUserMessageId messageId: String, topicId: String) -> Int {
        let current = messagesByTopic[topicId] ?? []
        let flat = MessageNormalizer.flattenRaw(current)
        let existingChildren = flat.filter { $0.parentId == messageId && $0.role != "tool" }
        let nextIdx = existingChildren.count
        if MessageNormalizer.findMessage(id: messageId, in: current) != nil {
            let updated = MessageNormalizer.updatingMessage(id: messageId, in: current) {
                $0.activeBranchIndex = nextIdx
            }
            storeMessagesInMemory(updated, forTopicId: topicId)
        }
        pendingBranchParentIds[topicId] = messageId
        return nextIdx
    }

    private func findPrecedingUserTurn(before target: NormalizedTurn) -> NormalizedTurn? {
        let turns = activeNormalizedTurns
        guard let idx = turns.firstIndex(where: { $0.id == target.id }) else { return nil }
        for i in stride(from: idx - 1, through: 0, by: -1) {
            if turns[i].role == "user" { return turns[i] }
        }
        return nil
    }
}
