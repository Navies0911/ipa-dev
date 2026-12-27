import SwiftUI

struct ModelPickerSheet: View {
    @ObservedObject var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var searchText: String = ""

    private struct ModelSection: Identifiable {
        let id: String
        let title: String
        let icon: String
        let isSmart: Bool
        let models: [ModelItem]
    }

    private var allChatModels: [ModelItem] {
        appState.models.filter {
            $0.enabled && $0.type == "chat" && !$0.id.lowercased().contains("embedding")
        }
    }

    private var filteredModels: [ModelItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return allChatModels }
        return allChatModels.filter {
            $0.friendlyLabel.lowercased().contains(q)
                || $0.displayName.lowercased().contains(q)
                || $0.shortLabel.lowercased().contains(q)
                || $0.id.lowercased().contains(q)
                || $0.providerId.lowercased().contains(q)
        }
    }

    private func isSmartRouting(_ model: ModelItem) -> Bool {
        model.isSmartRoutingGroup
    }

    private var sections: [ModelSection] {
        let smart = filteredModels
            .filter { isSmartRouting($0) }
            .sorted { $0.friendlyLabel.localizedCaseInsensitiveCompare($1.friendlyLabel) == .orderedAscending }
        let flagship = filteredModels
            .filter { $0.isDirectFlagship }
            .sorted { $0.friendlyLabel.localizedCaseInsensitiveCompare($1.friendlyLabel) == .orderedAscending }
        let others = filteredModels.filter { !isSmartRouting($0) && !$0.isDirectFlagship }

        var result: [ModelSection] = []
        if !smart.isEmpty {
            result.append(ModelSection(
                id: "__smart__",
                title: "智能路由",
                icon: "sparkles",
                isSmart: true,
                models: smart
            ))
        }
        if !flagship.isEmpty {
            result.append(ModelSection(
                id: "__flagship__",
                title: "旗舰直连模型",
                icon: "cpu",
                isSmart: false,
                models: flagship
            ))
        }

        let byProvider = Dictionary(grouping: others, by: \.providerId)
        let sortedProviders = byProvider.keys.sorted { lhs, rhs in
            if lhs == appState.defaultProviderId && rhs != appState.defaultProviderId { return true }
            if rhs == appState.defaultProviderId && lhs != appState.defaultProviderId { return false }
            return lhs.localizedCaseInsensitiveCompare(rhs) == .orderedAscending
        }
        for provider in sortedProviders {
            let items = (byProvider[provider] ?? []).sorted {
                $0.friendlyLabel.localizedCaseInsensitiveCompare($1.friendlyLabel) == .orderedAscending
            }
            result.append(ModelSection(
                id: provider,
                title: provider.isEmpty ? "默认服务商" : provider,
                icon: "cpu",
                isSmart: false,
                models: items
            ))
        }
        return result
    }

    var body: some View {
        NavigationStack {
            Group {
                if appState.isLoadingModels && allChatModels.isEmpty {
                    loadingState
                } else if allChatModels.isEmpty {
                    errorOrEmptyState
                } else {
                    modelList
                }
            }
            .background(theme.bgCanvas.ignoresSafeArea())
            .navigationTitle("选择模型")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .ocTopBarTrailing) {
                    Button {
                        Task { await appState.refreshModels() }
                    } label: {
                        if appState.isLoadingModels {
                            ProgressView().scaleEffect(0.75)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(appState.isLoadingModels)
                    .accessibilityLabel("刷新模型列表")
                }
            }
            .task {
                if allChatModels.isEmpty && !appState.isLoadingModels {
                    await appState.refreshModels()
                }
            }
        }
    }

    private var loadingState: some View {
        VStack(spacing: 12) {
            ProgressView()
                .tint(theme.accentPrimary)
            Text("正在加载可用模型…")
                .font(.system(size: 14))
                .foregroundStyle(theme.textMuted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var errorOrEmptyState: some View {
        VStack(spacing: 16) {
            OCContentUnavailableView {
                Label(
                    appState.modelsError != nil ? "无法加载模型列表" : "暂无可用模型",
                    systemImage: appState.modelsError != nil ? "exclamationmark.triangle" : "cpu"
                )
            } description: {
                Text(
                    appState.modelsError.map { SignInErrorFormatter.describe(message: $0) }
                        ?? "请在 LobeHub 服务端启用至少一个对话模型服务商，或点击下方重试。"
                )
            } actions: {
                Button {
                    Task { await appState.refreshModels() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 13.5, weight: .semibold))
                        Text("重新加载")
                            .font(.system(size: 14.5, weight: .semibold))
                    }
                    .foregroundStyle(theme.accentPrimaryFg)
                    .padding(.horizontal, 20)
                    .frame(minHeight: 42)
                    .background(theme.accentPrimary, in: Capsule())
                }
                .buttonStyle(OCTactileButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var modelList: some View {
        List {
            if let err = appState.modelsError {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(theme.statusError)
                        Text(SignInErrorFormatter.describe(message: err))
                            .font(.system(size: 12.5))
                            .foregroundStyle(theme.textPrimary)
                        Spacer(minLength: 4)
                        Button("重试") {
                            Task { await appState.refreshModels() }
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(theme.statusError)
                    }
                }
                .listRowBackground(theme.statusErrorBg)
            }

            if let active = appState.activeModel, active.isDirectFlagship {
                let activeAccent = ModelAccent.resolve(modelId: active.id, theme: theme)
                Section {
                    ReasoningEffortSlider(
                        levels: active.supportedReasoningEfforts,
                        selection: appState.activeReasoningEffort,
                        accent: activeAccent,
                        compact: true,
                        showHeader: true,
                        showCloseButton: false,
                        hapticsEnabled: appState.settings.hapticsEnabled,
                        onCommit: { next in
                            Task { await appState.setReasoningEffort(next) }
                        }
                    )
                    .padding(.top, 6)
                    .padding(.bottom, 2)
                } header: {
                    HStack(spacing: 6) {
                        ModelAccentDot(accent: activeAccent, size: 7, glowing: true)
                        Text("推理思考等级 · \(active.friendlyLabel)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(theme.textSecondary)
                    }
                    .textCase(nil)
                }
                .listRowBackground(theme.bgElevated)
            }

            if sections.isEmpty {
                OCSearchUnavailableView(text: searchText)
                    .listRowBackground(Color.clear)
            } else {
                ForEach(sections) { section in
                    Section {
                        ForEach(section.models, id: \.self) { model in
                            let isSelected = appState.activeModel?.id == model.id
                                && appState.activeModel?.providerId == model.providerId
                            let rowAccent = ModelAccent.resolve(modelId: model.id, theme: theme)
                            modelRow(model, accent: rowAccent, isSelected: isSelected)
                                .listRowBackground(isSelected ? rowAccent.softBackground(isDark: theme.isDark) : theme.bgElevated)
                                .listRowSeparatorTint(theme.divider)
                        }
                    } header: {
                        HStack(spacing: 6) {
                            Image(systemName: section.icon)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(section.isSmart ? theme.accentPrimary : theme.textMuted)
                            Text(section.title)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(theme.textSecondary)
                            Text("\(section.models.count)")
                                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(theme.textMuted)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(theme.bgTileInset, in: Capsule())
                        }
                        .textCase(nil)
                    }
                }
            }
        }
        .ocThemedSheetList()
        .searchable(
            text: $searchText,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "搜索模型名称或服务商"
        )
        .refreshable {
            await appState.refreshModels()
        }
    }

    private func modelRow(_ model: ModelItem, accent: ModelAccent, isSelected: Bool) -> some View {
        Button {
            appState.selectModel(model)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                ModelAccentDot(accent: accent, size: 8, glowing: isSelected)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 5) {
                    Text(model.friendlyLabel)
                        .font(.system(size: 15, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)

                    if model.displayName != model.id {
                        Text(model.id)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(theme.textMuted)
                            .lineLimit(1)
                    }

                    let hasMeta = (model.contextWindowTokens ?? 0) > 0
                        || model.abilities.vision
                        || model.abilities.functionCall
                        || model.abilities.reasoning
                        || model.abilities.files
                    if hasMeta {
                        HStack(spacing: 5) {
                            if let ctx = model.contextWindowTokens, ctx > 0 {
                                Text(Formatters.compactTokens(ctx))
                                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                    .foregroundStyle(theme.textSecondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(theme.bgTileInset, in: Capsule())
                            }
                            abilityBadge("视觉", icon: "eye", active: model.abilities.vision)
                            abilityBadge("工具", icon: "wrench", active: model.abilities.functionCall)
                            abilityBadge("推理", icon: "brain", active: model.abilities.reasoning)
                            abilityBadge("文件", icon: "doc", active: model.abilities.files)
                        }
                    }
                }
                Spacer(minLength: 6)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(accent.primary)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func abilityBadge(_ label: String, icon: String, active: Bool) -> some View {
        if active {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 9.5))
                Text(label)
                    .font(.system(size: 10.5))
            }
            .foregroundStyle(theme.textMuted)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(theme.bgTile, in: Capsule())
        }
    }
}
