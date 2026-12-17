import SwiftUI

struct ContextUsageSheet: View {
    @Bindable var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    private var contextWindow: Int {
        appState.activeModel?.contextWindowTokens ?? 128_000
    }

    private var exportedFiles: [MessageFileItem] {
        MessageNormalizer.extractExportedFiles(from: appState.activeNormalizedTurns)
    }

    var body: some View {
        NavigationStack {
            List {
                Section("上下文窗口") {
                    HStack(spacing: 16) {
                        ContextUsageRing(progress: appState.activeContextUsageProgress, size: 42)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(Formatters.compactTokens(appState.activeTotalTokens)) / \(Formatters.compactTokens(contextWindow)) tokens")
                                .font(.system(size: 16, weight: .semibold).monospacedDigit())
                                .foregroundStyle(theme.textPrimary)
                            Text(String(format: "已使用 %.1f%% · 共 %d 条消息", appState.activeContextUsageProgress * 100, appState.activeNormalizedTurns.count))
                                .font(.system(size: 13).monospacedDigit())
                                .foregroundStyle(theme.textMuted)
                        }
                    }
                    .padding(.vertical, 4)

                    if let model = appState.activeModel {
                        LabeledContent("当前模型", value: model.shortLabel)
                        LabeledContent("服务商", value: model.providerId)
                    }
                    if let cost = appState.activeTopic?.totalCost, cost > 0 {
                        LabeledContent("累计费用", value: String(format: "$%.4f", cost))
                    }
                }
                .listRowBackground(theme.bgElevated)
                .listRowSeparatorTint(theme.divider)

                Section("执行环境与工具") {
                    Button {
                        dismiss()
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(320))
                            appState.isCapabilitySheetPresented = true
                        }
                    } label: {
                        LabeledContent("执行位置") {
                            Text(appState.activeTopicDevice?.displayName ?? "云端 · LobeHub")
                                .foregroundStyle(theme.textSecondary)
                        }
                    }
                    Button {
                        dismiss()
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(320))
                            appState.isToolsHubPresented = true
                        }
                    } label: {
                        LabeledContent("已启用工具") {
                            Text("\(appState.enabledToolBadgeCount) 已固定 · \(appState.totalConnectorToolCount) 可用")
                                .foregroundStyle(theme.textSecondary)
                        }
                    }
                    Button {
                        dismiss()
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(320))
                            appState.isContextSheetPresented = true
                        }
                    } label: {
                        LabeledContent("知识库与长期记忆") {
                            Text("查看")
                                .foregroundStyle(theme.accentPrimary)
                        }
                    }
                }
                .listRowBackground(theme.bgElevated)
                .listRowSeparatorTint(theme.divider)

                if !exportedFiles.isEmpty {
                    Section("本对话文件") {
                        ForEach(exportedFiles) { file in
                            FileAttachmentCard(
                                file: file,
                                isLoading: appState.loadingPreviewFileIds.contains(file.id)
                            ) {
                                dismiss()
                                Task { @MainActor in
                                    try? await Task.sleep(for: .milliseconds(320))
                                    await appState.previewAttachment(file)
                                }
                            }
                            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(theme.bgCanvas.ignoresSafeArea())
            .navigationTitle("上下文与用量")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
