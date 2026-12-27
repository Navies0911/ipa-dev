import SwiftUI

struct SessionsDrawerView: View {
    @ObservedObject var appState: AppState
    @Environment(\.appTheme) private var theme
    @Environment(\.horizontalSizeClass) private var sizeClass

    private static let defaultRecentGroupLimit = 12
    private static let defaultPinnedLimit = 6
    private static let defaultProjectLimit = 8

    @State private var bucketToggles: [TopicStatusBucket: Bool] = [:]
    @State private var ageBucketToggles: [TopicAgeBucket: Bool] = [:]
    @State private var projectToggles: [String: Bool] = [:]
    @State private var unassignedCollapsedOverride: Bool? = nil
    @State private var expandedRowGroups: Set<String> = []
    @State private var renamingTopic: TopicItem?
    @State private var renameText: String = ""
    @State private var deletingTopic: TopicItem?

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            if appState.isOffline {
                offlineStrip
            }
            primaryActionsBar
            DeviceStripView(appState: appState)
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

    // MARK: - 56pt Brand Header (aligned with Lotus Studio Web)
    private var headerBar: some View {
        MobileHeaderBar(backgroundColor: theme.bgSidebar, showDivider: false) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    theme.accentPrimary.opacity(theme.isDark ? 0.22 : 0.14),
                                    theme.accentPrimary.opacity(theme.isDark ? 0.10 : 0.06),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(theme.accentPrimary.opacity(theme.isDark ? 0.28 : 0.18), lineWidth: OCMetrics.hairline)
                        }
                    BrandMark(size: 18)
                        .foregroundStyle(theme.accentPrimary)
                }
                .frame(width: 28, height: 28)

                Text("Lotus Studio")
                    .font(.system(size: 15.5, weight: .semibold))
                    .tracking(-0.2)
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
            }
            .padding(.leading, 4)
        } center: {
            EmptyView()
        } trailing: {
            HStack(spacing: 2) {
                headerIconButton("gearshape", label: "设置") {
                    appState.isSettingsPresented = true
                }
                if sizeClass != .regular {
                    headerIconButton("sidebar.left", label: "收起边栏") {
                        withAnimation(OCMotion.layout) {
                            appState.isLeftDrawerOpen = false
                        }
                        appState.hapticSelectionNonce &+= 1
                    }
                }
            }
        }
    }

    private func headerIconButton(_ systemName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 16, weight: .regular))
                .foregroundStyle(theme.textSecondary)
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: - Primary Actions (New Chat + Search matching Web)
    private var primaryActionsBar: some View {
        HStack(spacing: 8) {
            Button {
                appState.startNewChat()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(theme.accentPrimary)
                    Text("新建对话")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(theme.textPrimary)
                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 38)
                .ocSurfaceButton(cornerRadius: 12)
            }
            .buttonStyle(OCTactileButtonStyle(pressedScale: 0.98))
            .accessibilityLabel("新建对话")

            Button {
                appState.isSearchPresented = true
                appState.hapticSelectionNonce &+= 1
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(theme.textSecondary)
                    .frame(width: 38, height: 38)
                    .ocTile(cornerRadius: 12)
            }
            .buttonStyle(OCTactileButtonStyle(pressedScale: 0.94))
            .accessibilityLabel("搜索历史消息")
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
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
        .padding(.bottom, 8)
    }

    private var modePickerRow: some View {
        HStack(spacing: 8) {
            SegmentedPill(
                options: SidebarGroupMode.allCases,
                selection: Binding(
                    get: { appState.groupMode },
                    set: { mode in
                        appState.groupMode = mode
                        appState.updateSettings { $0.defaultGroupMode = mode }
                        appState.hapticSelectionNonce &+= 1
                    }
                ),
                fullWidth: true
            ) { $0.title }

            if appState.groupMode == .project {
                Button {
                    appState.isNewProjectSheetPresented = true
                } label: {
                    Image(systemName: "folder.badge.plus")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(theme.accentPrimary)
                        .frame(width: 36, height: 36)
                        .ocSurfaceButton(cornerRadius: 12)
                }
                .buttonStyle(OCTactileButtonStyle(pressedScale: 0.94))
                .accessibilityLabel("新建项目")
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
            Color.clear
                .frame(height: 12)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 10)
        .refreshable {
            await appState.refreshWorkspaceData(silent: true)
        }
    }

    // MARK: - Status Mode (Flat 2-bucket history: 近 7 天 / 7 天前, zero nested wrapper)
    @ViewBuilder
    private var statusGroupedContent: some View {
        let effective = appState.effectiveTopicsForGrouping()
        let sections = TopicGrouping.groupByStatus(topics: effective, liveRuns: appState.liveRuns)
        let activeSpecialSections = sections.filter { $0.bucket != .recent }
        let recentItems = sections.first(where: { $0.bucket == .recent })?.items ?? []
        let ageSections = TopicGrouping.groupRecentByAge(topics: recentItems, liveRuns: appState.liveRuns)
        let hasWithin7d = ageSections.contains(where: { $0.ageBucket == .within7d })

        if activeSpecialSections.isEmpty && ageSections.isEmpty {
            emptyListPlaceholder
        } else {
            ForEach(activeSpecialSections) { section in
                let isCollapsed = isBucketCollapsed(section)
                statusSectionHeader(section: section, isCollapsed: isCollapsed)
                    .padding(.top, section.id == activeSpecialSections.first?.id ? 4 : 12)

                if !isCollapsed {
                    if section.bucket == .pinned {
                        cappedTopicRows(
                            items: section.items,
                            groupKey: "bucket-pinned",
                            limit: Self.defaultPinnedLimit,
                            showProjectPill: true
                        )
                    } else {
                        ForEach(section.items) { topic in
                            sessionRow(topic, showProjectPill: true)
                        }
                    }
                }
            }

            ForEach(ageSections) { ageSection in
                let isFirstTopSection = activeSpecialSections.isEmpty && ageSection.id == ageSections.first?.id
                let isCollapsed = isAgeSectionCollapsed(ageSection, hasWithin7d: hasWithin7d)
                ageSectionHeader(section: ageSection, isCollapsed: isCollapsed)
                    .padding(.top, isFirstTopSection ? 4 : 12)

                if !isCollapsed {
                    cappedTopicRows(
                        items: ageSection.items,
                        groupKey: "age-\(ageSection.ageBucket.rawValue)",
                        limit: Self.defaultRecentGroupLimit,
                        showProjectPill: true
                    )
                }
            }
        }
    }

    private func isBucketCollapsed(_ section: TopicStatusSection) -> Bool {
        if let explicit = bucketToggles[section.bucket] {
            return explicit
        }
        if section.bucket == .failed {
            let hasActive = section.items.contains { $0.id == appState.activeTopicId || $0.id == appState.activeDraftKey }
            return !hasActive && section.items.count > 2
        }
        return false
    }

    private func isAgeSectionCollapsed(_ section: TopicAgeSection, hasWithin7d: Bool) -> Bool {
        if let explicit = ageBucketToggles[section.ageBucket] {
            return explicit
        }
        if section.ageBucket == .within7d {
            return false
        }
        // `7 天前` collapsed by default unless it holds the active topic or `近 7 天` is empty
        if !hasWithin7d {
            return false
        }
        let hasActive = section.items.contains {
            $0.id == appState.activeTopicId || $0.id == appState.activeDraftKey
        }
        return !hasActive
    }

    private func statusSectionHeader(section: TopicStatusSection, isCollapsed: Bool) -> some View {
        Button {
            withAnimation(OCMotion.layout) {
                bucketToggles[section.bucket] = !isCollapsed
            }
            appState.hapticSelectionNonce &+= 1
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(theme.textMuted)
                    .frame(width: 10)
                Text(bucketLabel(section.bucket))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(bucketCaptionColor(section.bucket))
                Spacer()
                Text("\(section.items.count)")
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.textMuted)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 1.5)
                    .background(theme.bgTileInset, in: Capsule())
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func ageSectionHeader(section: TopicAgeSection, isCollapsed: Bool) -> some View {
        Button {
            withAnimation(OCMotion.layout) {
                ageBucketToggles[section.ageBucket] = !isCollapsed
            }
            appState.hapticSelectionNonce &+= 1
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(theme.textMuted)
                    .frame(width: 10)
                Text(section.ageBucket.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.textMuted)
                Spacer()
                Text("\(section.items.count)")
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.textMuted)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 1.5)
                    .background(theme.bgTileInset, in: Capsule())
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func cappedTopicRows(
        items: [TopicItem],
        groupKey: String,
        limit: Int,
        showProjectPill: Bool
    ) -> some View {
        let isExpanded = expandedRowGroups.contains(groupKey)
        let visible: [TopicItem] = {
            if isExpanded || items.count <= limit { return items }
            var head = Array(items.prefix(limit))
            if let activeId = appState.activeTopicId ?? appState.activeDraftKey,
               !head.contains(where: { $0.id == activeId }),
               let activeItem = items.first(where: { $0.id == activeId }) {
                head.insert(activeItem, at: 0)
            }
            return head
        }()
        let hiddenCount = max(0, items.count - visible.count)

        ForEach(visible) { topic in
            sessionRow(topic, showProjectPill: showProjectPill)
        }

        if hiddenCount > 0 {
            Button {
                withAnimation(OCMotion.layout) {
                    expandedRowGroups.insert(groupKey)
                }
                appState.hapticSelectionNonce &+= 1
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text("展开其余 \(hiddenCount) 条")
                        .font(.system(size: 11.5, weight: .medium))
                    Spacer()
                    Text("+\(hiddenCount)")
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(theme.bgTileInset, in: Capsule())
                }
                .foregroundStyle(theme.textMuted)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(theme.bgTile.opacity(0.65), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
            .padding(.bottom, 2)
        } else if isExpanded && items.count > limit {
            Button {
                withAnimation(OCMotion.layout) {
                    expandedRowGroups.remove(groupKey)
                }
                appState.hapticSelectionNonce &+= 1
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text("收起")
                        .font(.system(size: 11.5, weight: .medium))
                    Spacer()
                }
                .foregroundStyle(theme.textMuted)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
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
                let dots = TopicGrouping.activityDots(for: pTopics, liveRuns: appState.liveRuns)
                let isCollapsed = isProjectCollapsed(
                    project,
                    topics: pTopics,
                    dots: dots,
                    totalProjects: appState.projects.count
                )

                projectHeader(project: project, count: pTopics.count, dots: dots, isCollapsed: isCollapsed)
                    .padding(.top, project.id == appState.projects.first?.id ? 6 : 12)

                if !isCollapsed {
                    if pTopics.isEmpty {
                        Text("暂无对话")
                            .font(.system(size: 12.5))
                            .foregroundStyle(theme.textMuted)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 6)
                    } else {
                        cappedTopicRows(
                            items: pTopics,
                            groupKey: "proj-\(project.id)",
                            limit: Self.defaultProjectLimit,
                            showProjectPill: false
                        )
                    }
                }
            }

            let unassigned = effective.filter { appState.project(for: $0) == nil }
            if !unassigned.isEmpty {
                let dots = TopicGrouping.activityDots(for: unassigned, liveRuns: appState.liveRuns)
                let hasActiveUnassigned = unassigned.contains { $0.id == appState.activeTopicId }
                let unassignedCollapsed = unassignedCollapsedOverride
                    ?? (!appState.projects.isEmpty && dots.isEmpty && !hasActiveUnassigned)
                Button {
                    withAnimation(OCMotion.layout) { unassignedCollapsedOverride = !unassignedCollapsed }
                    appState.hapticSelectionNonce &+= 1
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: unassignedCollapsed ? "chevron.right" : "chevron.down")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(theme.textMuted)
                            .frame(width: 10)
                        Image(systemName: "tray")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.textMuted)
                        Text("未归类")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(theme.textMuted)
                        if unassignedCollapsed && !dots.isEmpty {
                            OCActivityDots(dots: dots)
                        }
                        Spacer()
                        Text("\(unassigned.count)")
                            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(theme.textMuted)
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 1.5)
                            .background(theme.bgTileInset, in: Capsule())
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 12)

                if !unassignedCollapsed {
                    cappedTopicRows(
                        items: unassigned,
                        groupKey: "proj-unassigned",
                        limit: Self.defaultProjectLimit,
                        showProjectPill: false
                    )
                }
            }
        }
    }

    private func isProjectCollapsed(
        _ project: ProjectItem,
        topics: [TopicItem],
        dots: ProjectActivityDots,
        totalProjects: Int
    ) -> Bool {
        if let explicit = projectToggles[project.id] {
            return explicit
        }
        if totalProjects <= 1 || !dots.isEmpty {
            return false
        }
        if topics.contains(where: { $0.id == appState.activeTopicId }) {
            return false
        }
        return true
    }

    private func projectHeader(project: ProjectItem, count: Int, dots: ProjectActivityDots, isCollapsed: Bool) -> some View {
        HStack(spacing: 6) {
            Button {
                withAnimation(OCMotion.layout) {
                    projectToggles[project.id] = !isCollapsed
                }
                appState.hapticSelectionNonce &+= 1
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
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                    if isCollapsed && !dots.isEmpty {
                        OCActivityDots(dots: dots)
                    }
                    Spacer(minLength: 4)
                    Text("\(count)")
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(theme.textMuted)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 1.5)
                        .background(theme.bgTileInset, in: Capsule())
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
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("在项目中新建对话")
        }
        .padding(.horizontal, 8)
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

    // MARK: - Drawer Footer (Account + Theme Toggle + Context/Memory)
    private var drawerFooter: some View {
        HStack(spacing: 6) {
            if let user = appState.currentUser {
                Button {
                    appState.isSettingsPresented = true
                } label: {
                    HStack(spacing: 8) {
                        let initial = String(user.displayName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1)).uppercased()
                        Text(initial.isEmpty ? "U" : initial)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(theme.accentPrimary)
                            .frame(width: 26, height: 26)
                            .background(theme.accentSoftBg, in: Circle())
                            .overlay {
                                Circle().strokeBorder(theme.accentPrimary.opacity(0.28), lineWidth: OCMetrics.hairline)
                            }
                        Text(user.email ?? user.displayName)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(theme.textSecondary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 4)
                    .frame(minHeight: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("账号设置")
            }

            Spacer(minLength: 4)

            footerShortcut(
                icon: theme.isDark ? "sun.max" : "moon",
                label: theme.isDark ? "切换浅色外观" : "切换深色外观",
                badge: 0
            ) {
                appState.updateSettings { s in
                    s.appearanceMode = theme.isDark ? .light : .dark
                }
                appState.hapticSelectionNonce &+= 1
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
                    .font(.system(size: 13.5, weight: .medium))
                if badge > 0 {
                    Text("\(badge)")
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                }
            }
            .foregroundStyle(theme.textSecondary)
            .padding(.horizontal, 9)
            .frame(minHeight: 34)
            .ocTile(cornerRadius: 10)
        }
        .buttonStyle(OCTactileButtonStyle(pressedScale: 0.94))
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
            Text("点击上方「新建对话」开始")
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
        case .recent: return "近 7 天"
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
}
