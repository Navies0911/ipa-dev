import Foundation

enum TopicAgeBucket: String, Codable, Hashable, Sendable, CaseIterable, Identifiable {
    case within7d
    case older7d

    var id: String { rawValue }

    var title: String {
        switch self {
        case .within7d: return "近 7 天"
        case .older7d: return "7 天前"
        }
    }
}

struct TopicAgeSection: Hashable, Sendable, Identifiable {
    var id: TopicAgeBucket { ageBucket }
    var ageBucket: TopicAgeBucket
    var items: [TopicItem]

    init(ageBucket: TopicAgeBucket, items: [TopicItem]) {
        self.ageBucket = ageBucket
        self.items = items
    }
}

struct TopicStatusSection: Hashable, Sendable, Identifiable {
    var id: TopicStatusBucket { bucket }
    var bucket: TopicStatusBucket
    var items: [TopicItem]

    init(bucket: TopicStatusBucket, items: [TopicItem]) {
        self.bucket = bucket
        self.items = items
    }
}

struct ProjectActivityDots: Hashable, Sendable {
    var hasAttention: Bool
    var hasRunning: Bool
    var hasUnread: Bool
    var hasFailed: Bool

    var isEmpty: Bool { !hasAttention && !hasRunning && !hasUnread && !hasFailed }

    init(
        hasAttention: Bool = false,
        hasRunning: Bool = false,
        hasUnread: Bool = false,
        hasFailed: Bool = false
    ) {
        self.hasAttention = hasAttention
        self.hasRunning = hasRunning
        self.hasUnread = hasUnread
        self.hasFailed = hasFailed
    }
}

enum TopicGrouping {
    /// Rolling 7-day window (7 × 24h) matching Lotus Studio Web's 2-bucket cutoff.
    static let sevenDaysInterval: TimeInterval = 7 * 24 * 60 * 60

    private static let bucketOrder: [TopicStatusBucket] = [
        .attention,
        .running,
        .unread,
        .failed,
        .pinned,
        .recent,
    ]

    static func bucket(for topic: TopicItem, liveRun: LiveRunState?) -> TopicStatusBucket {
        if let run = liveRun {
            if run.status == .waitingForHuman {
                return .attention
            }
            if !run.isSettling && (run.status == .connecting || run.status == .running) {
                return .running
            }
        }
        let roStatus = topic.metadata?.runningOperation?.status
        if topic.status == .waitingForHuman
            || roStatus == "waiting_for_human"
            || roStatus == "waitingForHuman" {
            return .attention
        }
        if topic.status == .running {
            return .running
        }
        if liveRun?.status == .error {
            return .failed
        }
        if topic.status == .unread {
            return .unread
        }
        if topic.status == .failed {
            return .failed
        }
        if topic.favorite {
            return .pinned
        }
        return .recent
    }

