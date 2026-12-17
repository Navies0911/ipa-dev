import Foundation
import SwiftUI

extension AppState {
    // MARK: - Attachments
    func attachData(_ data: Data, filename: String, mimeType: String) {
        let prepared = ImageTranscoder.prepareForUpload(data: data, filename: filename, mimeType: mimeType)
        let pending = PendingAttachment(
            filename: prepared.filename,
            mimeType: prepared.mimeType,
            byteSize: Int64(prepared.data.count),
            thumbnailData: prepared.thumbnail,
            status: .uploading(progress: 0.15)
        )
        pendingAttachments.append(pending)
        let attachmentId = pending.id
        let uploadService = files

        Task { [weak self] in
            do {
                let uploaded = try await uploadService.upload(
                    data: prepared.data,
                    filename: prepared.filename,
                    mimeType: prepared.mimeType
                )
                guard let self else { return }
                if let idx = self.pendingAttachments.firstIndex(where: { $0.id == attachmentId }) {
                    self.pendingAttachments[idx].status = .ready(fileId: uploaded.fileId, remoteUrl: uploaded.url)
                }
            } catch {
                guard let self else { return }
                if let idx = self.pendingAttachments.firstIndex(where: { $0.id == attachmentId }) {
                    self.pendingAttachments[idx].status = .failed(error.localizedDescription)
                }
                self.showToast("附件上传失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func removePendingAttachment(_ id: UUID) {
        pendingAttachments.removeAll { $0.id == id }
    }

    // MARK: - Send / Steer / Edit / Regenerate
    func sendCurrentComposer() async {
        let raw = composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty || !readyAttachmentIds().isEmpty else { return }

        if isActiveTopicBoundToOfflineDevice {
            showToast("目标设备离线，无法发送。可在云端继续新对话。", isError: true)
            return
        }

        let uploading = pendingAttachments.contains {
            if case .uploading = $0.status { return true }
            return false
        }
        if uploading {
            showToast("请等待附件上传完成")
            return
        }

        let fileIds = readyAttachmentIds()
        let hints = oneShotToolHints
        let editing = editingMessage

        composerText = ""
        pendingAttachments = []
        oneShotToolHints = []
        editingMessage = nil
        hapticSendNonce &+= 1

        if let editing, let tid = activeTopicId {
            let agentId = activeTopic?.agentId ?? activeAgentId
            do {
                try await api.updateMessage(id: editing.messageId, content: raw, agentId: agentId, topicId: tid)
                await startAgentRun(
                    prompt: raw,
                    topicId: tid,
                    fileIds: fileIds,
                    toolHints: hints,
                    parentMessageId: editing.messageId,
                    steer: false
                )
            } catch {
                showToast("更新消息失败：\(error.localizedDescription)", isError: true)
            }
            return
        }

        let isSteer = isCurrentChatRunning && activeTopicId != nil
        await startAgentRun(
            prompt: raw,
            topicId: activeTopicId,
            fileIds: fileIds,
            toolHints: hints,
            parentMessageId: nil,
            steer: isSteer
        )
    }

    func regenerateTurn(_ turn: NormalizedTurn) async {
        guard let tid = activeTopicId else { return }
        guard let userTurn = findPrecedingUserTurn(before: turn) else {
            showToast("未找到对应的用户提问", isError: true)
            return
        }
        await startAgentRun(
            prompt: userTurn.content,
            topicId: tid,
            fileIds: [],
            toolHints: [],
            parentMessageId: userTurn.id,
            steer: false
        )
    }

    func deleteTurn(_ turn: NormalizedTurn) async {
        guard let tid = activeTopicId else { return }
        let agentId = activeTopic?.agentId ?? activeAgentId
        let idsToDelete = turn.sourceMessageIds.isEmpty ? [turn.id] : turn.sourceMessageIds
        var current = messagesByTopic[tid] ?? []
        let backup = current
        current.removeAll { idsToDelete.contains($0.id) }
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
            var current = messagesByTopic[tid] ?? []
            if let idx = current.firstIndex(where: { $0.id == holderId }) {
                current[idx].activeBranchIndex = newIndex
                storeMessagesInMemory(current, forTopicId: tid)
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

    func startEditingTurn(_ turn: NormalizedTurn) {
        editingMessage = EditingMessageState(
            messageId: turn.id,
            originalContent: turn.content,
            parentId: turn.parentId
        )
        composerText = turn.content
    }

    func cancelEditing() {
        editingMessage = nil
        composerText = ""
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
        topicId: String?,
        fileIds: [String],
        toolHints: [String],
        parentMessageId: String?,
        steer: Bool,
        overrideDeviceId: String? = nil,
        overrideProjectId: String? = nil,
        requireDevice: Bool = false
    ) async {
        let agentId = (topicId.flatMap { tid in topics.first(where: { $0.id == tid })?.agentId })
            ?? (activeAgentId.isEmpty ? (agents.first?.id ?? "") : activeAgentId)
        guard !agentId.isEmpty else {
            showToast("请先等待助手加载完成", isError: true)
            return
        }

        let isNewTopic = (topicId == nil)
        var currentKey = topicId ?? "draft-\(UUID().uuidString)"
        let placeholder = isNewTopic ? TopicNaming.placeholderTitle(from: prompt) : nil
        let targetDeviceId = overrideDeviceId ?? (isNewTopic ? selectedDeviceId : activeTopic?.metadata?.deviceId)
        let targetProjectId = overrideProjectId ?? (isNewTopic ? selectedProjectId : activeTopic?.projectId)
        let targetDirId = targetProjectId.flatMap { workingDirsByProject[$0]?.first?.id }

        let pinned = settings.pinnedToolIds + toolHints.compactMap { hint -> String? in
            connectors.first(where: {
                $0.identifier.lowercased().contains(hint.lowercased()) || $0.name.lowercased().contains(hint.lowercased())
            })?.identifier
        }
        let resolvedTools = AutoToolRouter.resolveToolIds(
            prompt: prompt,
            hasFiles: !fileIds.isEmpty,
            pinnedToolIds: pinned,
            connectors: connectors,
            autoEnabled: settings.autoToolsEnabled
        )

        if steer, let tid = topicId {
            // Appending steer message without destroying existing stream
            appendOptimisticUserMessage(prompt: prompt, topicId: tid)
        } else {
            if let tid = topicId {
                appendOptimisticUserMessage(prompt: prompt, topicId: tid)
            } else {
                activeDraftKey = currentKey
            }
            let runState = LiveRunState(
                runKey: currentKey,
                operationId: "",
                topicId: topicId ?? "",
                agentId: agentId,
                model: activeModel?.id,
                promptPreview: prompt,
                placeholderTitle: placeholder,
                branchParentId: parentMessageId,
                status: .connecting,
                deviceId: targetDeviceId,
                projectId: targetProjectId,
                startedAt: Date()
            )
            liveRuns[currentKey] = runState
            updateClockState()
            scrollToBottomNonce &+= 1
        }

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

        let taskKey = currentKey
        let task = Task { [weak self] in
            guard let self else { return }
            do {
                let response = try await self.api.execAgent(request)
                let resolvedTopicId = response.topicId
                let opId = response.operationId

                // Check if user aborted the draft while execAgent was in flight!
                if isNewTopic && (self.cancelledDraftKeys.contains(taskKey) || Task.isCancelled) {
                    self.cancelledDraftKeys.remove(taskKey)
                    self.liveRuns.removeValue(forKey: taskKey)
                    self.execTasks.removeValue(forKey: taskKey)
                    if self.activeDraftKey == taskKey { self.activeDraftKey = nil }
                    try? await self.api.interruptTask(operationId: opId, topicId: resolvedTopicId)
                    self.updateClockState()
                    return
                }

                // Atomic draft -> real topicId migration
                if isNewTopic && currentKey != resolvedTopicId {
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
                        model: self.activeModel?.id,
                        provider: self.activeModel?.providerId,
                        createdAt: Date(),
                        updatedAt: Date(),
                        metadata: TopicMetadata(
                            runningOperation: RunningOperationMeta(operationId: opId, status: "running", assistantMessageId: response.assistantMessageId),
                            deviceId: targetDeviceId
                        )
                    )
                    if !self.topics.contains(where: { $0.id == resolvedTopicId }) {
                        self.topics.insert(newTopic, at: 0)
                    }
                    if let placeholder, !placeholder.isEmpty {
                        self.protectedTitleUntil[resolvedTopicId] = (placeholder, Date().addingTimeInterval(20))
                    }
                    self.appendOptimisticUserMessage(prompt: prompt, topicId: resolvedTopicId)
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
                if self.shouldTriggerAutoNaming(topicId: resolvedTopicId, prompt: prompt, isNewTopic: isNewTopic) {
                    Task { [weak self] in
                        await self?.triggerImmediateTopicNaming(topicId: resolvedTopicId, prompt: prompt, force: false)
                    }
                }

                // Connect Gateway WS stream (or safety polling inside GatewayStreamClient)
                if !steer || self.streamClients[resolvedTopicId] == nil {
                    self.startGatewayStream(
                        topicId: resolvedTopicId,
                        operationId: opId,
                        initialToken: response.token
                    )
                }
                self.execTasks.removeValue(forKey: currentKey)
                self.updateClockState()
            } catch is CancellationError {
                self.execTasks.removeValue(forKey: currentKey)
                if isNewTopic {
                    self.cancelledDraftKeys.insert(taskKey)
                }
                self.liveRuns.removeValue(forKey: currentKey)
                if self.activeDraftKey == taskKey { self.activeDraftKey = nil }
                self.updateClockState()
            } catch let err as APIError where err.isUnauthorized {
                self.execTasks.removeValue(forKey: currentKey)
                self.handleUnauthorized(err)
            } catch {
                self.execTasks.removeValue(forKey: currentKey)
                if var run = self.liveRuns[currentKey] {
                    run.status = .error
                    run.errorMessage = error.localizedDescription
                    run.completedAt = Date()
                    self.liveRuns[currentKey] = run
                }
                if !currentKey.hasPrefix("draft-"),
                   let idx = self.topics.firstIndex(where: { $0.id == currentKey }) {
                    self.topics[idx].status = .failed
                }
                self.hapticErrorNonce &+= 1
                self.showToast("发送失败：\(error.localizedDescription)", isError: true)
                self.updateClockState()
            }
        }
        execTasks[taskKey] = task
    }

    func attachToExistingOperation(topicId: String, operationId: String) {
        guard !operationId.isEmpty else { return }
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
            deviceId: topic?.metadata?.deviceId,
            projectId: topic?.projectId,
            startedAt: topic?.updatedAt ?? Date()
        )
        startGatewayStream(topicId: topicId, operationId: operationId, initialToken: nil)
        updateClockState()
    }

    func reconcileRemoteRunningTopics(_ list: [TopicItem]) {
        for topic in list {
            guard topic.status == .running || topic.status == .waitingForHuman,
                  let opId = topic.metadata?.runningOperation?.operationId,
                  !opId.isEmpty,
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
        streamTasks[topicId]?.cancel()
        if let oldClient = streamClients[topicId] {
            Task { await oldClient.stop() }
        }

        let client = GatewayStreamClient(
            gatewayUrl: serverConfig.agentGatewayUrl,
            operationId: operationId,
            topicId: topicId,
            initialToken: initialToken,
            api: api
        )
        streamClients[topicId] = client

        streamTasks[topicId] = Task { [weak self] in
            let stream = await client.start()
            for await event in stream {
                guard !Task.isCancelled, let self else { break }
                self.handleStreamEvent(event, topicId: topicId, operationId: operationId)
            }
            guard let self else { return }
            self.streamClients.removeValue(forKey: topicId)
            self.streamTasks.removeValue(forKey: topicId)
            self.updateClockState()
        }
    }

    private func handleStreamEvent(_ event: GatewayStreamEvent, topicId: String, operationId: String) {
        switch event {
        case .connected:
            if var run = liveRuns[topicId], run.status == .connecting {
                run.status = .running
                liveRuns[topicId] = run
            }
        case .text(let chunk, let replace):
            if var run = liveRuns[topicId] {
                run.status = .running
                run.streamingText = replace ? chunk : (run.streamingText + chunk)
                liveRuns[topicId] = run
            }
        case .reasoning(let chunk, let replace):
            if var run = liveRuns[topicId] {
                run.status = .running
                run.streamingReasoning = replace ? chunk : (run.streamingReasoning + chunk)
                liveRuns[topicId] = run
            }
        case .toolUpdate(let tool):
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
            if var run = liveRuns[topicId] {
                run.stepCount = count
                liveRuns[topicId] = run
            }
        case .syncNeeded:
            Task { await loadMessages(forTopicId: topicId, forceRemote: true) }
        case .needsHumanInput:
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
            let isInterrupted = reason.lowercased().contains("interrupt") || reason.lowercased().contains("cancel")
            let isViewing = (activeTopicId == topicId && isSceneActive)
            if var run = liveRuns[topicId] {
                run.status = isInterrupted ? .interrupted : .completed
                run.completedAt = Date()
                liveRuns[topicId] = run
            }
            pendingInterventions.removeValue(forKey: operationId)
            if let idx = topics.firstIndex(where: { $0.id == topicId }) {
                topics[idx].status = isInterrupted ? .active : (isViewing ? .active : .unread)
                topics[idx].updatedAt = Date()
            }
            persistTopics()
            let title = topics.first(where: { $0.id == topicId })?.displayTitle ?? "对话"
            Task { [weak self] in
                guard let self else { return }
                await self.loadMessages(forTopicId: topicId, forceRemote: true)
                if isViewing && !isInterrupted {
                    try? await self.api.markTopicRead(id: topicId)
                    self.liveRuns.removeValue(forKey: topicId)
                } else if isInterrupted {
                    self.liveRuns.removeValue(forKey: topicId)
                }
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
            if var run = liveRuns[topicId] {
                run.status = .error
                run.errorMessage = message
                run.completedAt = Date()
                liveRuns[topicId] = run
            }
            if let idx = topics.firstIndex(where: { $0.id == topicId }) {
                topics[idx].status = .failed
                topics[idx].updatedAt = Date()
            }
            persistTopics()
            hapticErrorNonce &+= 1
            let title = topics.first(where: { $0.id == topicId })?.displayTitle ?? "对话"
            showToast("「\(title)」执行失败", isError: true, topicId: topicId)
            scheduleLocalNotification(title: "任务执行失败", body: "「\(title)」：\(message)", topicId: topicId)
            updateClockState()
        case .unauthorized:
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
        streamTasks[key]?.cancel()
        streamTasks.removeValue(forKey: key)
        if let client = streamClients.removeValue(forKey: key) {
            await client.stop()
        }
        execTasks[key]?.cancel()
        execTasks.removeValue(forKey: key)
        liveRuns.removeValue(forKey: key)
        if let idx = topics.firstIndex(where: { $0.id == key }) {
            topics[idx].status = .active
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

    // MARK: - Fast Model Helpers (Polish & Transform)
    func enhanceComposerPrompt() async -> String? {
        let raw = composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, let fast = resolveFastModel() else { return nil }
        do {
            let enhanced = try await api.enhancePrompt(raw, provider: fast.provider, model: fast.model)
            let trimmed = enhanced.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            composerText = trimmed
            hapticSuccessNonce &+= 1
            return raw
        } catch {
            showToast("提示词润色失败：\(error.localizedDescription)", isError: true)
            return nil
        }
    }

    func runQuickTransform(mode: QuickTransformMode, content: String) async {
        guard let fast = resolveFastModel() else {
            showToast("未找到可用的快速模型", isError: true)
            return
        }
        do {
            let result = try await api.quickTransform(mode: mode, content: content, provider: fast.provider, model: fast.model)
            pendingTransformResult = TransformResultPayload(title: mode.label, content: result)
            hapticSuccessNonce &+= 1
        } catch {
            showToast("转换失败：\(error.localizedDescription)", isError: true)
        }
    }

    // MARK: - Private Helpers
    private func readyAttachmentIds() -> [String] {
        pendingAttachments.compactMap { item in
            if case .ready(let fileId, _) = item.status { return fileId }
            return nil
        }
    }

    private func appendOptimisticUserMessage(prompt: String, topicId: String) {
        var current = messagesByTopic[topicId] ?? []
        let optimistic = ChatMessage(
            id: "local-\(UUID().uuidString)",
            role: "user",
            content: prompt,
            createdAt: Date(),
            topicId: topicId
        )
        current.append(optimistic)
        storeMessagesInMemory(current, forTopicId: topicId)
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
