import CoreGraphics
import Foundation

enum ThemePreset: String, Codable, Hashable, Sendable, CaseIterable {
    case porcelain, studio
}

enum AppearanceMode: String, Codable, Hashable, Sendable, CaseIterable {
    case system, light, dark
}

enum CodeFontScale: String, Codable, Hashable, Sendable, CaseIterable {
    case compact, standard, large

    var pointSize: CGFloat {
        switch self {
        case .compact: return 12
        case .standard: return 13.5
        case .large: return 15
        }
    }
}

struct AppSettings: Codable, Hashable, Sendable {
    var themePreset: ThemePreset
    var appearanceMode: AppearanceMode
    var codeFontScale: CodeFontScale
    var hapticsEnabled: Bool
    var defaultGroupMode: SidebarGroupMode
    var autoNameTopics: Bool
    var autoToolsEnabled: Bool
    var notifyOnCompletion: Bool
    var keepAwakeInTerminal: Bool
    var pinnedToolIds: [String]
    var manuallyRenamedTopicIds: [String]
    var preferredModelId: String?
    var preferredProviderId: String?
    var fastModelOverrideId: String?
    var fastProviderOverrideId: String?
    var reasoningEffortByModel: [String: String]

    init(
        themePreset: ThemePreset = .porcelain,
        appearanceMode: AppearanceMode = .system,
        codeFontScale: CodeFontScale = .standard,
        hapticsEnabled: Bool = true,
        defaultGroupMode: SidebarGroupMode = .status,
        autoNameTopics: Bool = true,
        autoToolsEnabled: Bool = true,
        notifyOnCompletion: Bool = true,
        keepAwakeInTerminal: Bool = true,
        pinnedToolIds: [String] = [],
        manuallyRenamedTopicIds: [String] = [],
        preferredModelId: String? = nil,
        preferredProviderId: String? = nil,
        fastModelOverrideId: String? = nil,
        fastProviderOverrideId: String? = nil,
        reasoningEffortByModel: [String: String] = [:]
    ) {
        self.themePreset = themePreset
        self.appearanceMode = appearanceMode
        self.codeFontScale = codeFontScale
        self.hapticsEnabled = hapticsEnabled
        self.defaultGroupMode = defaultGroupMode
        self.autoNameTopics = autoNameTopics
        self.autoToolsEnabled = autoToolsEnabled
        self.notifyOnCompletion = notifyOnCompletion
        self.keepAwakeInTerminal = keepAwakeInTerminal
        self.pinnedToolIds = pinnedToolIds
        self.manuallyRenamedTopicIds = manuallyRenamedTopicIds
        self.preferredModelId = preferredModelId
        self.preferredProviderId = preferredProviderId
        self.fastModelOverrideId = fastModelOverrideId
        self.fastProviderOverrideId = fastProviderOverrideId
        self.reasoningEffortByModel = reasoningEffortByModel
    }

    private enum CodingKeys: String, CodingKey {
        case themePreset, appearanceMode, codeFontScale
        case hapticsEnabled, defaultGroupMode
        case autoNameTopics, autoToolsEnabled
        case notifyOnCompletion, keepAwakeInTerminal
        case pinnedToolIds, manuallyRenamedTopicIds
        case preferredModelId, preferredProviderId
        case fastModelOverrideId, fastProviderOverrideId, reasoningEffortByModel
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.themePreset = (try? container.decodeIfPresent(ThemePreset.self, forKey: .themePreset)) ?? .porcelain
        self.appearanceMode = (try? container.decodeIfPresent(AppearanceMode.self, forKey: .appearanceMode)) ?? .system
        self.codeFontScale = (try? container.decodeIfPresent(CodeFontScale.self, forKey: .codeFontScale)) ?? .standard
        self.hapticsEnabled = (try? container.decodeIfPresent(Bool.self, forKey: .hapticsEnabled)) ?? true
        self.defaultGroupMode = (try? container.decodeIfPresent(SidebarGroupMode.self, forKey: .defaultGroupMode)) ?? .status
        self.autoNameTopics = (try? container.decodeIfPresent(Bool.self, forKey: .autoNameTopics)) ?? true
        self.autoToolsEnabled = (try? container.decodeIfPresent(Bool.self, forKey: .autoToolsEnabled)) ?? true
        self.notifyOnCompletion = (try? container.decodeIfPresent(Bool.self, forKey: .notifyOnCompletion)) ?? true
        self.keepAwakeInTerminal = (try? container.decodeIfPresent(Bool.self, forKey: .keepAwakeInTerminal)) ?? true
        self.pinnedToolIds = (try? container.decodeIfPresent([String].self, forKey: .pinnedToolIds)) ?? []
        self.manuallyRenamedTopicIds = (try? container.decodeIfPresent([String].self, forKey: .manuallyRenamedTopicIds)) ?? []
        self.preferredModelId = try? container.decodeIfPresent(String.self, forKey: .preferredModelId)
        self.preferredProviderId = try? container.decodeIfPresent(String.self, forKey: .preferredProviderId)
        self.fastModelOverrideId = try? container.decodeIfPresent(String.self, forKey: .fastModelOverrideId)
        self.fastProviderOverrideId = try? container.decodeIfPresent(String.self, forKey: .fastProviderOverrideId)
        self.reasoningEffortByModel = (try? container.decodeIfPresent([String: String].self, forKey: .reasoningEffortByModel)) ?? [:]
    }

    private static let storageKey = "io.github.navies0911.lobechamber.settings.v1"
    private static let maxRenamedTopicIds = 500

    static func load() -> AppSettings {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return decoded
    }

    func save() {
        var copy = self
        if copy.manuallyRenamedTopicIds.count > Self.maxRenamedTopicIds {
            copy.manuallyRenamedTopicIds = Array(copy.manuallyRenamedTopicIds.suffix(Self.maxRenamedTopicIds))
        }
        if let data = try? JSONEncoder().encode(copy) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}
