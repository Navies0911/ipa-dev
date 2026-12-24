import Foundation

enum MessageNormalizer {
    private static let urlRegex = try? NSRegularExpression(
        pattern: "https?://[^\\s\"'<>()\\[\\]{}\\\\]+",
        options: [.caseInsensitive]
    )

    private static let relativeFileRegex = try? NSRegularExpression(
        pattern: "/f/file_[A-Za-z0-9_-]+(?:\\?[^\\s\"'<>()\\[\\]{}\\\\]*)?",
        options: []
    )

    private static let mcpImagePathRegex = try? NSRegularExpression(
        pattern: "/mcp/[^/\\s]+/image/files/[^\\s\"'<>()\\[\\]{}\\\\]+\\.(?:png|jpe?g|webp|gif)(?:\\?[^\\s\"'<>()\\[\\]{}\\\\]*)?",
        options: [.caseInsensitive]
    )

    private static let markdownImageRegex = try? NSRegularExpression(
        pattern: "!\\[[^\\]]*\\]\\(([^)\\s]+)(?:\\s+\"[^\"]*\")?\\)",
        options: []
    )

    private static let rasterImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "gif",
    ]

    private static let exportExtensions: Set<String> = [
        "pdf", "pptx", "ppt", "docx", "doc", "xlsx", "xls", "csv",
        "zip", "tar", "gz", "png", "jpg", "jpeg", "webp", "gif", "svg",
        "html", "htm", "json", "yaml", "yml", "xml", "txt", "md", "mp3", "mp4",
    ]

    // MARK: - Recursive Tree Helpers (compressedGroup + assistantGroup aware)

    /// Recursively flattens `compressedGroup` (`compressedMessages`) and `assistantGroup` (`children`)
    /// while skipping `system` rows and thread-scoped rows (`threadId != nil`).
    static func flattenRaw(_ raw: [ChatMessage]) -> [ChatMessage] {
        flattenWithAliases(raw).flat
    }

    static func findMessage(id: String, in messages: [ChatMessage]) -> ChatMessage? {
        for message in messages {
            if message.id == id { return message }
            if !message.compressedMessages.isEmpty,
               let hit = findMessage(id: id, in: message.compressedMessages) {
                return hit
            }
            if !message.children.isEmpty,
               let hit = findMessage(id: id, in: message.children) {
                return hit
            }
            if !message.pinnedMessages.isEmpty,
               let hit = findMessage(id: id, in: message.pinnedMessages) {
                return hit
            }
        }
        return nil
    }

    static func updatingMessage(
        id: String,
        in messages: [ChatMessage],
        transform: (inout ChatMessage) -> Void
    ) -> [ChatMessage] {
        messages.map { original in
            var copy = original
            if copy.id == id {
                transform(&copy)
            }
            if !copy.compressedMessages.isEmpty {
                copy.compressedMessages = updatingMessage(id: id, in: copy.compressedMessages, transform: transform)
            }
            if !copy.children.isEmpty {
                copy.children = updatingMessage(id: id, in: copy.children, transform: transform)
            }
            if !copy.pinnedMessages.isEmpty {
                copy.pinnedMessages = updatingMessage(id: id, in: copy.pinnedMessages, transform: transform)
            }
            return copy
        }
    }

    static func removingMessages(ids: Set<String>, in messages: [ChatMessage]) -> [ChatMessage] {
        guard !ids.isEmpty else { return messages }
        var out: [ChatMessage] = []
        out.reserveCapacity(messages.count)
        for original in messages {
            if ids.contains(original.id) { continue }
            var copy = original
            if !copy.compressedMessages.isEmpty {
                copy.compressedMessages = removingMessages(ids: ids, in: copy.compressedMessages)
            }
            if !copy.children.isEmpty {
                copy.children = removingMessages(ids: ids, in: copy.children)
            }
            if !copy.pinnedMessages.isEmpty {
                copy.pinnedMessages = removingMessages(ids: ids, in: copy.pinnedMessages)
            }
            out.append(copy)
        }
        return out
    }

    private static func hasNonEmptyThreadId(_ message: ChatMessage) -> Bool {
        guard let tid = message.threadId?.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
        return !tid.isEmpty
    }

    private static func messageRichnessScore(_ message: ChatMessage) -> Int {
        var score = 0
        let trimmed = message.content.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && !isLoadingPlaceholder(trimmed) { score += 4 }
        else if !trimmed.isEmpty { score += 1 }
        if !message.tools.isEmpty { score += 3 }
        if message.tools.contains(where: { $0.resultContent != nil || $0.resultError != nil }) { score += 2 }
        if message.reasoning?.content?.isEmpty == false { score += 2 }
        if !message.imageList.isEmpty || !message.fileList.isEmpty { score += 2 }
        if message.usage != nil { score += 1 }
        if message.parentId?.isEmpty == false { score += 1 }
        if message.activeBranchIndex != nil { score += 1 }
        return score
    }

    private static func mergeDuplicateMessage(existing: ChatMessage, incoming: ChatMessage) -> ChatMessage {
        let preferIncoming = messageRichnessScore(incoming) > messageRichnessScore(existing)
        var primary = preferIncoming ? incoming : existing
        let secondary = preferIncoming ? existing : incoming

        if primary.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !secondary.content.isEmpty {
            primary.content = secondary.content
        }
        if primary.parentId?.isEmpty != false, let pid = secondary.parentId, !pid.isEmpty {
            primary.parentId = pid
        }
        if primary.createdAt == nil { primary.createdAt = secondary.createdAt }
        if primary.updatedAt == nil { primary.updatedAt = secondary.updatedAt }
        if primary.model?.isEmpty != false { primary.model = secondary.model }
        if primary.provider?.isEmpty != false { primary.provider = secondary.provider }
        if primary.reasoning?.content?.isEmpty != false { primary.reasoning = secondary.reasoning }
        if primary.tools.isEmpty && !secondary.tools.isEmpty { primary.tools = secondary.tools }
        if primary.citations.isEmpty && !secondary.citations.isEmpty { primary.citations = secondary.citations }
        if primary.imageList.isEmpty && !secondary.imageList.isEmpty { primary.imageList = secondary.imageList }
        if primary.fileList.isEmpty && !secondary.fileList.isEmpty { primary.fileList = secondary.fileList }
        if primary.usage == nil { primary.usage = secondary.usage }
        if primary.errorMessage?.isEmpty != false { primary.errorMessage = secondary.errorMessage }
        if primary.activeBranchIndex == nil { primary.activeBranchIndex = secondary.activeBranchIndex }
        return primary
    }

    private static func flattenWithAliases(_ raw: [ChatMessage]) -> (flat: [ChatMessage], idAlias: [String: String]) {
        var flat: [ChatMessage] = []
        flat.reserveCapacity(raw.count)
        var indexById: [String: Int] = [:]
        var idAlias: [String: String] = [:]

        func appendDedup(_ msg: ChatMessage) {
            if let existingIdx = indexById[msg.id] {
                flat[existingIdx] = mergeDuplicateMessage(existing: flat[existingIdx], incoming: msg)
            } else {
                indexById[msg.id] = flat.count
                flat.append(msg)
            }
        }

        func expand(_ list: [ChatMessage]) -> String? {
            var lastEmittedId: String?
            for message in list {
                if hasNonEmptyThreadId(message) { continue }
                if message.role == "system" { continue }

                if message.role == "compressedGroup" {
                    let source = !message.compressedMessages.isEmpty
                        ? message.compressedMessages
                        : message.pinnedMessages
                    if !source.isEmpty {
                        if let tailId = expand(source) {
                            lastEmittedId = tailId
                            if message.id != tailId {
                                idAlias[message.id] = tailId
                            }
                            if let declaredLast = message.lastMessageId, !declaredLast.isEmpty, declaredLast != tailId {
                                idAlias[declaredLast] = tailId
                            }
                        }
                    } else if !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        var summaryCopy = message
                        summaryCopy.role = "assistant"
                        appendDedup(summaryCopy)
                        lastEmittedId = summaryCopy.id
                        if let declaredLast = message.lastMessageId, !declaredLast.isEmpty, declaredLast != summaryCopy.id {
                            idAlias[declaredLast] = summaryCopy.id
                        }
                    }
                    continue
                }

                if message.role == "assistantGroup" {
                    if !message.children.isEmpty {
                        var firstChildId: String?
                        var previousChildId: String?
                        for (ci, child) in message.children.enumerated() {
                            if hasNonEmptyThreadId(child) { continue }
                            if child.role == "compressedGroup" || child.role == "assistantGroup" {
                                if let nestedTail = expand([child]) {
                                    if firstChildId == nil { firstChildId = nestedTail }
                                    previousChildId = nestedTail
                                    lastEmittedId = nestedTail
                                }
                                continue
                            }

                            var copy = child
                            let trimmedRole = child.role.trimmingCharacters(in: .whitespacesAndNewlines)
                            copy.role = trimmedRole.isEmpty ? "assistant" : trimmedRole
                            if copy.createdAt == nil { copy.createdAt = message.createdAt }
                            if copy.updatedAt == nil { copy.updatedAt = message.updatedAt }
                            if copy.model?.isEmpty != false { copy.model = message.model }
                            if copy.provider?.isEmpty != false { copy.provider = message.provider }
                            if copy.topicId?.isEmpty != false { copy.topicId = message.topicId }
                            if copy.agentId?.isEmpty != false { copy.agentId = message.agentId }
                            if copy.activeBranchIndex == nil { copy.activeBranchIndex = message.activeBranchIndex }

                            let childHasValidOwnParent = (child.parentId?.isEmpty == false) && child.parentId != message.id
                            if ci == 0 {
                                if !childHasValidOwnParent {
                                    copy.parentId = message.parentId
                                }
                            } else if !childHasValidOwnParent {
                                copy.parentId = previousChildId ?? message.children[ci - 1].id
                            }

                            for tc in copy.tools {
                                if let rmid = tc.resultMsgId, !rmid.isEmpty, rmid != copy.id {
                                    idAlias[rmid] = copy.id
                                }
                            }

                            appendDedup(copy)
                            if firstChildId == nil { firstChildId = copy.id }
                            previousChildId = copy.id
                            lastEmittedId = copy.id
                        }
                        if let groupTail = previousChildId, message.id != firstChildId, message.id != groupTail {
                            idAlias[message.id] = groupTail
                        }
                    } else {
                        var copy = message
                        copy.role = "assistant"
                        for tc in copy.tools {
                            if let rmid = tc.resultMsgId, !rmid.isEmpty, rmid != copy.id {
                                idAlias[rmid] = copy.id
                            }
                        }
                        appendDedup(copy)
                        lastEmittedId = copy.id
                    }
                    continue
                }

                for tc in message.tools {
                    if let rmid = tc.resultMsgId, !rmid.isEmpty, rmid != message.id {
                        idAlias[rmid] = message.id
                    }
                }
                appendDedup(message)
                lastEmittedId = message.id
            }
            return lastEmittedId
        }

        _ = expand(raw)
        return (flat, idAlias)
    }

    private static func resolveToolExecution(
        _ tc: MessageToolCall,
        toolResultByCallId: [String: ChatMessage]
    ) -> ToolExecution {
        let resMsg = toolResultByCallId[tc.id]
        let resolvedResult: String? = {
            if let resMsg {
                if !resMsg.content.isEmpty { return resMsg.content }
                if let err = resMsg.errorMessage, !err.isEmpty { return err }
                return resMsg.content
            }
            if let embedded = tc.resultContent, !embedded.isEmpty { return embedded }
            if let embeddedErr = tc.resultError, !embeddedErr.isEmpty { return embeddedErr }
            return tc.resultContent
        }()
        let hasError = (resMsg?.errorMessage?.isEmpty == false) || (tc.resultError?.isEmpty == false)
        return ToolExecution(
            id: tc.id,
            identifier: tc.identifier.isEmpty ? "tool" : tc.identifier,
            apiName: tc.apiName.isEmpty ? "call" : tc.apiName,
            arguments: tc.arguments,
            status: hasError ? .error : .done,
            result: resolvedResult
        )
    }

    static func normalize(
        _ raw: [ChatMessage],
        rootBranchIndex: Int? = nil,
        allowPendingBranch: Bool = false
    ) -> [NormalizedTurn] {
        // 1. Recursively unpack compressedGroup + assistantGroup wrappers while tracking ID aliases
        let (flat, idAlias) = flattenWithAliases(raw)
        if flat.isEmpty { return [] }

        let hasAnyParentLink = flat.contains { ($0.parentId?.isEmpty == false) }
        if !hasAnyParentLink {
            return normalizeLinear(flat)
        }

        // 2. Build indexes
        var byId: [String: ChatMessage] = [:]
        var orderIdx: [String: Int] = [:]
        var toolResultByCallId: [String: ChatMessage] = [:]
        var childrenByParent: [String: [ChatMessage]] = [:]

        for (idx, message) in flat.enumerated() {
            byId[message.id] = message
            orderIdx[message.id] = idx
            if message.role == "tool", let callId = message.toolCallId, !callId.isEmpty {
                toolResultByCallId[callId] = message
            }
        }

        func resolvedParentId(for message: ChatMessage) -> String? {
            guard let rawPid = message.parentId, !rawPid.isEmpty else { return nil }
            if byId[rawPid] != nil && rawPid != message.id {
                return rawPid
            }
            var cur = rawPid
            var hops = 0
            while hops < 10, let mapped = idAlias[cur], mapped != cur {
                if byId[mapped] != nil && mapped != message.id {
                    return mapped
                }
                cur = mapped
                hops += 1
            }
            return nil
        }

        var roots: [ChatMessage] = []
        for message in flat {
            if let parentId = resolvedParentId(for: message) {
                childrenByParent[parentId, default: []].append(message)
            } else if message.role != "tool" {
                roots.append(message)
            }
        }

        func sortSiblings(_ items: [ChatMessage]) -> [ChatMessage] {
            items.sorted { a, b in
                let ta = a.createdAt?.timeIntervalSince1970 ?? 0
                let tb = b.createdAt?.timeIntervalSince1970 ?? 0
                if ta != tb { return ta < tb }
                return (orderIdx[a.id] ?? 0) < (orderIdx[b.id] ?? 0)
            }
        }

        func mergeAssistantStep(
            _ msg: ChatMessage,
            into turn: inout NormalizedTurn,
            isFirst: Bool,
            visited: inout Set<String>
        ) {
            visited.insert(msg.id)
            if !isFirst {
                if !turn.sourceMessageIds.contains(msg.id) {
                    turn.sourceMessageIds.append(msg.id)
                }
                if let rContent = msg.reasoning?.content, !rContent.isEmpty {
                    if let existing = turn.reasoning, !existing.isEmpty {
                        turn.reasoning = "\(existing)\n\n\(rContent)"
                    } else {
                        turn.reasoning = rContent
                    }
                    if let dur = msg.reasoning?.duration {
                        turn.reasoningDuration = (turn.reasoningDuration ?? 0) + dur
                    }
                }
                if !msg.content.isEmpty && !isLoadingPlaceholder(msg.content) {
                    if isLoadingPlaceholder(turn.content) {
                        turn.content = msg.content
                    } else if turn.content.isEmpty {
                        turn.content = msg.content
                    } else {
                        turn.content = "\(turn.content)\n\n\(msg.content)"
                    }
                }
                if let model = msg.model, !model.isEmpty { turn.model = model }
                if let provider = msg.provider, !provider.isEmpty { turn.provider = provider }
                if let usage = msg.usage {
                    turn.lastStepUsage = usage
                    turn.usage = mergeUsage(turn.usage, usage)
                }
                if let err = msg.errorMessage, !err.isEmpty { turn.errorMessage = err }
                if !msg.citations.isEmpty {
                    turn.citations = deduplicateCitations(turn.citations + msg.citations)
                }
                if !msg.imageList.isEmpty { turn.images.append(contentsOf: msg.imageList) }
                if !msg.fileList.isEmpty { turn.files.append(contentsOf: msg.fileList) }
            }

            for tc in msg.tools {
                let resolved = resolveToolExecution(tc, toolResultByCallId: toolResultByCallId)
                if let existingIdx = turn.tools.firstIndex(where: { $0.id == tc.id }) {
                    if (turn.tools[existingIdx].result?.isEmpty ?? true), let nextRes = resolved.result, !nextRes.isEmpty {
                        turn.tools[existingIdx].result = nextRes
                    }
                    if resolved.status == .error {
                        turn.tools[existingIdx].status = .error
                    }
                } else {
                    turn.tools.append(resolved)
                }
            }
        }

        func extendAssistantChain(
            turn: inout NormalizedTurn,
            tailMsg: inout ChatMessage,
            visited: inout Set<String>
        ) {
            for _ in 0..<120 {
                let directKids = sortSiblings(childrenByParent[tailMsg.id] ?? [])
                let toolKids = directKids.filter { $0.role == "tool" && !visited.contains($0.id) }

                var nextAssistantStep: ChatMessage?
                for tk in toolKids {
                    visited.insert(tk.id)
                    if !turn.sourceMessageIds.contains(tk.id) {
                        turn.sourceMessageIds.append(tk.id)
                    }
                    if let callId = tk.toolCallId, !callId.isEmpty {
                        let status: ToolExecutionStatus = tk.errorMessage != nil ? .error : .done
                        if let existingIdx = turn.tools.firstIndex(where: { $0.id == callId }) {
                            turn.tools[existingIdx].result = tk.content
                            turn.tools[existingIdx].status = status
                        } else {
                            turn.tools.append(
                                ToolExecution(
                                    id: callId,
                                    identifier: tk.pluginIdentifier ?? "tool",
                                    apiName: tk.pluginApiName ?? "call",
                                    arguments: tk.pluginArguments,
                                    status: status,
                                    result: tk.content
                                )
                            )
                        }
                    }
                    let afterTool = sortSiblings(childrenByParent[tk.id] ?? [])
                        .filter { $0.role == "assistant" && !visited.contains($0.id) }
                    if let last = afterTool.last {
                        nextAssistantStep = last
                    }
                }

                if nextAssistantStep == nil {
                    let directAssistant = directKids
                        .filter { $0.role == "assistant" && !visited.contains($0.id) }
                    nextAssistantStep = directAssistant.last
                }

                guard let nextStep = nextAssistantStep else { break }
                mergeAssistantStep(nextStep, into: &turn, isFirst: false, visited: &visited)
                tailMsg = nextStep
            }
        }

        func buildAssistantTurn(
            firstMsg: ChatMessage,
            visited: inout Set<String>,
            branchHolderId: String?,
            branchIndex: Int,
            branchCount: Int
        ) -> (turn: NormalizedTurn, tailMsg: ChatMessage) {
            var turn = NormalizedTurn(
                id: firstMsg.id,
                role: "assistant",
                content: firstMsg.content,
                reasoning: firstMsg.reasoning?.content?.isEmpty == false ? firstMsg.reasoning?.content : nil,
                reasoningDuration: firstMsg.reasoning?.duration,
                tools: [],
                citations: deduplicateCitations(firstMsg.citations),
                images: firstMsg.imageList,
                files: firstMsg.fileList,
                model: firstMsg.model,
                provider: firstMsg.provider,
                usage: firstMsg.usage,
                lastStepUsage: firstMsg.usage,
                errorMessage: firstMsg.errorMessage,
                createdAt: firstMsg.createdAt,
                sourceMessageIds: [firstMsg.id],
                branchHolderId: branchHolderId,
                branchIndex: branchIndex,
                branchCount: branchCount,
                parentId: firstMsg.parentId
            )

            mergeAssistantStep(firstMsg, into: &turn, isFirst: true, visited: &visited)
            var tailMsg = firstMsg
            extendAssistantChain(turn: &turn, tailMsg: &tailMsg, visited: &visited)
            return (turn, tailMsg)
        }

        func walkSubtree(
            startingAt startMsg: ChatMessage,
            initialBranchHolderId: String?,
            initialBranchIndex: Int,
            initialBranchCount: Int,
            mergeIntoPreviousAssistant: Bool,
            turns: inout [NormalizedTurn],
            visited: inout Set<String>
        ) -> Bool {
            var currentMsg: ChatMessage? = startMsg
            var currentBranchHolderId = initialBranchHolderId
            var currentBranchIndex = initialBranchIndex
            var currentBranchCount = initialBranchCount
            var canMergeFirstStep = mergeIntoPreviousAssistant

            for _ in 0..<500 {
                guard let msg = currentMsg, !visited.contains(msg.id) else { break }

                var branchHolder = msg
                var lookupIds: [String] = [msg.id]

                if msg.role == "user" {
                    visited.insert(msg.id)
                    turns.append(
                        NormalizedTurn(
                            id: msg.id,
                            role: "user",
                            content: msg.content,
                            images: msg.imageList,
                            files: msg.fileList,
                            createdAt: msg.createdAt,
                            sourceMessageIds: [msg.id],
                            branchHolderId: currentBranchHolderId,
                            branchIndex: currentBranchIndex,
                            branchCount: currentBranchCount,
                            parentId: msg.parentId
                        )
                    )
                } else if msg.role == "assistant" {
                    if canMergeFirstStep, !turns.isEmpty, turns[turns.count - 1].role == "assistant" {
                        let prevSourceCount = turns[turns.count - 1].sourceMessageIds.count
                        mergeAssistantStep(msg, into: &turns[turns.count - 1], isFirst: false, visited: &visited)
                        var tailMsg = msg
                        extendAssistantChain(turn: &turns[turns.count - 1], tailMsg: &tailMsg, visited: &visited)
                        branchHolder = tailMsg
                        lookupIds = Array(turns[turns.count - 1].sourceMessageIds.dropFirst(prevSourceCount))
                        if !lookupIds.contains(tailMsg.id) { lookupIds.append(tailMsg.id) }
                    } else {
                        let (turn, tailMsg) = buildAssistantTurn(
                            firstMsg: msg,
                            visited: &visited,
                            branchHolderId: currentBranchHolderId,
                            branchIndex: currentBranchIndex,
                            branchCount: currentBranchCount
                        )
                        turns.append(turn)
                        branchHolder = tailMsg
                        lookupIds = turn.sourceMessageIds
                    }
                } else {
                    visited.insert(msg.id)
                }
                canMergeFirstStep = false

                var candidateChildren: [ChatMessage] = []
                for sid in lookupIds {
                    candidateChildren.append(contentsOf: childrenByParent[sid] ?? [])
                }
                let sortedCandidates = sortSiblings(candidateChildren)
                    .filter { $0.role != "tool" && !visited.contains($0.id) }

                var seenChildIds = Set<String>()
                let children = sortedCandidates.filter { seenChildIds.insert($0.id).inserted }
                if children.isEmpty { break }

                let rawMetaIdx = branchHolder.activeBranchIndex ?? msg.activeBranchIndex
                if allowPendingBranch, let rawMetaIdx, rawMetaIdx >= children.count {
                    return true
                }
                let activeIdx: Int
                if let rawMetaIdx {
                    activeIdx = max(0, min(children.count - 1, rawMetaIdx))
                } else {
                    activeIdx = children.count - 1
                }

                let nextMsg = children[activeIdx]
                let resolvedHolderId: String?
                if children.count > 1 {
                    if let nextParent = resolvedParentId(for: nextMsg),
                       nextParent == msg.id || nextParent == branchHolder.id || lookupIds.contains(nextParent) {
                        resolvedHolderId = nextParent
                    } else {
                        resolvedHolderId = branchHolder.id
                    }
                } else {
                    resolvedHolderId = nil
                }

                currentMsg = nextMsg
                currentBranchHolderId = resolvedHolderId
                currentBranchIndex = children.count > 1 ? activeIdx : 0
                currentBranchCount = children.count
            }
            return false
        }

        // 3. Partition roots into genuine root user branches vs orphan continuations
        //    (e.g., mid-turn `parent_id = NULL` assistant continuations or messages whose parent was omitted).
        let trueUserRoots = sortSiblings(roots.filter { $0.role == "user" && ($0.parentId?.isEmpty ?? true) })
        let orphanRoots = sortSiblings(roots.filter { !($0.role == "user" && ($0.parentId?.isEmpty ?? true)) })

        var turns: [NormalizedTurn] = []
        var visited = Set<String>()
        var stoppedForPendingBranch = false

        if !trueUserRoots.isEmpty {
            let rawRootIdx = rootBranchIndex ?? (trueUserRoots.count - 1)
            let clampedRootIdx = max(0, min(trueUserRoots.count - 1, rawRootIdx))
            stoppedForPendingBranch = walkSubtree(
                startingAt: trueUserRoots[clampedRootIdx],
                initialBranchHolderId: nil,
                initialBranchIndex: trueUserRoots.count > 1 ? clampedRootIdx : 0,
                initialBranchCount: trueUserRoots.count,
                mergeIntoPreviousAssistant: false,
                turns: &turns,
                visited: &visited
            )
        }

        if !stoppedForPendingBranch {
            for orphan in orphanRoots where !visited.contains(orphan.id) {
                let hitPending = walkSubtree(
                    startingAt: orphan,
                    initialBranchHolderId: nil,
                    initialBranchIndex: 0,
                    initialBranchCount: 1,
                    mergeIntoPreviousAssistant: true,
                    turns: &turns,
                    visited: &visited
                )
                if hitPending { break }
            }
        }

        return attachInlineExports(to: turns)
    }

    static func extractGeneratedImages(from tools: [ToolExecution]) -> [MessageImageItem] {
        var results: [MessageImageItem] = []
        var seen = Set<String>()

        func appendIfUnique(_ item: MessageImageItem) {
            let key = item.url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, seen.insert(key).inserted else { return }
            results.append(item)
        }

        for tool in tools {
            guard let result = tool.result, !result.isEmpty else { continue }
            if let data = result.data(using: .utf8),
               let json = try? JSONDecoder().decode(JSONValue.self, from: data) {
                for file in extractFilesFromJSON(json) where isRasterImageFile(file) {
                    if let url = file.url {
                        appendIfUnique(MessageImageItem(id: url, url: url, alt: file.name))
                    }
                }
            }
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            if let regex = urlRegex {
                for match in regex.matches(in: result, options: [], range: range) {
                    if let swiftRange = Range(match.range, in: result) {
                        let candidate = cleanExtractedURL(String(result[swiftRange]))
                        if isRasterImageURL(candidate) {
                            appendIfUnique(MessageImageItem(id: candidate, url: candidate, alt: filenameFromURL(candidate)))
                        }
                    }
                }
            }
            if let regex = mcpImagePathRegex {
                for match in regex.matches(in: result, options: [], range: range) {
                    if let swiftRange = Range(match.range, in: result),
                       isStandaloneRelativeMatch(swiftRange, in: result) {
                        let candidate = cleanExtractedURL(String(result[swiftRange]))
                        appendIfUnique(MessageImageItem(id: candidate, url: candidate, alt: filenameFromURL(candidate)))
                    }
                }
            }
        }

        return results
    }

    static func extractExportedFiles(from turns: [NormalizedTurn]) -> [MessageFileItem] {
        var results: [MessageFileItem] = []
        var seenKeys = Set<String>()

        func appendIfUnique(_ item: MessageFileItem) {
            let key = item.url ?? item.id
            guard !key.isEmpty, seenKeys.insert(key).inserted else { return }
            results.append(item)
        }

        for turn in turns {
            for file in turn.files {
                appendIfUnique(file)
            }

            for tool in turn.tools {
                guard let result = tool.result, !result.isEmpty else { continue }
                // Try structured JSON extraction first
                if let data = result.data(using: .utf8),
                   let json = try? JSONDecoder().decode(JSONValue.self, from: data) {
                    for file in extractFilesFromJSON(json) {
                        appendIfUnique(file)
                    }
                }
                for url in extractExportURLs(from: result) {
                    appendIfUnique(makeFileItem(fromURL: url))
                }
            }

            if !turn.content.isEmpty {
                for url in extractExportURLs(from: turn.content) {
                    appendIfUnique(makeFileItem(fromURL: url))
                }
            }
        }

        return results
    }

    // MARK: - Helpers

    private static func normalizeLinear(_ flat: [ChatMessage]) -> [NormalizedTurn] {
        var toolResultByCallId: [String: ChatMessage] = [:]
        for msg in flat where msg.role == "tool" {
            if let callId = msg.toolCallId, !callId.isEmpty {
                toolResultByCallId[callId] = msg
            }
        }

        var turns: [NormalizedTurn] = []
        var currentAssistantIdx: Int?

        for msg in flat {
            if msg.role == "tool" {
                if let idx = currentAssistantIdx, let callId = msg.toolCallId, !callId.isEmpty {
                    let status: ToolExecutionStatus = msg.errorMessage != nil ? .error : .done
                    if let existing = turns[idx].tools.firstIndex(where: { $0.id == callId }) {
                        turns[idx].tools[existing].result = msg.content
                        turns[idx].tools[existing].status = status
                    } else {
                        turns[idx].tools.append(
                            ToolExecution(
                                id: callId,
                                identifier: msg.pluginIdentifier ?? "tool",
                                apiName: msg.pluginApiName ?? "call",
                                arguments: msg.pluginArguments,
                                status: status,
                                result: msg.content
                            )
                        )
                    }
                    turns[idx].sourceMessageIds.append(msg.id)
                }
                continue
            }

            if msg.role == "user" {
                currentAssistantIdx = nil
                turns.append(
                    NormalizedTurn(
                        id: msg.id,
                        role: "user",
                        content: msg.content,
                        images: msg.imageList,
                        files: msg.fileList,
                        createdAt: msg.createdAt,
                        sourceMessageIds: [msg.id],
                        parentId: msg.parentId
                    )
                )
                continue
            }

            if msg.role == "assistant" {
                let calls = msg.tools.map { tc -> ToolExecution in
                    resolveToolExecution(tc, toolResultByCallId: toolResultByCallId)
                }

                if let idx = currentAssistantIdx {
                    if let rContent = msg.reasoning?.content, !rContent.isEmpty {
                        if let existing = turns[idx].reasoning, !existing.isEmpty {
                            turns[idx].reasoning = "\(existing)\n\n\(rContent)"
                        } else {
                            turns[idx].reasoning = rContent
                        }
                        if let dur = msg.reasoning?.duration {
                            turns[idx].reasoningDuration = (turns[idx].reasoningDuration ?? 0) + dur
                        }
                    }
                    for call in calls where !turns[idx].tools.contains(where: { $0.id == call.id }) {
                        turns[idx].tools.append(call)
                    }
                    if !msg.content.isEmpty && !isLoadingPlaceholder(msg.content) {
                        if isLoadingPlaceholder(turns[idx].content) {
                            turns[idx].content = msg.content
                        } else if turns[idx].content.isEmpty {
                            turns[idx].content = msg.content
                        } else {
                            turns[idx].content = "\(turns[idx].content)\n\n\(msg.content)"
                        }
                    }
                    if let model = msg.model, !model.isEmpty { turns[idx].model = model }
                    if let provider = msg.provider, !provider.isEmpty { turns[idx].provider = provider }
                    if let usage = msg.usage {
                        turns[idx].lastStepUsage = usage
                        turns[idx].usage = mergeUsage(turns[idx].usage, usage)
                    }
                    if let err = msg.errorMessage, !err.isEmpty { turns[idx].errorMessage = err }
                    if !msg.citations.isEmpty {
                        turns[idx].citations = deduplicateCitations(turns[idx].citations + msg.citations)
                    }
                    if !msg.imageList.isEmpty { turns[idx].images.append(contentsOf: msg.imageList) }
                    if !msg.fileList.isEmpty { turns[idx].files.append(contentsOf: msg.fileList) }
                    turns[idx].sourceMessageIds.append(msg.id)
                } else {
                    turns.append(
                        NormalizedTurn(
                            id: msg.id,
                            role: "assistant",
                            content: msg.content,
                            reasoning: msg.reasoning?.content?.isEmpty == false ? msg.reasoning?.content : nil,
                            reasoningDuration: msg.reasoning?.duration,
                            tools: calls,
                            citations: deduplicateCitations(msg.citations),
                            images: msg.imageList,
                            files: msg.fileList,
                            model: msg.model,
                            provider: msg.provider,
                            usage: msg.usage,
                            lastStepUsage: msg.usage,
                            errorMessage: msg.errorMessage,
                            createdAt: msg.createdAt,
                            sourceMessageIds: [msg.id],
                            parentId: msg.parentId
                        )
                    )
                    currentAssistantIdx = turns.count - 1
                }
            }
        }

        return attachInlineExports(to: turns)
    }

    static func isLoadingPlaceholder(_ content: String) -> Bool {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed == "..." || trimmed == "…"
    }

    private static func attachInlineExports(to turns: [NormalizedTurn]) -> [NormalizedTurn] {
        turns.map { original in
            guard original.role == "assistant" else { return original }
            var turn = original

            var seenImageURLs = Set(turn.images.map { $0.url.trimmingCharacters(in: .whitespacesAndNewlines) })
            seenImageURLs.formUnion(extractMarkdownImageURLs(from: turn.content))
            var seenFileKeys = Set(turn.files.compactMap { ($0.url ?? $0.id).isEmpty ? nil : ($0.url ?? $0.id) })

            var exportedImages: [MessageImageItem] = []
            var exportedFiles: [MessageFileItem] = []

            let rawExtracted = extractExportedFilesFromToolsAndContent(turn)
            for item in rawExtracted {
                let key = (item.url ?? item.id).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !key.isEmpty else { continue }
                if isRasterImageFile(item), let url = item.url {
                    let cleanURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
                    if seenImageURLs.insert(cleanURL).inserted {
                        exportedImages.append(MessageImageItem(id: cleanURL, url: cleanURL, alt: item.name))
                    }
                    seenFileKeys.insert(cleanURL)
                } else if seenFileKeys.insert(key).inserted {
                    exportedFiles.append(item)
                }
            }

            // Include generated images from tools even if they don't match export URL heuristics
            for img in extractGeneratedImages(from: turn.tools) {
                let cleanURL = img.url.trimmingCharacters(in: .whitespacesAndNewlines)
                if seenImageURLs.insert(cleanURL).inserted {
                    exportedImages.append(img)
                }
            }

            turn.exportedImages = exportedImages
            turn.exportedFiles = exportedFiles
            return turn
        }
    }

    private static func extractExportedFilesFromToolsAndContent(_ turn: NormalizedTurn) -> [MessageFileItem] {
        var results: [MessageFileItem] = []
        var seenKeys = Set<String>()

        func appendIfUnique(_ item: MessageFileItem) {
            let key = item.url ?? item.id
            guard !key.isEmpty, seenKeys.insert(key).inserted else { return }
            results.append(item)
        }

        for tool in turn.tools {
            guard let result = tool.result, !result.isEmpty else { continue }
            if let data = result.data(using: .utf8),
               let json = try? JSONDecoder().decode(JSONValue.self, from: data) {
                for file in extractFilesFromJSON(json) {
                    appendIfUnique(file)
                }
            }
            for url in extractExportURLs(from: result) {
                appendIfUnique(makeFileItem(fromURL: url))
            }
        }

        if !turn.content.isEmpty {
            for url in extractExportURLs(from: turn.content) {
                appendIfUnique(makeFileItem(fromURL: url))
            }
        }

        return results
    }

    private static func extractMarkdownImageURLs(from text: String) -> Set<String> {
        guard text.contains("!["), let regex = markdownImageRegex else { return [] }
        var urls = Set<String>()
        let ns = text as NSString
        for match in regex.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length)) {
            guard match.numberOfRanges >= 2 else { continue }
            var raw = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            if raw.hasPrefix("<") && raw.hasSuffix(">") && raw.count >= 2 {
                raw = String(raw.dropFirst().dropLast())
            }
            let clean = cleanExtractedURL(raw)
            if !clean.isEmpty {
                urls.insert(clean)
            }
        }
        return urls
    }

    private static func mergeUsage(_ prev: MessageUsage?, _ next: MessageUsage?) -> MessageUsage? {
        guard let next else { return prev }
        guard let prev else { return next }
        let inSum = (prev.totalInputTokens ?? 0) + (next.totalInputTokens ?? 0)
        let outSum = (prev.totalOutputTokens ?? 0) + (next.totalOutputTokens ?? 0)
        let totalSum = (prev.totalTokens ?? 0) + (next.totalTokens ?? 0)
        let cachedSum = (prev.inputCachedTokens ?? 0) + (next.inputCachedTokens ?? 0)
        let writeCacheSum = (prev.inputWriteCacheTokens ?? 0) + (next.inputWriteCacheTokens ?? 0)
        let missCacheSum = (prev.inputCacheMissTokens ?? 0) + (next.inputCacheMissTokens ?? 0)
        let reasoningOutSum = (prev.outputReasoningTokens ?? 0) + (next.outputReasoningTokens ?? 0)
        let costSum = (prev.cost ?? 0) + (next.cost ?? 0)
        return MessageUsage(
            totalInputTokens: inSum > 0 ? inSum : nil,
            totalOutputTokens: outSum > 0 ? outSum : nil,
            totalTokens: totalSum > 0 ? totalSum : nil,
            inputCachedTokens: cachedSum > 0 ? cachedSum : nil,
            inputWriteCacheTokens: writeCacheSum > 0 ? writeCacheSum : nil,
            inputCacheMissTokens: missCacheSum > 0 ? missCacheSum : nil,
            outputReasoningTokens: reasoningOutSum > 0 ? reasoningOutSum : nil,
            cost: costSum > 0 ? costSum : nil,
            tps: next.tps ?? prev.tps,
            ttft: prev.ttft ?? next.ttft
        )
    }

    private static func deduplicateCitations(_ items: [SearchCitation]) -> [SearchCitation] {
        var seen = Set<String>()
        var out: [SearchCitation] = []
        for item in items {
            let key = item.url ?? item.title ?? item.content ?? ""
            if !key.isEmpty, seen.insert(key).inserted {
                out.append(item)
            }
        }
        return out
    }

    private static func extractFilesFromJSON(_ value: JSONValue) -> [MessageFileItem] {
        var out: [MessageFileItem] = []
        switch value {
        case .object(let dict):
            let explicitDownloadKeys: Set<String> = ["download_url", "downloadUrl", "file_url", "fileUrl"]
            let explicitImageKeys: Set<String> = ["image_url", "imageUrl"]
            let urlKeys = ["download_url", "downloadUrl", "file_url", "fileUrl", "image_url", "imageUrl", "url"]
            let isMarkedImage = (dict["is_image"] ?? dict["isImage"])?.boolValue == true
            for key in urlKeys {
                guard let rawUrl = dict[key]?.stringValue else { continue }
                let clean = cleanExtractedURL(rawUrl)
                guard clean.hasPrefix("http://") || clean.hasPrefix("https://") || clean.hasPrefix("/") else {
                    continue
                }
                let accepted: Bool
                if explicitDownloadKeys.contains(key) || explicitImageKeys.contains(key) || isMarkedImage {
                    accepted = true
                } else {
                    accepted = isExportFileURL(clean) || isRasterImageURL(clean)
                }
                if accepted {
                    let name = dict["filename"]?.stringValue
                        ?? dict["name"]?.stringValue
                        ?? filenameFromURL(clean)
                    let rawMime = dict["mimeType"]?.stringValue
                        ?? dict["content_type"]?.stringValue
                        ?? dict["contentType"]?.stringValue
                    let mime = rawMime ?? ((isMarkedImage || explicitImageKeys.contains(key)) ? "image/png" : nil)
                    let size = (dict["size_bytes"] ?? dict["sizeBytes"] ?? dict["size"])?.intValue.map(Int64.init)
                    out.append(MessageFileItem(id: clean, name: name, url: clean, fileType: mime, size: size))
                }
            }
            for child in dict.values {
                out.append(contentsOf: extractFilesFromJSON(child))
            }
        case .array(let arr):
            for child in arr {
                out.append(contentsOf: extractFilesFromJSON(child))
            }
        default:
            break
        }
        return out
    }

    private static func extractExportURLs(from text: String) -> [String] {
        var urls: [String] = []
        let range = NSRange(text.startIndex..<text.endIndex, in: text)

        if let regex = urlRegex {
            for match in regex.matches(in: text, options: [], range: range) {
                if let swiftRange = Range(match.range, in: text) {
                    let candidate = cleanExtractedURL(String(text[swiftRange]))
                    if isExportFileURL(candidate) {
                        urls.append(candidate)
                    }
                }
            }
        }

        if let regex = relativeFileRegex {
            for match in regex.matches(in: text, options: [], range: range) {
                if let swiftRange = Range(match.range, in: text) {
                    urls.append(cleanExtractedURL(String(text[swiftRange])))
                }
            }
        }

        if let regex = mcpImagePathRegex {
            for match in regex.matches(in: text, options: [], range: range) {
                if let swiftRange = Range(match.range, in: text),
                   isStandaloneRelativeMatch(swiftRange, in: text) {
                    urls.append(cleanExtractedURL(String(text[swiftRange])))
                }
            }
        }

        return urls
    }

    private static func cleanExtractedURL(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = value.last, ["\\", ".", ",", ";", ":", "`", "'", "\"", ")"].contains(last) {
            value.removeLast()
        }
        return value
    }

    private static func isExportFileURL(_ raw: String) -> Bool {
        let lower = raw.lowercased()
        if lower.contains("/exports/") || lower.hasPrefix("/f/file_") || lower.contains("/f/file_") {
            return true
        }
        if matchesMCPImagePath(raw) {
            return true
        }
        if lower.contains("x-amz-signature=") {
            if let url = URL(string: raw) {
                let ext = url.pathExtension.lowercased()
                return exportExtensions.contains(ext)
            }
        }
        return false
    }

    private static func isStandaloneRelativeMatch(_ range: Range<String.Index>, in text: String) -> Bool {
        guard range.lowerBound > text.startIndex else { return true }
        let prev = text[text.index(before: range.lowerBound)]
        return !(prev.isLetter || prev.isNumber || prev == ":" || prev == "." || prev == "-" || prev == "_" || prev == "/")
    }

    private static func matchesMCPImagePath(_ raw: String) -> Bool {
        guard raw.lowercased().contains("/mcp/"), let regex = mcpImagePathRegex else { return false }
        let range = NSRange(raw.startIndex..<raw.endIndex, in: raw)
        return regex.firstMatch(in: raw, options: [], range: range) != nil
    }

    private static func isRasterImageURL(_ raw: String) -> Bool {
        if matchesMCPImagePath(raw) { return true }
        if let url = URL(string: raw) {
            let ext = url.pathExtension.lowercased()
            if rasterImageExtensions.contains(ext) {
                return true
            }
        }
        return false
    }

    private static func isRasterImageFile(_ item: MessageFileItem) -> Bool {
        if let mime = item.fileType?.lowercased(), mime.hasPrefix("image/") {
            if mime.contains("svg") { return false }
            return true
        }
        if let url = item.url, isRasterImageURL(url) {
            return true
        }
        let nameExt = (item.name as NSString).pathExtension.lowercased()
        return rasterImageExtensions.contains(nameExt)
    }

    private static func filenameFromURL(_ raw: String) -> String {
        if let url = URL(string: raw) {
            let last = url.lastPathComponent
            if !last.isEmpty && last != "/" {
                return last.removingPercentEncoding ?? last
            }
        }
        return "export"
    }

    private static func makeFileItem(fromURL url: String) -> MessageFileItem {
        MessageFileItem(id: url, name: filenameFromURL(url), url: url)
    }
}
