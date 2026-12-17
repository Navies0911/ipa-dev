import Foundation
import SwiftUI
import UIKit

/// Collapsible reasoning trace and tool execution activity rows following OpenChamber's
/// "muted verb, bright argument" and single-state-per-spot visual contract.
struct ToolActivityView: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let reasoning: String?
    let reasoningDuration: Double?
    let tools: [ToolExecution]
    let isStreaming: Bool
    let clockTick: Int
    var onOpenWorkspace: (() -> Void)? = nil

    @State private var reasoningExpanded = false
    @State private var userToggledReasoning = false
    @State private var groupExpanded = false
    @State private var expandedToolIDs: Set<String> = []
    @State private var wasStreaming = false

    init(
        reasoning: String?,
        reasoningDuration: Double? = nil,
        tools: [ToolExecution],
        isStreaming: Bool = false,
        clockTick: Int = 0,
        onOpenWorkspace: (() -> Void)? = nil
    ) {
        self.reasoning = reasoning
        self.reasoningDuration = reasoningDuration
        self.tools = tools
        self.isStreaming = isStreaming
        self.clockTick = clockTick
        self.onOpenWorkspace = onOpenWorkspace
    }

    private var trimmedReasoning: String {
        reasoning?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private var hasReasoning: Bool {
        !trimmedReasoning.isEmpty
    }

    private var hasTools: Bool {
        !tools.isEmpty
    }

    private var hasRunningTool: Bool {
        tools.contains { $0.status == .running }
    }

    var body: some View {
        if hasReasoning || hasTools {
            VStack(alignment: .leading, spacing: OCSpacing.xs + 2) {
                if hasReasoning {
                    reasoningSection
                }

                if hasTools {
                    toolsSection
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onAppear {
                wasStreaming = isStreaming
            }
            .onChange(of: isStreaming) { _, nowStreaming in
                if wasStreaming && !nowStreaming && !userToggledReasoning {
                    withAnimation(OCMotion.layout(reduceMotion: reduceMotion)) {
                        reasoningExpanded = false
                    }
                }
                wasStreaming = nowStreaming
            }
        }
    }

    // MARK: - Reasoning Trace

    private var reasoningSection: some View {
        let isThinkingNow = isStreaming && !hasRunningTool && (reasoningDuration == nil || reasoningDuration == 0)
        return VStack(alignment: .leading, spacing: OCSpacing.xs) {
            Button {
                OCHaptics.selection()
                userToggledReasoning = true
                withAnimation(OCMotion.layout(reduceMotion: reduceMotion)) {
                    reasoningExpanded.toggle()
                }
            } label: {
                HStack(spacing: OCSpacing.xs) {
                    if isThinkingNow {
                        Text("Thinking")
                            .font(OCTypography.uiCaption)
                            .foregroundStyle(theme.textMuted)
                        OCBusyDots(tick: clockTick, color: theme.textMuted)
                    } else if let duration = reasoningDuration, duration > 0 {
                        Text("Thought for \(Formatters.duration(ms: duration))")
                            .font(OCTypography.uiCaption)
                            .monospacedDigit()
                            .foregroundStyle(theme.textMuted)
                    } else {
                        Text("Thought")
                            .font(OCTypography.uiCaption)
                            .foregroundStyle(theme.textMuted)
                    }

                    Image(systemName: reasoningExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(theme.textSeparator)
                }
                .frame(minHeight: 30, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(reasoningExpanded ? "Collapse reasoning" : "Expand reasoning")

            if reasoningExpanded {
                HStack(alignment: .top, spacing: OCSpacing.md) {
                    Capsule(style: .continuous)
                        .fill(theme.divider)
                        .frame(width: 2)

                    Text(trimmedReasoning)
                        .font(OCTypography.uiCaptionRegular)
                        .foregroundStyle(theme.textMuted)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.leading, 2)
                .padding(.bottom, OCSpacing.xs)
                .transition(.opacity)
            }
        }
    }

    // MARK: - Tools

    @ViewBuilder
    private var toolsSection: some View {
        if tools.count == 1, let single = tools.first {
            ToolRowCard(
                tool: single,
                clockTick: clockTick,
                isExpanded: expandedToolIDs.contains(single.id),
                onToggle: { toggleTool(single.id) },
                onOpenWorkspace: onOpenWorkspace
            )
        } else {
            groupedToolsCard
        }
    }

    private var groupedToolsCard: some View {
        let runningTool = tools.first { $0.status == .running }
        let errorCount = tools.filter { $0.status == .error }.count
        let nonActivator = tools.filter { !ToolCatalog.isActivator($0) }
        let displayCount = nonActivator.isEmpty ? tools.count : nonActivator.count

        return VStack(alignment: .leading, spacing: 0) {
            Button {
                OCHaptics.selection()
                withAnimation(OCMotion.layout(reduceMotion: reduceMotion)) {
                    groupExpanded.toggle()
                }
            } label: {
                HStack(spacing: OCSpacing.sm) {
                    groupLeadingGlyph(running: runningTool != nil, hasError: errorCount > 0)

                    groupSummaryText(runningTool: runningTool, nonActivator: nonActivator, displayCount: displayCount)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if errorCount > 0 && runningTool == nil {
                        Text("\(errorCount) failed")
                            .font(OCTypography.uiMicroMedium)
                            .foregroundStyle(theme.statusError)
                            .lineLimit(1)
                    }

                    Image(systemName: groupExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.textSeparator)
                }
                .padding(.horizontal, OCSpacing.md)
                .frame(minHeight: 38)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if groupExpanded {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(tools.enumerated()), id: \.offset) { index, tool in
                        let stepKey = tool.id.isEmpty ? "\(index)-\(tool.apiName)" : "\(tool.id)-\(index)"
                        ToolTimelineRow(
                            tool: tool,
                            isLast: index == tools.count - 1,
                            clockTick: clockTick,
                            isExpanded: expandedToolIDs.contains(stepKey),
                            onToggle: { toggleTool(stepKey) },
                            onOpenWorkspace: onOpenWorkspace
                        )
                    }
                }
                .padding(.horizontal, OCSpacing.sm)
                .padding(.bottom, OCSpacing.sm)
                .padding(.top, OCSpacing.xxs)
            }
        }
        .ocTile(cornerRadius: 10)
    }

    @ViewBuilder
    private func groupLeadingGlyph(running: Bool, hasError: Bool) -> some View {
        if running {
            OCSpinnerGlyph(tick: clockTick, size: 13, color: theme.statusRunning)
        } else if hasError {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(theme.statusError)
                .frame(width: 14, height: 14)
        } else {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(theme.statusCompleted)
                .frame(width: 14, height: 14)
        }
    }

    @ViewBuilder
    private func groupSummaryText(
        runningTool: ToolExecution?,
        nonActivator: [ToolExecution],
        displayCount: Int
    ) -> some View {
        if let running = runningTool {
            let meta = ToolCatalog.describe(running)
            let detail = ToolCatalog.extractPrimaryArgument(running.arguments)
            HStack(spacing: 5) {
                Text(meta.activeLabel)
                    .font(OCTypography.uiCaptionRegular)
                    .foregroundStyle(theme.textMuted)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(OCTypography.uiCaption)
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                }
                Text("· \(tools.count) steps")
                    .font(OCTypography.uiMicro)
                    .monospacedDigit()
                    .foregroundStyle(theme.textMuted)
            }
        } else {
            let labels = uniqueOrderedLabels(from: nonActivator.isEmpty ? tools : nonActivator)
            let preview = labels.prefix(2).joined(separator: ", ")
            HStack(spacing: 5) {
                Text("\(displayCount) steps")
                    .font(OCTypography.uiCaption)
                    .monospacedDigit()
                    .foregroundStyle(theme.textPrimary)
                if !preview.isEmpty {
                    Text("·")
                        .foregroundStyle(theme.textSeparator)
                    Text(labels.count > 2 ? "\(preview) +\(labels.count - 2)" : preview)
                        .font(OCTypography.uiCaptionRegular)
                        .foregroundStyle(theme.textMuted)
                        .lineLimit(1)
                }
            }
        }
    }

    private func uniqueOrderedLabels(from items: [ToolExecution]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for item in items {
            let label = ToolCatalog.describe(item).doneLabel
            if seen.insert(label).inserted {
                out.append(label)
            }
        }
        return out
    }

    private func toggleTool(_ id: String) {
        OCHaptics.selection()
        withAnimation(OCMotion.layout(reduceMotion: reduceMotion)) {
            if expandedToolIDs.contains(id) {
                expandedToolIDs.remove(id)
            } else {
                expandedToolIDs.insert(id)
            }
        }
    }
}

// MARK: - Single Tool Row Card

private struct ToolRowCard: View {
    @Environment(\.appTheme) private var theme

    let tool: ToolExecution
    let clockTick: Int
    let isExpanded: Bool
    let onToggle: () -> Void
    let onOpenWorkspace: (() -> Void)?

    private var hasPayload: Bool {
        let hasArgs = !(tool.arguments?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let hasRes = !(tool.result?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        return hasArgs || hasRes
    }

    var body: some View {
        let meta = ToolCatalog.describe(tool)
        let arg = ToolCatalog.extractPrimaryArgument(tool.arguments)

        VStack(alignment: .leading, spacing: 0) {
            Button {
                if hasPayload { onToggle() }
            } label: {
                HStack(spacing: OCSpacing.sm) {
                    toolStatusLeading(meta: meta)

                    Text(tool.status == .running ? meta.activeLabel : meta.doneLabel)
                        .font(OCTypography.uiCaptionRegular)
                        .foregroundStyle(theme.textMuted)
                        .fixedSize(horizontal: true, vertical: false)

                    if let arg, !arg.isEmpty {
                        Text(arg)
                            .font(OCTypography.uiCaption)
                            .foregroundStyle(theme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer(minLength: OCSpacing.xs)

                    if hasPayload {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(theme.textSeparator)
                    }
                }
                .padding(.horizontal, OCSpacing.md)
                .frame(minHeight: 38)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!hasPayload)

            if isExpanded && hasPayload {
                ToolPayloadDetail(tool: tool, meta: meta, onOpenWorkspace: onOpenWorkspace)
                    .padding(.horizontal, OCSpacing.md)
                    .padding(.bottom, OCSpacing.md)
                    .padding(.top, OCSpacing.xxs)
            }
        }
        .ocTile(cornerRadius: 10)
    }

    @ViewBuilder
    private func toolStatusLeading(meta: ToolMeta) -> some View {
        switch tool.status {
        case .running:
            OCSpinnerGlyph(tick: clockTick, size: 13, color: theme.statusRunning)
        case .error:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(theme.statusError)
                .frame(width: 14, height: 14)
        case .done:
            Image(systemName: meta.systemImage)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(theme.textMuted)
                .frame(width: 14, height: 14)
        }
    }
}

// MARK: - Timeline Row (Inside Grouped Card)

private struct ToolTimelineRow: View {
    @Environment(\.appTheme) private var theme

    let tool: ToolExecution
    let isLast: Bool
    let clockTick: Int
    let isExpanded: Bool
    let onToggle: () -> Void
    let onOpenWorkspace: (() -> Void)?

    private var hasPayload: Bool {
        let hasArgs = !(tool.arguments?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let hasRes = !(tool.result?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        return hasArgs || hasRes
    }

    private var dotColor: Color {
        switch tool.status {
        case .running: return theme.statusRunning
        case .done: return theme.statusCompleted
        case .error: return theme.statusError
        }
    }

    var body: some View {
        let meta = ToolCatalog.describe(tool)
        let arg = ToolCatalog.extractPrimaryArgument(tool.arguments)

        HStack(alignment: .top, spacing: OCSpacing.sm) {
            VStack(spacing: 0) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 6, height: 6)
                    .padding(.top, 14)

                if !isLast {
                    Rectangle()
                        .fill(theme.divider)
                        .frame(width: 1)
                        .frame(maxHeight: .infinity)
                        .padding(.top, 3)
                }
            }
            .frame(width: 12)

            VStack(alignment: .leading, spacing: 0) {
                Button {
                    if hasPayload { onToggle() }
                } label: {
                    HStack(spacing: OCSpacing.xs) {
                        Image(systemName: meta.systemImage)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(theme.textMuted)
                            .frame(width: 14)

                        Text(tool.status == .running ? meta.activeLabel : meta.doneLabel)
                            .font(OCTypography.uiCaptionRegular)
                            .foregroundStyle(theme.textMuted)
                            .fixedSize(horizontal: true, vertical: false)

                        if let arg, !arg.isEmpty {
                            Text(arg)
                                .font(OCTypography.uiCaption)
                                .foregroundStyle(theme.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }

                        Spacer(minLength: OCSpacing.xs)

                        if tool.status == .running {
                            OCSpinnerGlyph(tick: clockTick, size: 11, color: theme.statusRunning)
                        }

                        if hasPayload {
                            Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(theme.textSeparator)
                        }
                    }
                    .padding(.horizontal, OCSpacing.xs)
                    .frame(minHeight: 34)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!hasPayload)

                if isExpanded && hasPayload {
                    ToolPayloadDetail(tool: tool, meta: meta, onOpenWorkspace: onOpenWorkspace)
                        .padding(.horizontal, OCSpacing.xs)
                        .padding(.bottom, OCSpacing.sm)
                        .padding(.top, 2)
                }
            }
        }
    }
}

// MARK: - Expanded Payload Detail

private struct ToolPayloadDetail: View {
    @Environment(\.appTheme) private var theme

    let tool: ToolExecution
    let meta: ToolMeta
    let onOpenWorkspace: (() -> Void)?

    @State private var copiedField: String?

    private static let outputPreviewLimit = 6_000

    var body: some View {
        let formattedArgs = ToolCatalog.prettyJSON(tool.arguments)
        let formattedOutput = ToolCatalog.formatOutput(tool.result)
        let shouldShowWorkspace = (onOpenWorkspace != nil) && (meta.isWorkspaceRelated || (formattedOutput?.count ?? 0) > 1_200)

        VStack(alignment: .leading, spacing: OCSpacing.sm) {
            if let formattedArgs, !formattedArgs.isEmpty {
                payloadBlock(
                    label: "Arguments · \(tool.apiName.isEmpty ? tool.identifier : tool.apiName)",
                    text: formattedArgs,
                    rawCopy: formattedArgs,
                    fieldKey: "args",
                    maxHeight: 160
                )
            }

            if let formattedOutput, !formattedOutput.isEmpty {
                let truncated = formattedOutput.count > Self.outputPreviewLimit
                let preview = truncated
                    ? String(formattedOutput.prefix(Self.outputPreviewLimit)) + "\n… (truncated)"
                    : formattedOutput
                payloadBlock(
                    label: tool.status == .error ? "Error" : "Output",
                    text: preview,
                    rawCopy: formattedOutput,
                    fieldKey: "out",
                    maxHeight: 220
                )
            }

            if shouldShowWorkspace, let onOpenWorkspace {
                Button {
                    OCHaptics.selection()
                    onOpenWorkspace()
                } label: {
                    HStack(spacing: OCSpacing.xs) {
                        Image(systemName: "sidebar.right")
                            .font(.system(size: 12, weight: .medium))
                        Text("Open Workspace")
                            .font(OCTypography.uiMicroMedium)
                    }
                    .foregroundStyle(theme.accentPrimary)
                    .padding(.vertical, OCSpacing.xs)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func payloadBlock(
        label: String,
        text: String,
        rawCopy: String,
        fieldKey: String,
        maxHeight: CGFloat
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label)
                    .font(OCTypography.code(size: 10.5, weight: .medium))
                    .foregroundStyle(tool.status == .error && fieldKey == "out" ? theme.statusError : theme.textMuted)
                    .lineLimit(1)

                Spacer()

                Button {
                    UIPasteboard.general.string = rawCopy
                    OCHaptics.notification(.success)
                    copiedField = fieldKey
                    Task {
                        try? await Task.sleep(nanoseconds: 1_400_000_000)
                        await MainActor.run {
                            if copiedField == fieldKey { copiedField = nil }
                        }
                    }
                } label: {
                    Image(systemName: copiedField == fieldKey ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(copiedField == fieldKey ? theme.statusCompleted : theme.textMuted)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Copy \(label)")
            }

            ScrollView(.vertical, showsIndicators: true) {
                Text(text)
                    .font(OCTypography.code(size: 11.5))
                    .foregroundStyle(theme.textSecondary)
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(OCSpacing.sm)
            }
            .frame(maxHeight: maxHeight)
            .background(
                theme.codeBg,
                in: RoundedRectangle(cornerRadius: OCRadius.chip, style: .continuous)
            )
        }
    }
}

// MARK: - Tool Classification & Formatting (20+ Tools + Generic Fallback)

private struct ToolMeta {
    let activeLabel: String
    let doneLabel: String
    let systemImage: String
    let isWorkspaceRelated: Bool
}

private enum ToolCatalog {
    static func isActivator(_ tool: ToolExecution) -> Bool {
        let id = tool.identifier.lowercased()
        let api = tool.apiName.lowercased()
        return id.contains("activator") || api.contains("activatetools")
    }

    static func describe(_ tool: ToolExecution) -> ToolMeta {
        let id = tool.identifier.lowercased()
        let api = tool.apiName.lowercased()

        if isActivator(tool) {
            return ToolMeta(activeLabel: "Loading tools", doneLabel: "Loaded tools", systemImage: "sparkles", isWorkspaceRelated: false)
        }
        switch api {
        case "run_python":
            return ToolMeta(activeLabel: "Running Python", doneLabel: "Ran Python", systemImage: "terminal", isWorkspaceRelated: true)
        case "generate_chart":
            return ToolMeta(activeLabel: "Creating chart", doneLabel: "Created chart", systemImage: "chart.bar", isWorkspaceRelated: false)
        case "generate_pdf":
            return ToolMeta(activeLabel: "Generating PDF", doneLabel: "Generated PDF", systemImage: "doc.richtext", isWorkspaceRelated: false)
        case "generate_pptx":
            return ToolMeta(activeLabel: "Generating slides", doneLabel: "Generated slides", systemImage: "rectangle.on.rectangle.angled", isWorkspaceRelated: false)
        case "generate_docx":
            return ToolMeta(activeLabel: "Generating document", doneLabel: "Generated document", systemImage: "doc.text", isWorkspaceRelated: false)
        case "generate_xlsx":
            return ToolMeta(activeLabel: "Generating spreadsheet", doneLabel: "Generated spreadsheet", systemImage: "tablecells", isWorkspaceRelated: false)
        case "generate_file":
            return ToolMeta(activeLabel: "Exporting file", doneLabel: "Exported file", systemImage: "doc.badge.plus", isWorkspaceRelated: true)
        case "generate_qrcode":
            return ToolMeta(activeLabel: "Generating QR code", doneLabel: "Generated QR code", systemImage: "qrcode", isWorkspaceRelated: false)
        case "create_zip_bundle":
            return ToolMeta(activeLabel: "Creating archive", doneLabel: "Created archive", systemImage: "archivebox", isWorkspaceRelated: false)
        case "parse_document":
            return ToolMeta(activeLabel: "Parsing document", doneLabel: "Parsed document", systemImage: "doc.text.magnifyingglass", isWorkspaceRelated: false)
        case "fetch_webpage":
            return ToolMeta(activeLabel: "Reading webpage", doneLabel: "Read webpage", systemImage: "globe", isWorkspaceRelated: false)
        case "get_datetime":
            return ToolMeta(activeLabel: "Checking time", doneLabel: "Checked time", systemImage: "clock", isWorkspaceRelated: false)
        case "get_weather":
            return ToolMeta(activeLabel: "Checking weather", doneLabel: "Checked weather", systemImage: "cloud.sun", isWorkspaceRelated: false)
        case "convert_currency":
            return ToolMeta(activeLabel: "Converting currency", doneLabel: "Converted currency", systemImage: "dollarsign.arrow.circlepath", isWorkspaceRelated: false)
        case "safe_calc":
            return ToolMeta(activeLabel: "Calculating", doneLabel: "Calculated", systemImage: "function", isWorkspaceRelated: false)
        case "dev_utils":
            return ToolMeta(activeLabel: "Running dev utility", doneLabel: "Ran dev utility", systemImage: "chevron.left.forwardslash.chevron.right", isWorkspaceRelated: false)
        default:
            break
        }

        if id.contains("calculator") {
            return ToolMeta(activeLabel: "Calculating", doneLabel: "Calculated", systemImage: "function", isWorkspaceRelated: false)
        }
        if id.contains("memory") {
            return ToolMeta(activeLabel: "Updating memory", doneLabel: "Memory", systemImage: "brain", isWorkspaceRelated: false)
        }
        if id.contains("knowledge") {
            return ToolMeta(activeLabel: "Searching knowledge", doneLabel: "Searched knowledge", systemImage: "books.vertical", isWorkspaceRelated: false)
        }
        if api.contains("web_fetch") || api.contains("fetch") {
            return ToolMeta(activeLabel: "Fetching page", doneLabel: "Fetched page", systemImage: "globe", isWorkspaceRelated: false)
        }
        if id.contains("search") || api.contains("web_search") || api.contains("search") {
            return ToolMeta(activeLabel: "Searching web", doneLabel: "Searched web", systemImage: "magnifyingglass", isWorkspaceRelated: false)
        }
        if id.contains("image") || api.contains("generate_image") || api.contains("generation_result") {
            return ToolMeta(activeLabel: "Generating image", doneLabel: "Generated image", systemImage: "photo", isWorkspaceRelated: false)
        }
        if api.contains("terminal") || api.contains("shell") || api.contains("exec") || api.contains("command") || api == "bash" {
            return ToolMeta(activeLabel: "Running command", doneLabel: "Ran command", systemImage: "terminal", isWorkspaceRelated: true)
        }
        if api.contains("git") {
            return ToolMeta(activeLabel: "Running git", doneLabel: "Ran git", systemImage: "arrow.triangle.branch", isWorkspaceRelated: true)
        }
        if api.contains("read_file") || api.contains("getlocalfile") || api.contains("view_file") {
            return ToolMeta(activeLabel: "Reading file", doneLabel: "Read file", systemImage: "doc.text", isWorkspaceRelated: true)
        }
        if api.contains("write_file") || api.contains("edit_file") || api.contains("patch") {
            return ToolMeta(activeLabel: "Editing file", doneLabel: "Edited file", systemImage: "pencil.line", isWorkspaceRelated: true)
        }
        if id.contains("workspace") || id.contains("device") || api.contains("list_") || api.contains("dir") {
            let name = humanize(api.isEmpty ? id : api)
            return ToolMeta(activeLabel: "Running \(name)", doneLabel: name, systemImage: "folder", isWorkspaceRelated: true)
        }

        let fallback = humanize(api.isEmpty ? (id.isEmpty ? "tool" : id) : api)
        return ToolMeta(activeLabel: "Running \(fallback)", doneLabel: fallback, systemImage: "wrench", isWorkspaceRelated: false)
    }

    static func extractPrimaryArgument(_ rawArgs: String?) -> String? {
        guard let rawArgs = rawArgs?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawArgs.isEmpty,
              let data = rawArgs.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        if let ids = obj["identifiers"] as? [String], !ids.isEmpty {
            return ids.joined(separator: ", ")
        }
        if let from = obj["from_currency"] as? String, let to = obj["to_currency"] as? String {
            let amount = obj["amount"].map { "\($0)" } ?? "1"
            return "\(amount) \(from) → \(to)"
        }
        for key in ["url", "uri"] {
            if let value = obj[key] as? String, let domain = compactURL(value) {
                return domain
            }
        }
        let priorityKeys = ["query", "q", "command", "cmd", "path", "filename", "title", "prompt", "city", "expression", "operation", "code", "reason"]
        for key in priorityKeys {
            if let value = obj[key] as? String {
                let singleLine = value
                    .replacingOccurrences(of: "\r\n", with: " ")
                    .replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !singleLine.isEmpty {
                    if let domain = compactURL(singleLine) { return domain }
                    if key == "path" {
                        return (singleLine as NSString).lastPathComponent
                    }
                    return String(singleLine.prefix(64))
                }
            }
        }
        return nil
    }

    static func prettyJSON(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data),
              JSONSerialization.isValidJSONObject(obj),
              let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
              let string = String(data: pretty, encoding: .utf8) else {
            return raw
        }
        return string
    }

    static func formatOutput(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if let data = raw.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let content = obj["content"] as? String,
           !content.isEmpty {
            return content
        }
        return prettyJSON(raw)
    }

    private static func compactURL(_ raw: String) -> String? {
        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              var host = url.host else {
            return nil
        }
        if host.lowercased().hasPrefix("www.") {
            host = String(host.dropFirst(4))
        }
        let path = url.path
        if path.isEmpty || path == "/" { return host }
        return host + String(path.prefix(24))
    }

    private static func humanize(_ raw: String) -> String {
        raw.replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
