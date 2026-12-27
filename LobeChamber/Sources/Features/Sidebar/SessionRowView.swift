import SwiftUI

struct SessionRowView: View {
    @ObservedObject var appState: AppState
    let topic: TopicItem
    let showProjectPill: Bool
    var onRequestRename: ((TopicItem) -> Void)? = nil
    var onRequestDelete: ((TopicItem) -> Void)? = nil

    @Environment(\.appTheme) private var theme

    private var liveRun: LiveRunState? {
        appState.liveRuns[topic.id]
    }

    private var bucket: TopicStatusBucket {
        TopicGrouping.bucket(for: topic, liveRun: liveRun)
    }

    private var isSelected: Bool {
        appState.activeTopicId == topic.id || appState.activeDraftKey == topic.id
    }

    private var isNaming: Bool {
        appState.namingTopicIds.contains(topic.id)
    }

    private var isRunning: Bool {
        bucket == .running
    }

    private var isDraft: Bool {
        topic.id.hasPrefix("draft-")
    }

    private var linkedProject: ProjectItem? {
        guard showProjectPill else { return nil }
        return appState.project(for: topic)
    }

    private var linkedDevice: DeviceItem? {
        guard let did = topic.metadata?.effectiveDeviceId, !did.isEmpty else { return nil }
        return appState.devices.first(where: { $0.deviceId == did && $0.online })
    }

    var body: some View {
        HStack(spacing: 6) {
            Button {
                Task { await appState.selectTopic(topicId: topic.id) }
            } label: {
                rowMainContent
            }
            .buttonStyle(.plain)

            if isRunning {
                Button {
                    Task { await appState.stopRun(key: topic.id) }
                } label: {
                    Image(systemName: "stop.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(theme.textSecondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Circle())
                }
                .buttonStyle(OCTactileButtonStyle(pressedScale: 0.9))
                .accessibilityLabel("停止运行")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(minHeight: 42)
        .background(rowBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(theme.accentPrimary.opacity(theme.isDark ? 0.26 : 0.18), lineWidth: OCMetrics.hairline)
            }
        }
        .overlay(alignment: .leading) {
            if isSelected {
                Capsule(style: .continuous)
                    .fill(theme.accentPrimary)
                    .frame(width: 2.5, height: 18)
                    .padding(.leading, 3.5)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if !isDraft {
                if bucket == .unread {
                    Button {
                        Task { await appState.markTopicRead(topicId: topic.id) }
                    } label: {
                        Label("已读", systemImage: "checkmark")
                    }
                    .tint(theme.statusCompleted)
                }
                Button {
                    Task { await appState.toggleFavorite(topicId: topic.id) }
                } label: {
                    Label(topic.favorite ? "取消置顶" : "置顶", systemImage: topic.favorite ? "pin.slash" : "pin")
                }
                .tint(theme.textSecondary)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                onRequestDelete?(topic)
            } label: {
                Label("删除", systemImage: "trash")
            }
            if !isDraft {
                Button {
                    onRequestRename?(topic)
                } label: {
                    Label("重命名", systemImage: "pencil")
                }
                .tint(theme.accentPrimary)
            }
        }
        .contextMenu { contextMenuItems }
    }

    private var rowBackground: Color {
        if isSelected { return theme.selectionFill }
        if bucket == .attention { return theme.statusAttentionBg.opacity(0.6) }
        if isRunning { return theme.statusRunningBg.opacity(0.42) }
        return Color.clear
    }

    private var rowMainContent: some View {
        HStack(spacing: 10) {
            leadingGlyph
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(topic.displayTitle)
                        .font(.system(size: 14.5, weight: (isSelected || bucket == .unread) ? .medium : .regular))
                        .foregroundStyle(isNaming ? theme.textMuted : theme.textPrimary)
                        .lineLimit(1)
                    if isNaming {
                        ProgressView()
                            .scaleEffect(0.55)
                            .frame(width: 12, height: 12)
                    }
                    Spacer(minLength: 4)
                    trailingMeta
                }
                if hasSubtitle {
                    subtitleRow
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var leadingGlyph: some View {
        // Isolate clock.fastTick inside StatusIndicator's leaf spinner so row body never ticks at 4 Hz
        if bucket != .recent {
            StatusIndicator(bucket: bucket, clock: appState.clock, size: 12)
                .frame(width: 14, height: 14)
        }
    }

    @ViewBuilder
    private var trailingMeta: some View {
        if isRunning, let start = liveRun?.startedAt ?? topic.updatedAt {
            SessionElapsedLabel(clock: appState.clock, startDate: start, color: theme.statusRunning)
        } else if bucket == .unread, let start = liveRun?.startedAt, let end = liveRun?.completedAt {
            Text(Formatters.elapsed(max(0, end.timeIntervalSince(start))))
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundStyle(theme.textMuted)
        } else {
            Text(Formatters.relativeTime(topic.updatedAt ?? topic.createdAt))
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundStyle(theme.textMuted)
        }
    }

    private var hasSubtitle: Bool {
        linkedProject != nil || linkedDevice != nil
    }

    private var subtitleRow: some View {
        HStack(spacing: 4) {
            if let project = linkedProject {
                Text(project.name)
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.textMuted)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(theme.bgTileInset, in: Capsule())
                    .lineLimit(1)
            }
            if let device = linkedDevice {
                if linkedProject != nil {
                    Text("·")
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.textSeparator)
                }
                Text(device.online ? device.displayName : "\(device.displayName) · 离线")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.textMuted)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var contextMenuItems: some View {
        if !isDraft {
            Button {
                Task { await appState.aiRenameTopic(topicId: topic.id) }
            } label: {
                Label("AI 智能命名", systemImage: "sparkles")
            }
            Button {
                Task { await appState.toggleFavorite(topicId: topic.id) }
            } label: {
                Label(topic.favorite ? "取消置顶" : "置顶", systemImage: topic.favorite ? "pin.slash" : "pin")
            }
            Button {
                onRequestRename?(topic)
            } label: {
                Label("重命名", systemImage: "pencil")
            }
            if !appState.projects.isEmpty {
                Menu {
                    ForEach(appState.projects) { project in
                        Button {
                            Task { await appState.assignTopic(topic.id, toProject: project.id) }
                        } label: {
                            if appState.project(for: topic)?.id == project.id {
                                Label(project.name, systemImage: "checkmark")
                            } else {
                                Text(project.name)
                            }
                        }
                    }
                } label: {
                    Label("移动到项目", systemImage: "folder")
                }
            }
            if bucket == .unread {
                Button {
                    Task { await appState.markTopicRead(topicId: topic.id) }
                } label: {
                    Label("标记为已读", systemImage: "checkmark.circle")
                }
            }
            Divider()
        }
        Button(role: .destructive) {
            onRequestDelete?(topic)
        } label: {
            Label("删除", systemImage: "trash")
        }
    }
}

private struct SessionElapsedLabel: View {
    @ObservedObject var clock: StatusClock
    let startDate: Date
    let color: Color

    var body: some View {
        let _ = clock.slowTick
        let elapsed = max(0, Date().timeIntervalSince(startDate))
        Text(Formatters.elapsed(elapsed))
            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
            .foregroundStyle(color)
    }
}
