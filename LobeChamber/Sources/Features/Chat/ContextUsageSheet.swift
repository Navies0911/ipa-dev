import SwiftUI

struct ContextUsageSheet: View {
    @ObservedObject var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    private var contextWindow: Int {
        appState.activeModel?.contextWindowTokens ?? 128_000
    }

    private var exportedFiles: [MessageFileItem] {
        MessageNormalizer.extractExportedFiles(from: appState.activeNormalizedTurns)
    }

    var body: some View {
        let cache = appState.activeSessionCacheStats
        return NavigationStack {
            List {
                Section("上下文窗口") {
                    HStack(spacing: 16) {
                        ContextUsageRing(progress: appState.activeContextUsageProgress, size: 42)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(Formatters.compactTokens(appState.activeCurrentContextTokens)) / \(Formatters.compactTokens(contextWindow)) tokens")
                                .font(.system(size: 16, weight: .semibold).monospacedDigit())
                                .foregroundStyle(theme.textPrimary)
                            Text(String(format: "当前已占 %.1f%% · 共 %d 条消息", appState.activeContextUsageProgress * 100, appState.activeNormalizedTurns.count))
                                .font(.system(size: 13).monospacedDigit())
                                .foregroundStyle(theme.textMuted)
                        }
                    }
                    .padding(.vertical, 4)

                    if appState.activeTotalTokens > 0 {
                        LabeledContent("累计吞吐", value: "\(Formatters.compactTokens(appState.activeTotalTokens)) tok")
                    }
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

                if cache.totalInput > 0 || cache.totalCached > 0 || cache.totalWrite > 0 {
                    Section("Prompt 缓存命中") {
                        if cache.latestInput > 0 {
                            let latestPct = cache.latestCached > 0
                                ? min(100, Double(cache.latestCached) / Double(cache.latestInput) * 100)
                                : 0
                            LabeledContent("本轮缓存命中") {
                                if cache.latestCached > 0 {
                                    Text(String(format: "%.1f%% (%@/%@)", latestPct, Formatters.compactTokens(cache.latestCached), Formatters.compactTokens(cache.latestInput)))
                                        .foregroundStyle(theme.statusCompleted)
                                        .monospacedDigit()
                                } else if cache.latestWrite > 0 {
                                    Text("已写入 \(Formatters.compactTokens(cache.latestWrite))")
                                        .foregroundStyle(theme.accentPrimary)
                                        .monospacedDigit()
                                } else {
                                    Text("未命中")
                                        .foregroundStyle(theme.textMuted)
                                }
                            }
                        }
                        if cache.totalInput > 0 {
                            let totalPct = cache.totalCached > 0
                                ? min(100, Double(cache.totalCached) / Double(cache.totalInput) * 100)
                                : 0
                            LabeledContent("本对话累计命中") {
                                Text(cache.totalCached > 0
                                     ? String(format: "%.1f%% (%@)", totalPct, Formatters.compactTokens(cache.totalCached))
                                     : "0%")
                                    .foregroundStyle(cache.totalCached > 0 ? theme.statusCompleted : theme.textMuted)
                                    .monospacedDigit()
                            }
                        }
                    }
                    .listRowBackground(theme.bgElevated)
                    .listRowSeparatorTint(theme.divider)
                }

                Section("执行环境与工具") {
                    Button {
                        dismiss()
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(320))
                            appState.isCapabilitySheetPresented = true
                        }
                    } label: {
                        LabeledContent("执行位置") {
                            Text(appState.activeTopicDevice?.displayName ?? "云端")
                                .foregroundStyle(theme.textSecondary)
                        }
                    }
                    LabeledContent("工具路由") {
                        Text("自动路由（\(appState.totalConnectorToolCount) 项可用）")
                            .foregroundStyle(theme.textSecondary)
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
