import SwiftUI

struct ModelPickerSheet: View {
    @Bindable var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var searchText: String = ""

    private var chatModels: [ModelItem] {
        let enabled = appState.models.filter { $0.enabled && $0.type == "chat" }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return enabled }
        return enabled.filter {
            $0.displayName.lowercased().contains(q)
                || $0.id.lowercased().contains(q)
                || $0.providerId.lowercased().contains(q)
        }
    }

    private var groupedByProvider: [(provider: String, models: [ModelItem])] {
        let dict = Dictionary(grouping: chatModels, by: \.providerId)
        return dict.keys.sorted().map { key in
            (key, (dict[key] ?? []).sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending })
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if groupedByProvider.isEmpty {
                    ContentUnavailableView("未找到匹配模型", systemImage: "cpu")
                        .listRowBackground(Color.clear)
                } else {
                    ForEach(groupedByProvider, id: \.provider) { group in
                        Section(group.provider) {
                            ForEach(group.models) { model in
                                modelRow(model)
                            }
                        }
                    }
                }
            }
            .searchable(text: $searchText, prompt: "搜索模型名称或服务商")
            .navigationTitle("选择模型")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func modelRow(_ model: ModelItem) -> some View {
        let isSelected = appState.activeModel?.id == model.id && appState.activeModel?.providerId == model.providerId
        return Button {
            Task {
                await appState.selectModel(model)
                dismiss()
            }
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.displayName)
                        .font(.system(size: 15, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(theme.textPrimary)
                    HStack(spacing: 6) {
                        if let ctx = model.contextWindowTokens, ctx > 0 {
                            Text(Formatters.compactTokens(ctx))
                                .font(.system(size: 11.5).monospacedDigit())
                                .foregroundStyle(theme.textMuted)
                        }
                        abilityIcon("eye", active: model.abilities.vision)
                        abilityIcon("wrench", active: model.abilities.functionCall)
                        abilityIcon("brain", active: model.abilities.reasoning)
                        abilityIcon("doc", active: model.abilities.files)
                    }
                }
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(theme.accentPrimary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func abilityIcon(_ name: String, active: Bool) -> some View {
        if active {
            Image(systemName: name)
                .font(.system(size: 10.5))
                .foregroundStyle(theme.textMuted)
        }
    }
}
