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

    static func normalize(
        _ raw: [ChatMessage],
        rootBranchIndex: Int? = nil,
        allowPendingBranch: Bool = false
    ) -> [NormalizedTurn] {
        // 1. Flatten assistantGroup wrappers while preserving parentId & branch index
        var flat: [ChatMessage] = []
        flat.reserveCapacity(raw.count)
        for message in raw {
            if message.role == "assistantGroup", !message.children.isEmpty {
                for (ci, child) in message.children.enumerated() {
                    var copy = child
                    if ci == 0 {
                        copy.parentId = child.parentId ?? message.parentId
                    } else {
                        copy.parentId = child.parentId ?? message.children[ci - 1].id
                    }
                    copy.activeBranchIndex = child.activeBranchIndex ?? message.activeBranchIndex
                    flat.append(copy)
                }
            } else if message.role != "system" {
                flat.append(message)
            }
        }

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

        var roots: [ChatMessage] = []
        for message in flat {
            if let parentId = message.parentId, !parentId.isEmpty, byId[parentId] != nil {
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

            func mergeAssistantStep(_ msg: ChatMessage, isFirst: Bool) {
                visited.insert(msg.id)
                if !isFirst {
                    turn.sourceMessageIds.append(msg.id)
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
                    if !turn.tools.contains(where: { $0.id == tc.id }) {
                        let resMsg = toolResultByCallId[tc.id]
                        let status: ToolExecutionStatus = resMsg?.errorMessage != nil ? .error : .done
                        turn.tools.append(
                            ToolExecution(
                                id: tc.id,
                                identifier: tc.identifier.isEmpty ? "tool" : tc.identifier,
                                apiName: tc.apiName.isEmpty ? "call" : tc.apiName,
                                arguments: tc.arguments,
                                status: status,
                                result: resMsg?.content
                            )
                        )
                    }
                }
            }

            mergeAssistantStep(firstMsg, isFirst: true)
            var tailMsg = firstMsg

            for _ in 0..<120 {
                let directKids = sortSiblings(childrenByParent[tailMsg.id] ?? [])
                let toolKids = directKids.filter { $0.role == "tool" && !visited.contains($0.id) }

                var nextAssistantStep: ChatMessage?
                for tk in toolKids {
                    visited.insert(tk.id)
                    turn.sourceMessageIds.append(tk.id)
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
                mergeAssistantStep(nextStep, isFirst: false)
                tailMsg = nextStep
            }

            return (turn, tailMsg)
        }

        // 3. Walk the active branch path
        let sortedRoots = sortSiblings(roots)
        if sortedRoots.isEmpty { return [] }

        let rawRootIdx = rootBranchIndex ?? (sortedRoots.count - 1)
        let clampedRootIdx = max(0, min(sortedRoots.count - 1, rawRootIdx))
        var currentMsg: ChatMessage? = sortedRoots[clampedRootIdx]
        var currentBranchHolderId: String? = nil
        var currentBranchIndex = sortedRoots.count > 1 ? clampedRootIdx : 0
        var currentBranchCount = sortedRoots.count

        var turns: [NormalizedTurn] = []
        var visited = Set<String>()

        for _ in 0..<500 {
            guard let msg = currentMsg, !visited.contains(msg.id) else { break }

            var branchHolder = msg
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
                let (turn, tailMsg) = buildAssistantTurn(
                    firstMsg: msg,
                    visited: &visited,
                    branchHolderId: currentBranchHolderId,
                    branchIndex: currentBranchIndex,
                    branchCount: currentBranchCount
                )
                turns.append(turn)
                branchHolder = tailMsg
            } else {
                visited.insert(msg.id)
            }

            var candidateChildren = childrenByParent[branchHolder.id] ?? []
            if branchHolder.id != msg.id {
                candidateChildren.append(contentsOf: childrenByParent[msg.id] ?? [])
            }
            let sortedCandidates = sortSiblings(candidateChildren)
                .filter { $0.role != "tool" && !visited.contains($0.id) }

            var seenChildIds = Set<String>()
            let children = sortedCandidates.filter { seenChildIds.insert($0.id).inserted }
            if children.isEmpty { break }

            let rawMetaIdx = branchHolder.activeBranchIndex ?? msg.activeBranchIndex
            if allowPendingBranch, let rawMetaIdx, rawMetaIdx >= children.count {
                break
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
                if let nextParent = nextMsg.parentId, nextParent == msg.id || nextParent == branchHolder.id {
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
                    let resMsg = toolResultByCallId[tc.id]
                    return ToolExecution(
                        id: tc.id,
                        identifier: tc.identifier.isEmpty ? "tool" : tc.identifier,
                        apiName: tc.apiName.isEmpty ? "call" : tc.apiName,
                        arguments: tc.arguments,
                        status: resMsg?.errorMessage != nil ? .error : .done,
                        result: resMsg?.content
                    )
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
