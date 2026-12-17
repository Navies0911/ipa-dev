import SwiftUI

struct SessionsDrawerView: View {
    @Bindable var appState: AppState
    @Environment(\.appTheme) private var theme

    @State private var collapsedBuckets: Set<TopicStatusBucket> = []
    @State private var collapsedProjects: Set<String> = []
    @State private var isDevicesExpanded: Bool = true
    @State private var isUnassignedCollapsed: Bool = false
    @State private var renamingTopic: TopicItem?
    @State private var renameText: String = ""
    @State private var deletingTopic: TopicItem?

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            if appState.isOffline {
                offlineStrip
            }
            DeviceStripView(appState: appState)
                .padding(.top, 4)
                .padding(.bottom, 10)
            modePickerRow
            topicListScroll
            OCHairline()
            drawerFooter
        }
        .background(theme.bgSidebar.ignoresSafeArea())
        .alert("重命名对话", isPresented: Binding(
            get: { renamingTopic != nil },
            set: { if !$0 { renamingTopic = nil } }
        )) {
            TextField("输入新标题", text: $renameText)
            Button("取消", role: .cancel) { renamingTopic = nil }
            Button("保存") {
                if let target = renamingTopic {
                    let next = renameText
                    renamingTopic = nil
                    Task { await appState.renameTopic(topicId: target.id, newTitle: next, isManual: true) }
                }
            }
        }
        .confirmationDialog(
            "确定删除此对话？",
            isPresented: Binding(
                get: { deletingTopic != nil },
                set: { if !$0 { deletingTopic = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除对话", role: .destructive) {
                if let target = deletingTopic {
                    deletingTopic = nil
                    Task { await appState.deleteTopic(topicId: target.id) }
                }
            }
            Button("取消", role: .cancel) { deletingTopic = nil }
        } message: {
            Text(deletingTopic?.displayTitle ?? "")
        }
    }

    // MARK: - 56pt Header
    private var headerBar: some View {
        MobileHeaderBar(backgroundColor: theme.bgSidebar, showDivider: false) {
            HStack(spacing: 8) {
                BrandMark(size: 22)
                    .foregroundStyle(theme.accentPrimary)
                Text("LobeChamber")
                    .font(.system(size: 15.5, weight: .semibold))
                    .tracking(-0.2)
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
            }
            .padding(.leading, 2)
        } center: {
            EmptyView()
        } trailing: {
            HStack(spacing: 2) {
                headerIconButton("magnifyingglass", label: "搜索") {
                    appState.isSearchPresented = true
                }
                headerIconButton("square.and.pencil", label: "新建对话") {
                    appState.startNewChat()
                }
                headerIconButton("gearshape", label: "设置") {
                    appState.isSettingsPresented = true
                }
            }
        }
    }

    private func headerIconButton(_ systemName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(theme.textSecondary)
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var offlineStrip: some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi.slash")
                .font(.system(size: 12.5))
                .foregroundStyle(theme.statusAttention)
            Text("离线 · 显示本地缓存")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(theme.textPrimary)
            Spacer()
            Button("重试") {
                Task { await appState.refreshWorkspaceData(silent: false) }
            }
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(theme.statusAttention)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(theme.statusAttentionBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    private var modePickerRow: some View {
        HStack {
            SegmentedPill(
                options: SidebarGroupMode.allCases,
                selection: Binding(
                    get: { appState.groupMode },
                    set: { mode in
                        appState.groupMode = mode
                        appState.updateSettings { $0.defaultGroupMode = mode }
                        appState.hapticSelectionNonce &+= 1
                    }
                )
            ) { $0.title }
            Spacer()
            if appState.groupMode == .project {
                Button {
                    appState.isNewProjectSheetPresented = true
                } label: {
                    Label("新建项目", systemImage: "folder.badge.plus")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(theme.accentPrimary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    // MARK: - Main Scrollable List (List enables native iOS swipeActions)
    private var topicListScroll: some View {
        List {
            if appState.groupMode == .status {
                statusGroupedContent
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 1, leading: 10, bottom: 1, trailing: 10))
            } else {
                projectGroupedContent
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 1, leading: 10, bottom: 1, trailing: 10))
            }
            devicesSection
                .padding(.top, 16)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 1, leading: 10, bottom: 16, trailing: 10))
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 10)
        .refreshable {
            await appState.refreshWorkspaceData(silent: true)
        }
    }

    // MARK: - Status Mode (NO duplicate top running box!)
    @ViewBuilder
    private var statusGroupedContent: some View {
        let effective = appState.effectiveTopicsForGrouping()
        let sections = TopicGrouping.groupByStatus(topics: effective, liveRuns: appState.liveRuns)

        if sections.isEmpty {
            emptyListPlaceholder
        } else {
            ForEach(sections) { section in
                let isCollapsed = collapsedBuckets.contains(section.bucket)
                statusSectionHeader(section: section, isCollapsed: isCollapsed)
                    .padding(.top, section.id == sections.first?.id ? 4 : 16)

                if !isCollapsed {
                    if section.bucket == .recent {
                        recentSubgroupedRows(section.items)
                    } else {
                        ForEach(section.items) { topic in
                            sessionRow(topic, showProjectPill: true)
                        }
                    }
                }
            }
        }
    }

    private func statusSectionHeader(section: TopicStatusSection, isCollapsed: Bool) -> some View {
        Button {
            withAnimation(OCMotion.layout) {
                if isCollapsed { collapsedBuckets.remove(section.bucket) }
                else { collapsedBuckets.insert(section.bucket) }
            }
        } label: {
            HStack(spacing: 6) {
                Text(bucketLabel(section.bucket))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(bucketCaptionColor(section.bucket))
                Text("\(section.items.count)")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.textMuted)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(theme.bgTileInset, in: Capsule())
                Spacer()
                Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(theme.textMuted)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func recentSubgroupedRows(_ items: [TopicItem]) -> some View {
        let grouped = splitRecentByDate(items)
        ForEach(grouped, id: \.label) { group in
            Text(group.label)
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(theme.textMuted)
                .padding(.horizontal, 10)
                .padding(.top, 8)
                .padding(.bottom, 2)
            ForEach(group.items) { topic in
                sessionRow(topic, showProjectPill: true)
            }
        }
    }

    // MARK: - Project Mode
    @ViewBuilder
    private var projectGroupedContent: some View {
        let effective = appState.effectiveTopicsForGrouping()

        if appState.projects.isEmpty && effective.isEmpty {
            emptyListPlaceholder
        } else {
            ForEach(appState.projects) { project in
                let pTopics = effective.filter { appState.project(for: $0)?.id == project.id }
                let isCollapsed = collapsedProjects.contains(project.id)
                let dots = TopicGrouping.activityDots(for: pTopics, liveRuns: appState.liveRuns)

                projectHeader(project: project, count: pTopics.count, dots: dots, isCollapsed: isCollapsed)
                    .padding(.top, project.id == appState.projects.first?.id ? 6 : 14)

                if !isCollapsed {
                    if pTopics.isEmpty {
                        Text("暂无对话")
                            .font(.system(size: 12.5))
                            .foregroundStyle(theme.textMuted)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 6)
                    } else {
                        ForEach(pTopics) { topic in
                            sessionRow(topic, showProjectPill: false)
                        }
                    }
                }
            }

            let unassigned = effective.filter { appState.project(for: $0) == nil }
            if !unassigned.isEmpty {
                let dots = TopicGrouping.activityDots(for: unassigned, liveRuns: appState.liveRuns)
                Button {
                    withAnimation(OCMotion.layout) { isUnassignedCollapsed.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "tray")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.textMuted)
                        Text("未归类")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(theme.textMuted)
                        Text("\(unassigned.count)")
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(theme.textMuted)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(theme.bgTileInset, in: Capsule())
                        if isUnassignedCollapsed && !dots.isEmpty {
                            OCActivityDots(dots: dots)
                        }
                        Spacer()
                        Image(systemName: isUnassignedCollapsed ? "chevron.right" : "chevron.down")
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.textMuted)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 16)

                if !isUnassignedCollapsed {
                    ForEach(unassigned) { topic in
                        sessionRow(topic, showProjectPill: false)
                    }
                }
            }
        }
    }

    private func projectHeader(project: ProjectItem, count: Int, dots: ProjectActivityDots, isCollapsed: Bool) -> some View {
        HStack(spacing: 6) {
            Button {
                withAnimation(OCMotion.layout) {
                    if isCollapsed { collapsedProjects.remove(project.id) }
                    else { collapsedProjects.insert(project.id) }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(theme.textMuted)
                        .frame(width: 10)
                    Image(systemName: "folder")
                        .font(.system(size: 12.5))
                        .foregroundStyle(theme.textSecondary)
                    Text(project.name)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                    Text("\(count)")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(theme.textMuted)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(theme.bgTileInset, in: Capsule())
                    if isCollapsed && !dots.isEmpty {
                        OCActivityDots(dots: dots)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                appState.startNewChat(projectId: project.id)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(theme.textMuted)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("在项目中新建对话")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .contextMenu {
            Button {
                appState.startNewChat(projectId: project.id)
            } label: {
                Label("在此项目新建对话", systemImage: "square.and.pencil")
            }
            Button {
                appState.editingProject = project
            } label: {
                Label("编辑项目", systemImage: "pencil")
            }
            Divider()
            Button(role: .destructive) {
                Task { await appState.deleteProject(id: project.id) }
            } label: {
                Label("删除项目", systemImage: "trash")
            }
        }
    }

    private func sessionRow(_ topic: TopicItem, showProjectPill: Bool) -> some View {
        SessionRowView(
            appState: appState,
            topic: topic,
            showProjectPill: showProjectPill,
            onRequestRename: { target in
                renameText = target.title ?? ""
                renamingTopic = target
            },
            onRequestDelete: { target in
                deletingTopic = target
            }
        )
    }

    // MARK: - Compact Collapsible Devices Section
    private var devicesSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            OCHairline()
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            Button {
                withAnimation(OCMotion.layout) { isDevicesExpanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Text("设备")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(theme.textMuted)
                    Text("\(appState.devices.filter(\.online).count)/\(appState.devices.count)")
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(theme.textMuted)
                    Spacer()
                    Image(systemName: isDevicesExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.textMuted)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isDevicesExpanded {
                if appState.devices.isEmpty {
                    Button {
                        appState.isDevicesSheetPresented = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "desktopcomputer")
                                .font(.system(size: 13))
                                .foregroundStyle(theme.textMuted)
                            Text("暂无已连接设备 · 查看连接方式")
                                .font(.system(size: 13))
                                .foregroundStyle(theme.textMuted)
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .frame(minHeight: 38)
                    }
                    .buttonStyle(.plain)
                } else {
                    ForEach(appState.devices) { device in
                        Button {
                            appState.openWorkspace(for: device.deviceId)
                        } label: {
                            HStack(spacing: 8) {
                                OCStatusDot(
                                    color: device.online ? theme.statusCompleted : theme.textSeparator,
                                    size: 7,
                                    isHollow: !device.online
                                )
                                Text(device.displayName)
                                    .font(.system(size: 13.5))
                                    .foregroundStyle(device.online ? theme.textPrimary : theme.textMuted)
                                    .lineLimit(1)
                                Spacer()
                                if device.online {
                                    Text("在线")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(theme.statusCompleted)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(theme.statusCompletedBg, in: Capsule())
                                } else {
                                    Text(Formatters.relativeTime(device.lastSeen))
                                        .font(.system(size: 11.5).monospacedDigit())
                                        .foregroundStyle(theme.textMuted)
                                }
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(theme.textSeparator)
                            }
                            .padding(.horizontal, 10)
                            .frame(minHeight: 40)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - Drawer Footer (Agent switcher + Tools Hub + Context/Memory)
    private var drawerFooter: some View {
        HStack(spacing: 6) {
            if appState.agents.isEmpty {
                Button {
                    Task { await appState.refreshWorkspaceData(silent: false) }
                } label: {
                    HStack(spacing: 6) {
                        if appState.isRefreshing {
                            ProgressView().scaleEffect(0.65).frame(width: 14, height: 14)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 12))
                        }
                        Text(appState.isRefreshing ? "加载助手…" : "重载助手")
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(theme.textSecondary)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 38)
                    .ocSurfaceButton(cornerRadius: 12)
                }
                .buttonStyle(OCTactileButtonStyle())
            } else {
                Menu {
                    ForEach(appState.agents) { agent in
                        Button {
                            appState.activeAgentId = agent.id
                            appState.startNewChat()
                        } label: {
                            if appState.activeAgent?.id == agent.id {
                                Label(agent.displayTitle, systemImage: "checkmark")
                            } else {
                                Text(agent.displayTitle)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "person.crop.circle")
                            .font(.system(size: 15))
                            .foregroundStyle(theme.textSecondary)
                        Text(appState.activeAgent?.displayTitle ?? "助手")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(theme.textPrimary)
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10))
                            .foregroundStyle(theme.textMuted)
                    }
                    .padding(.horizontal, 10)
                    .frame(minHeight: 38)
                    .ocSurfaceButton(cornerRadius: 12)
                }
            }

            Spacer(minLength: 4)

            footerShortcut(icon: "puzzlepiece.extension", label: "工具", badge: appState.totalConnectorToolCount) {
                appState.isToolsHubPresented = true
            }
            footerShortcut(icon: "books.vertical", label: "知识与记忆", badge: 0) {
                appState.isContextSheetPresented = true
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private func footerShortcut(icon: String, label: String, badge: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 14))
                if badge > 0 {
                    Text("\(badge)")
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                }
            }
            .foregroundStyle(theme.textSecondary)
            .padding(.horizontal, 9)
            .frame(minHeight: 36)
            .background(theme.bgTile, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var emptyListPlaceholder: some View {
        VStack(spacing: 10) {
            Image(systemName: "bubble.left.and.bubble.right")
                .font(.system(size: 26))
                .foregroundStyle(theme.textMuted)
            Text("暂无对话")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(theme.textSecondary)
            Text("点击右上角开始新对话")
                .font(.system(size: 12.5))
                .foregroundStyle(theme.textMuted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    // MARK: - Helpers
    private func bucketLabel(_ bucket: TopicStatusBucket) -> String {
        switch bucket {
        case .attention: return "待确认"
        case .running: return "运行中"
        case .unread: return "新完成"
        case .failed: return "失败"
        case .pinned: return "已置顶"
        case .recent: return "最近对话"
        }
    }

    private func bucketCaptionColor(_ bucket: TopicStatusBucket) -> Color {
        switch bucket {
        case .attention: return theme.statusAttention
        case .running: return theme.statusRunning
        case .unread: return theme.statusCompleted
        case .failed: return theme.statusError
        case .pinned, .recent: return theme.textMuted
        }
    }

    private struct DateBucket {
        let label: String
        let items: [TopicItem]
    }

    private func splitRecentByDate(_ items: [TopicItem]) -> [DateBucket] {
        let calendar = Calendar.current
        let now = Date()
        var today: [TopicItem] = []
        var yesterday: [TopicItem] = []
        var week: [TopicItem] = []
        var older: [TopicItem] = []

        for item in items {
            let date = item.updatedAt ?? item.createdAt ?? .distantPast
            if calendar.isDateInToday(date) {
                today.append(item)
            } else if calendar.isDateInYesterday(date) {
                yesterday.append(item)
            } else if let sevenDaysAgo = calendar.date(byAdding: .day, value: -7, to: now), date >= sevenDaysAgo {
                week.append(item)
            } else {
                older.append(item)
            }
        }
        var result: [DateBucket] = []
        if !today.isEmpty { result.append(DateBucket(label: "今天", items: today)) }
        if !yesterday.isEmpty { result.append(DateBucket(label: "昨天", items: yesterday)) }
        if !week.isEmpty { result.append(DateBucket(label: "7 天内", items: week)) }
        if !older.isEmpty { result.append(DateBucket(label: "更早", items: older)) }
        return result
    }
}