    static func groupByStatus(
        topics: [TopicItem],
        liveRuns: [String: LiveRunState]
    ) -> [TopicStatusSection] {
        // Index live runs by topicId as well as runKey so resolved runs match topics reliably
        var runByTopicId: [String: LiveRunState] = [:]
        for (key, run) in liveRuns {
            runByTopicId[key] = run
            if !run.topicId.isEmpty {
                runByTopicId[run.topicId] = run
            }
        }

        var bucketItems: [TopicStatusBucket: [(TopicItem, TimeInterval)]] = [:]
        var seenIds = Set<String>()

        for topic in topics {
            guard !topic.id.isEmpty, seenIds.insert(topic.id).inserted else { continue }
            let run = runByTopicId[topic.id]
            let resolvedBucket = bucket(for: topic, liveRun: run)
            let ts = bestTimestamp(topic: topic, run: run)
            bucketItems[resolvedBucket, default: []].append((topic, ts))
        }

        // Include pending draft-* runs (and any active live run whose topic hasn't synced yet)
        for run in liveRuns.values {
            let resolvedKey = run.topicId.isEmpty ? run.runKey : run.topicId
            if seenIds.contains(resolvedKey) || seenIds.contains(run.runKey) {
                continue
            }
            if run.status == .completed || run.status == .interrupted {
                continue
            }
            seenIds.insert(resolvedKey)
            seenIds.insert(run.runKey)

            let syntheticStatus: ChatTopicStatus
            switch run.status {
            case .waitingForHuman: syntheticStatus = .waitingForHuman
            case .connecting, .running: syntheticStatus = .running
            case .error: syntheticStatus = .failed
            case .completed: syntheticStatus = .completed
            case .interrupted: syntheticStatus = .active
            }

            let title: String
            if let placeholder = run.placeholderTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
               !placeholder.isEmpty {
                title = placeholder
            } else {
                title = TopicNaming.placeholderTitle(from: run.promptPreview, maxLength: 28)
            }

            let metadata: TopicMetadata?
            if !run.operationId.isEmpty || run.deviceId != nil {
                metadata = TopicMetadata(
                    runningOperation: run.operationId.isEmpty ? nil : RunningOperationMeta(
                        operationId: run.operationId,
                        status: run.status.rawValue,
                        assistantMessageId: run.assistantMessageId
                    ),
                    deviceId: run.deviceId
                )
            } else {
                metadata = nil
            }

            let syntheticTopic = TopicItem(
                id: run.runKey,
                title: title,
                agentId: run.agentId,
                projectId: run.projectId,
                favorite: false,
                status: syntheticStatus,
                model: run.model,
                createdAt: run.startedAt,
                updatedAt: run.startedAt,
                metadata: metadata
            )
            let resolvedBucket = bucket(for: syntheticTopic, liveRun: run)
            bucketItems[resolvedBucket, default: []].append((syntheticTopic, run.startedAt.timeIntervalSince1970))
        }

        return bucketOrder.compactMap { bucket in
            guard let pairs = bucketItems[bucket], !pairs.isEmpty else { return nil }
            let sorted = pairs
                .sorted { lhs, rhs in
                    if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
                    return lhs.0.id < rhs.0.id
                }
                .map(\.0)
            return TopicStatusSection(bucket: bucket, items: sorted)
        }
    }

    static func ageBucket(
        for topic: TopicItem,
        liveRun: LiveRunState? = nil,
        now: Date = Date()
    ) -> TopicAgeBucket {
        let ts = bestTimestamp(topic: topic, run: liveRun)
        let cutoff = now.timeIntervalSince1970 - sevenDaysInterval
        return ts >= cutoff ? .within7d : .older7d
    }

    /// Splits recent history into ONLY two flat buckets matching Lotus Studio Web:
    /// `近 7 天` (`within7d`, updated within rolling 7×24h) and `7 天前` (`older7d`).
    static func groupRecentByAge(
        topics: [TopicItem],
        liveRuns: [String: LiveRunState] = [:],
        now: Date = Date()
    ) -> [TopicAgeSection] {
        var runByTopicId: [String: LiveRunState] = [:]
        for (key, run) in liveRuns {
            runByTopicId[key] = run
            if !run.topicId.isEmpty {
                runByTopicId[run.topicId] = run
            }
        }

        let cutoff = now.timeIntervalSince1970 - sevenDaysInterval
        var within: [(TopicItem, TimeInterval)] = []
        var older: [(TopicItem, TimeInterval)] = []
        var seenIds = Set<String>()

        for topic in topics {
            guard !topic.id.isEmpty, seenIds.insert(topic.id).inserted else { continue }
            let ts = bestTimestamp(topic: topic, run: runByTopicId[topic.id])
            if ts >= cutoff {
                within.append((topic, ts))
            } else {
                older.append((topic, ts))
            }
        }

        let sortPairs: ([(TopicItem, TimeInterval)]) -> [TopicItem] = { pairs in
            pairs
                .sorted { lhs, rhs in
                    if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
                    return lhs.0.id < rhs.0.id
                }
                .map(\.0)
        }

        var sections: [TopicAgeSection] = []
        if !within.isEmpty {
            sections.append(TopicAgeSection(ageBucket: .within7d, items: sortPairs(within)))
        }
        if !older.isEmpty {
            sections.append(TopicAgeSection(ageBucket: .older7d, items: sortPairs(older)))
        }
        return sections
    }

    static func activityDots(
        for topics: [TopicItem],
        liveRuns: [String: LiveRunState]
    ) -> ProjectActivityDots {
        var runByTopicId: [String: LiveRunState] = [:]
        for (key, run) in liveRuns {
            runByTopicId[key] = run
            if !run.topicId.isEmpty {
                runByTopicId[run.topicId] = run
            }
        }

        var dots = ProjectActivityDots()
        for topic in topics {
            switch bucket(for: topic, liveRun: runByTopicId[topic.id]) {
            case .attention: dots.hasAttention = true
            case .running: dots.hasRunning = true
            case .unread: dots.hasUnread = true
            case .failed: dots.hasFailed = true
            case .pinned, .recent: break
            }
        }
        return dots
    }

