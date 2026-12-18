import SwiftUI

struct SearchSheetView: View {
    @Bindable var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    private enum Scope: String, Hashable, Identifiable, CaseIterable {
        case all, topics, messages
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: return "全部"
            case .topics: return "对话"
            case .messages: return "消息"
            }
        }
    }

    @State private var query: String = ""
    @State private var scope: Scope = .all
    @State private var topicHits: [TopicItem] = []
    @State private var messageHits: [MessageSearchHit] = []
    @State private var isSearching: Bool = false
    @State private var searchTask: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    SegmentedPill(options: Scope.allCases, selection: $scope) { $0.title }
                    Spacer()
                    if appState.isOffline {
                        Text("离线缓存")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(theme.statusAttention)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(theme.statusAttentionBg, in: Capsule())
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                resultsList
            }
            .background(theme.bgCanvas.ignoresSafeArea())
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索对话标题与消息内容")
            .onChange(of: query) { _, newValue in
                scheduleSearch(newValue)
            }
            .onDisappear {
                searchTask?.cancel()
                query = ""
            }
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private var resultsList: some View {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return List {
            if trimmed.isEmpty {
                Section("最近对话") {
                    ForEach(appState.visibleTopics.prefix(8)) { topic in
                        topicRow(topic)
                            .listRowBackground(theme.bgElevated)
                            .listRowSeparatorTint(theme.divider)
                    }
                }
            } else {
                if (scope == .all || scope == .topics) && !topicHits.isEmpty {
                    Section("对话（\(topicHits.count)）") {
                        ForEach(topicHits) { topic in
                            topicRow(topic)
                                .listRowBackground(theme.bgElevated)
                                .listRowSeparatorTint(theme.divider)
                        }
                    }
                }
                if (scope == .all || scope == .messages) && !messageHits.isEmpty {
                    Section("消息（\(messageHits.count)）") {
                        ForEach(messageHits) { hit in
                            messageRow(hit)
                                .listRowBackground(theme.bgElevated)
                                .listRowSeparatorTint(theme.divider)
                        }
                    }
                }
                let hasVisibleHits = ((scope == .all || scope == .topics) && !topicHits.isEmpty)
                    || ((scope == .all || scope == .messages) && !messageHits.isEmpty)
                if isSearching {
                    HStack {
                        Spacer()
                        ProgressView().tint(theme.accentPrimary)
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                } else if !hasVisibleHits {
                    ContentUnavailableView.search(text: trimmed)
                        .listRowBackground(Color.clear)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(theme.bgCanvas.ignoresSafeArea())
    }

    private func topicRow(_ topic: TopicItem) -> some View {
        Button {
            dismiss()
            Task { await appState.selectTopic(topicId: topic.id) }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(topic.displayTitle)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                    if let project = appState.project(for: topic) {
                        Text(project.name)
                            .font(.system(size: 12))
                            .foregroundStyle(theme.textMuted)
                    }
                }
                Spacer()
                Text(Formatters.relativeTime(topic.updatedAt))
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(theme.textMuted)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func messageRow(_ hit: MessageSearchHit) -> some View {
        Button {
            dismiss()
            if let tid = hit.topicId {
                Task {
                    await appState.selectTopic(topicId: tid)
                    appState.highlightedMessageId = hit.id
                    try? await Task.sleep(for: .seconds(2))
                    if appState.highlightedMessageId == hit.id {
                        appState.highlightedMessageId = nil
                    }
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(hit.topicTitle ?? "未命名对话")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                    if hit.isOfflineMatch {
                        Text("离线")
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.statusAttention)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(theme.statusAttentionBg, in: Capsule())
                    }
                    Spacer()
                    Text(Formatters.relativeTime(hit.createdAt))
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(theme.textMuted)
                }
                Text(hit.content)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(3)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func scheduleSearch(_ raw: String) {
        searchTask?.cancel()
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            topicHits = []
            messageHits = []
            isSearching = false
            return
        }

        // Instant local topic title filter (only visible topics)
        let lower = trimmed.lowercased()
        topicHits = appState.visibleTopics.filter { $0.displayTitle.lowercased().contains(lower) }

        searchTask = Task {
            // Instant offline FTS5 message search
            if let db = appState.database,
               let offline = try? await db.searchMessagesOffline(query: trimmed, limit: 30),
               !Task.isCancelled {
                messageHits = offline.filter { hit in
                    guard let tid = hit.topicId else { return false }
                    return appState.isTopicIdVisible(tid)
                }
            }

            guard !appState.isOffline else { return }
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled else { return }

            isSearching = true
            defer { isSearching = false }

            async let remoteTopicsTask = appState.api.searchTopics(keywords: trimmed, agentId: nil)
            async let remoteMsgsTask = appState.api.searchMessages(keywords: trimmed, limit: 30)

            let remoteTopics = ((try? await remoteTopicsTask) ?? []).filter { appState.isTopicVisible($0) }
            let remoteMsgs = ((try? await remoteMsgsTask) ?? []).filter { hit in
                guard let tid = hit.topicId else { return false }
                return appState.isTopicIdVisible(tid)
            }
            guard !Task.isCancelled else { return }

            var seenTopics = Set<String>()
            topicHits = (remoteTopics + topicHits).filter { appState.isTopicVisible($0) && seenTopics.insert($0.id).inserted }

            var seenMsgs = Set<String>()
            messageHits = (remoteMsgs + messageHits).filter { hit in
                guard let tid = hit.topicId, appState.isTopicIdVisible(tid) else { return false }
                return seenMsgs.insert(hit.id).inserted
            }
        }
    }
}
