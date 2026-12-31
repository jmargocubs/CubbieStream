import Foundation

/// In-app notification inbox for HayReel on Apple TV.
/// Behavior-first shell: unread feed, category filters, preference toggles, and
/// deep-link actions into Live TV / Sports / Library / Downloads / Requests /
/// Watch Together / Listen. System push delivery lands when provider adapters wire in.

enum HayReelNotificationCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case sports
    case liveTV
    case downloads
    case requests
    case library
    case together
    case listen

    var id: Self { self }

    var title: String {
        switch self {
        case .sports: "Sports"
        case .liveTV: "Live TV"
        case .downloads: "Downloads"
        case .requests: "Requests"
        case .library: "Library"
        case .together: "Together"
        case .listen: "Listen"
        }
    }

    var systemImage: String {
        switch self {
        case .sports: "sportscourt.fill"
        case .liveTV: "tv"
        case .downloads: "arrow.down.circle.fill"
        case .requests: "plus.bubble.fill"
        case .library: "square.stack.fill"
        case .together: "person.3.fill"
        case .listen: "headphones"
        }
    }
}

enum HayReelNotificationAction: String, Codable, Equatable, Sendable {
    case none
    case openSportsEvent
    case playLiveChannel
    /// Jump to Live TV Guide on a channel (programme Remind Me).
    /// `actionValue` is `channelID` or `channelID|programID`.
    case openLiveGuide
    case playLibraryItem
    case openLibraryItem
    case openDownloads
    case openRequest
    case openWatchParty
    case playAudio
    case openAudiobook
    case openPodcastShow
    case openListen
    case openTab
}

struct HayReelNotificationItem: Identifiable, Codable, Equatable, Sendable {
    let id: String
    /// Stable key used to de-dupe synthesised alerts (e.g. download-ready|<itemID>).
    var sourceKey: String
    var category: HayReelNotificationCategory
    var title: String
    var body: String
    var accent: String
    var isRead: Bool
    var createdAt: Date
    var action: HayReelNotificationAction
    /// Payload for the action (event id, channel id, item id, party id, tab raw value, …).
    var actionValue: String?

    var badge: String {
        isRead ? category.title.uppercased() : "NEW"
    }
}

struct HayReelNotificationPreferences: Codable, Equatable, Sendable {
    var sports: Bool
    var liveTV: Bool
    var downloads: Bool
    var requests: Bool
    var library: Bool
    var together: Bool
    var listen: Bool

    static let `default` = HayReelNotificationPreferences(
        sports: true,
        liveTV: true,
        downloads: true,
        requests: true,
        library: true,
        together: true,
        listen: true
    )

    func isEnabled(_ category: HayReelNotificationCategory) -> Bool {
        switch category {
        case .sports: sports
        case .liveTV: liveTV
        case .downloads: downloads
        case .requests: requests
        case .library: library
        case .together: together
        case .listen: listen
        }
    }

    mutating func set(_ category: HayReelNotificationCategory, enabled: Bool) {
        switch category {
        case .sports: sports = enabled
        case .liveTV: liveTV = enabled
        case .downloads: downloads = enabled
        case .requests: requests = enabled
        case .library: library = enabled
        case .together: together = enabled
        case .listen: listen = enabled
        }
    }
}

enum HayReelNotificationStore {
    static let itemsKey = "hayreel.tv.notifications"
    static let preferencesKey = "hayreel.tv.notification.preferences"
    static let maxItems = 60

    static func loadItems(from defaults: UserDefaults = .standard) -> [HayReelNotificationItem] {
        guard let data = defaults.data(forKey: itemsKey) else { return [] }
        return (try? JSONDecoder().decode([HayReelNotificationItem].self, from: data)) ?? []
    }

    static func saveItems(_ items: [HayReelNotificationItem], to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(items) else { return }
        defaults.set(data, forKey: itemsKey)
    }

    static func loadPreferences(from defaults: UserDefaults = .standard) -> HayReelNotificationPreferences {
        guard let data = defaults.data(forKey: preferencesKey),
              let prefs = try? JSONDecoder().decode(HayReelNotificationPreferences.self, from: data)
        else {
            return .default
        }
        return prefs
    }

    static func savePreferences(_ preferences: HayReelNotificationPreferences, to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(preferences) else { return }
        defaults.set(data, forKey: preferencesKey)
    }
}