    /// Safely merge `topic.getTopics` and `topic.recentTopics` without letting empty metadata
    /// hide `runningOperation` or nil `agentId` overwrite a valid id, while preserving
    /// recently renamed/generated titles during concurrent refreshes.
    static func mergeTopicLists(
        agentTopics: [TopicItem],
        recentTopics: [TopicItem],
        fallbackAgentId: String? = nil,
        protectedTitles: [String: (title: String, expiresAt: Date)] = [:],
        now: Date = Date()
    ) -> [TopicItem] {
        var map: [String: TopicItem] = [:]
        for var topic in agentTopics {
            if topic.agentId == nil || topic.agentId?.isEmpty == true {
                topic.agentId = fallbackAgentId
            }
            map[topic.id] = topic
        }

        for topic in recentTopics {
            guard let prev = map[topic.id] else {
                var inserted = topic
                if inserted.agentId == nil || inserted.agentId?.isEmpty == true {
                    inserted.agentId = fallbackAgentId
                }
                map[topic.id] = inserted
                continue
            }

            let mergedMeta: TopicMetadata?
            if prev.metadata != nil || topic.metadata != nil {
                mergedMeta = TopicMetadata(
                    runningOperation: prev.metadata?.runningOperation ?? topic.metadata?.runningOperation,
                    lastSettledOperationId: prev.metadata?.lastSettledOperationId ?? topic.metadata?.lastSettledOperationId,
                    deviceId: prev.metadata?.deviceId ?? topic.metadata?.deviceId,
                    boundDeviceId: prev.metadata?.boundDeviceId ?? topic.metadata?.boundDeviceId
                )
            } else {
                mergedMeta = nil
            }

            var merged = topic
            merged.title = (topic.title?.isEmpty == false ? topic.title : prev.title)
            merged.agentId = (topic.agentId?.isEmpty == false ? topic.agentId : prev.agentId) ?? fallbackAgentId
            merged.sessionId = prev.sessionId ?? topic.sessionId
            merged.projectId = prev.projectId ?? topic.projectId
            merged.projectWorkingDirectoryId = prev.projectWorkingDirectoryId ?? topic.projectWorkingDirectoryId
            merged.model = (prev.model?.isEmpty == false ? prev.model : topic.model)
            merged.provider = (prev.provider?.isEmpty == false ? prev.provider : topic.provider)
            merged.status = prev.status ?? topic.status
            merged.favorite = prev.favorite || topic.favorite
            merged.totalTokens = prev.totalTokens ?? topic.totalTokens
            merged.totalCost = prev.totalCost ?? topic.totalCost
            merged.createdAt = prev.createdAt ?? topic.createdAt
            merged.updatedAt = maxDate(prev.updatedAt, topic.updatedAt)
            merged.metadata = mergedMeta
            map[topic.id] = merged
        }

        let mergedList = map.values.map { topic -> TopicItem in
            var copy = topic
            if let guarded = protectedTitles[topic.id], guarded.expiresAt > now {
                copy.title = guarded.title
            }
            return copy
        }

        return mergedList.sorted { lhs, rhs in
            let lts = (lhs.updatedAt ?? lhs.createdAt)?.timeIntervalSince1970 ?? 0
            let rts = (rhs.updatedAt ?? rhs.createdAt)?.timeIntervalSince1970 ?? 0
            if lts != rts { return lts > rts }
            return lhs.id < rhs.id
        }
    }

    private static func bestTimestamp(topic: TopicItem, run: LiveRunState?) -> TimeInterval {
        var best: TimeInterval = 0
        if let runTs = run?.startedAt.timeIntervalSince1970, runTs > best {
            best = runTs
        }
        if let updTs = topic.updatedAt?.timeIntervalSince1970, updTs > best {
            best = updTs
        }
        if let creTs = topic.createdAt?.timeIntervalSince1970, creTs > best {
            best = creTs
        }
        return best
    }

    private static func maxDate(_ a: Date?, _ b: Date?) -> Date? {
        switch (a, b) {
        case (nil, nil): return nil
        case (let d?, nil): return d
        case (nil, let d?): return d
        case (let da?, let db?): return da >= db ? da : db
        }
    }
}
