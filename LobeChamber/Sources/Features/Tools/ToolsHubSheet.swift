import SwiftUI

struct ToolsHubSheet: View {
    @ObservedObject var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    @State private var searchText: String = ""
    @State private var expandedConnectorIds: Set<String> = []
    @State private var syncingIds: Set<String> = []

    private var filteredConnectors: [ConnectorItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return appState.connectors }
        return appState.connectors.filter { c in
            c.name.lowercased().contains(q)
                || c.identifier.lowercased().contains(q)
                || c.tools.contains(where: { $0.toolName.lowercased().contains(q) || ($0.displayName?.lowercased().contains(q) ?? false) })
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("智能调度") {
                    Toggle(isOn: Binding(
                        get: { appState.settings.autoToolsEnabled },
                        set: { val in appState.updateSettings { $0.autoToolsEnabled = val } }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("自动路由工具")
                                .font(.system(size: 15))
                            Text("根据提问意图自动启用匹配的连接器")
                                .font(.system(size: 12.5))
                                .foregroundStyle(theme.textMuted)
                        }
                    }
                    LabeledContent("已启用工具总数", value: "\(appState.totalConnectorToolCount)")
                }
                .listRowBackground(theme.bgElevated)
                .listRowSeparatorTint(theme.divider)

                Section {
                    if filteredConnectors.isEmpty {
                        OCContentUnavailableView(
                            appState.connectors.isEmpty ? "暂无 MCP 连接器" : "无匹配结果",
                            systemImage: "puzzlepiece.extension",
                            description: Text("在 LobeHub 服务端配置的 MCP 连接器会自动同步到这里")
                        )
                        .listRowBackground(Color.clear)
                    } else {
                        ForEach(filteredConnectors) { connector in
                            connectorRow(connector)
                                .listRowBackground(theme.bgElevated)
                                .listRowSeparatorTint(theme.divider)
                        }
                    }
                } header: {
                    Text("MCP 连接器（\(filteredConnectors.count)）")
                }
            }
            .scrollContentBackground(.hidden)
            .background(theme.bgCanvas.ignoresSafeArea())
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索连接器或工具名称")
            .refreshable {
                await appState.refreshConnectors()
            }
            .navigationTitle("工具中心")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .ocTopBarLeading) {
                    Button {
                        Task { await appState.refreshConnectors() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func connectorRow(_ connector: ConnectorItem) -> some View {
        let isPinned = appState.settings.pinnedToolIds.contains(connector.identifier)
        let isExpanded = expandedConnectorIds.contains(connector.id)
        let isSyncing = syncingIds.contains(connector.id)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(connector.name)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(connector.isEnabled ? theme.textPrimary : theme.textMuted)
                        Text("\(connector.toolCount) 工具")
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(theme.textMuted)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(theme.bgTileInset, in: Capsule())
                    }
                    Text(connector.identifier)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(theme.textMuted)
                        .lineLimit(1)
                }
                Spacer()
                Button {
                    guard !isSyncing else { return }
                    syncingIds.insert(connector.id)
                    Task {
                        await appState.syncConnector(connector.id)
                        syncingIds.remove(connector.id)
                    }
                } label: {
                    if isSyncing {
                        ProgressView().scaleEffect(0.7).frame(width: 28, height: 28)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 13.5))
                            .foregroundStyle(theme.textSecondary)
                            .frame(width: 28, height: 28)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("同步工具")

                Toggle("", isOn: Binding(
                    get: { isPinned },
                    set: { _ in appState.togglePinnedTool(connector.identifier) }
                ))
                .labelsHidden()
                .disabled(!connector.isEnabled)
            }

            if !connector.tools.isEmpty {
                Button {
                    withAnimation(OCMotion.layout) {
                        if isExpanded { expandedConnectorIds.remove(connector.id) }
                        else { expandedConnectorIds.insert(connector.id) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(isExpanded ? "收起工具列表" : "查看工具列表")
                            .font(.system(size: 12, weight: .medium))
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10))
                    }
                    .foregroundStyle(theme.accentPrimary)
                }
                .buttonStyle(.plain)

                if isExpanded {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(connector.tools) { tool in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(tool.displayName ?? tool.toolName)
                                    .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(theme.textPrimary)
                                if let desc = tool.description, !desc.isEmpty {
                                    Text(desc)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(theme.textMuted)
                                        .lineLimit(2)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(theme.bgTile, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
        .padding(.vertical, 4)
    }
}
