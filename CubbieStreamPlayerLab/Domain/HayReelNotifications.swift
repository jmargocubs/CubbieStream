import Foundation

/// Local notification preferences and planning for HayReel.
/// Behavior/API only — sports start reminders, download outcomes, request updates,
/// and favorite Live TV program starts. No Silo or fork code.

enum HayReelNotificationCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case sports
    case downloads
    case requests
    case liveTV

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sports: "Sports"
        case .downloads: "Downloads"
        case .requests: "Requests"
        case .liveTV: "Live TV"
        }
    }

    var detail: String {
        switch self {
        case .sports: "Favorite-team game reminders"
        case .downloads: "Ready and failed downloads"
        case .requests: "Approved and available titles"
        case .liveTV: "Favorite channel program starts"
        }
    }

    var systemImage: String {
        switch self {
        case .sports: "sportscourt.fill"
        case .downloads: "arrow.down.circle.fill"
        case .requests: "plus.circle.fill"
        case .liveTV: "dot.radiowaves.left.and.right"
        }
    }

    var idPrefix: String { "hayreel.notif.\(rawValue)." }
}

enum HayReelNotificationLeadMinutes: Int, Codable, CaseIterable, Identifiable, Sendable {
    case five = 5
    case fifteen = 15
    case thirty = 30
    case sixty = 60

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .five: "5 min"
        case .fifteen: "15 min"
        case .thirty: "30 min"
        case .sixty: "1 hour"
        }
    }

    var timeInterval: TimeInterval { TimeInterval(rawValue * 60) }
}

enum HayReelNotificationAuthStatus: String, Codable, Sendable {
    case notDetermined
    case denied
    case authorized
    case provisional
    case ephemeral

    var title: String {
        switch self {
        case .notDetermined: "Not asked"
        case .denied: "Denied"
        case .authorized: "Allowed"
        case .provisional: "Provisional"
        case .ephemeral: "Ephemeral"
        }
    }

    var canDeliver: Bool {
        switch self {
        case .authorized, .provisional, .ephemeral: true
        case .notDetermined, .denied: false
        }
    }
}

struct HayReelNotificationPreferences: Codable, Equatable, Sendable {
    var isEnabled: Bool
    var sportsEnabled: Bool
    var downloadsEnabled: Bool
    var requestsEnabled: Bool
    var liveTVEnabled: Bool
    var sportsLead: HayReelNotificationLeadMinutes
    var liveTVLead: HayReelNotificationLeadMinutes

    static let `default` = HayReelNotificationPreferences(
        isEnabled: false,
        sportsEnabled: true,
        downloadsEnabled: true,
        requestsEnabled: true,
        liveTVEnabled: true,
        sportsLead: .fifteen,
        liveTVLead: .five
    )

    func isCategoryEnabled(_ category: HayReelNotificationCategory) -> Bool {
        guard isEnabled else { return false }
        switch category {
        case .sports: return sportsEnabled
        case .downloads: return downloadsEnabled
        case .requests: return requestsEnabled
        case .liveTV: return liveTVEnabled
        }
    }
}

struct HayReelPlannedNotification: Identifiable, Codable, Equatable, Sendable {
    var id: String
    var category: HayReelNotificationCategory
    var title: String
    var body: String
    /// Absolute fire date for deferred alerts. Immediate alerts use `nil`.
    var fireDate: Date?
    var threadID: String?
    var userInfo: [String: String]

    var isImmediate: Bool { fireDate == nil }
}

struct HayReelNotificationInboxItem: Identifiable, Codable, Equatable, Sendable {
    var id: String
    var category: HayReelNotificationCategory
    var title: String
    var body: String
    var createdAt: Date
    var kind: Kind

    enum Kind: String, Codable, Sendable {
        case scheduled
        case delivered
        case cancelled
    }
}

/// Lightweight sports input so Domain planning stays free of SportsHub types.
struct HayReelSportsReminderCandidate: Equatable, Sendable {
    var id: String
    var title: String
    var leagueLabel: String
    var start: Date
    var isScheduled: Bool
    var involvesFavoriteTeam: Bool
}

/// Lightweight Live TV input for favorite-channel program reminders.
struct HayReelLiveTVReminderCandidate: Equatable, Sendable {
    var channelID: String
    var channelName: String
    var programID: String
    var programTitle: String
    var start: Date
    var end: Date
}

enum HayReelNotificationPresentation {
    static let preferencesKey = "hayreel.ios.notifications.preferences"
    static let inboxKey = "hayreel.ios.notifications.inbox"
    static let maxInboxItems = 40
    static let maxScheduledSports = 24
    static let maxScheduledLiveTV = 24
    /// Skip games that start sooner than this; the user is already watching or too late.
    static let minimumLeadSlack: TimeInterval = 45

    static func settingsLabel(
        prefs: HayReelNotificationPreferences,
        auth: HayReelNotificationAuthStatus
    ) -> String {
        guard prefs.isEnabled else { return "Notifications" }
        if !auth.canDeliver {
            return "Notifications (on · \(auth.title.lowercased()))"
        }
        let enabled = HayReelNotificationCategory.allCases.filter { prefs.isCategoryEnabled($0) }
        if enabled.isEmpty { return "Notifications (on · none)" }
        if enabled.count == HayReelNotificationCategory.allCases.count {
            return "Notifications (on · all)"
        }
        return "Notifications (on · \(enabled.count))"
    }

    static func loadPreferences(from defaults: UserDefaults) -> HayReelNotificationPreferences {
        guard let data = defaults.data(forKey: preferencesKey),
              let decoded = try? JSONDecoder().decode(HayReelNotificationPreferences.self, from: data)
        else { return .default }
        return decoded
    }

    static func savePreferences(_ prefs: HayReelNotificationPreferences, to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(prefs) else { return }
        defaults.set(data, forKey: preferencesKey)
    }

    static func loadInbox(from defaults: UserDefaults) -> [HayReelNotificationInboxItem] {
        guard let data = defaults.data(forKey: inboxKey),
              let decoded = try? JSONDecoder().decode([HayReelNotificationInboxItem].self, from: data)
        else { return [] }
        return decoded
    }

    static func saveInbox(_ items: [HayReelNotificationInboxItem], to defaults: UserDefaults) {
        let trimmed = Array(items.prefix(maxInboxItems))
        guard let data = try? JSONEncoder().encode(trimmed) else { return }
        defaults.set(data, forKey: inboxKey)
    }

    static func prependInbox(
        _ item: HayReelNotificationInboxItem,
        into items: inout [HayReelNotificationInboxItem]
    ) {
        items.removeAll { $0.id == item.id }
        items.insert(item, at: 0)
        if items.count > maxInboxItems {
            items = Array(items.prefix(maxInboxItems))
        }
    }

    // MARK: - Planning

    static func planSportsReminders(
        candidates: [HayReelSportsReminderCandidate],
        preferences: HayReelNotificationPreferences,
        now: Date = .now
    ) -> [HayReelPlannedNotification] {
        guard preferences.isCategoryEnabled(.sports) else { return [] }
        let lead = preferences.sportsLead.timeInterval
        let planned = candidates
            .filter { $0.isScheduled && $0.involvesFavoriteTeam }
            .compactMap { game -> HayReelPlannedNotification? in
                let fire = game.start.addingTimeInterval(-lead)
                guard fire > now.addingTimeInterval(minimumLeadSlack) else { return nil }
                return HayReelPlannedNotification(
                    id: HayReelNotificationCategory.sports.idPrefix + game.id,
                    category: .sports,
                    title: "\(game.leagueLabel) starting soon",
                    body: "\(game.title) begins in \(preferences.sportsLead.title).",
                    fireDate: fire,
                    threadID: "sports.\(game.leagueLabel)",
                    userInfo: [
                        "category": HayReelNotificationCategory.sports.rawValue,
                        "gameID": game.id,
                    ]
                )
            }
            .sorted { ($0.fireDate ?? .distantFuture) < ($1.fireDate ?? .distantFuture) }
        return Array(planned.prefix(maxScheduledSports))
    }

    static func planLiveTVReminders(
        candidates: [HayReelLiveTVReminderCandidate],
        preferences: HayReelNotificationPreferences,
        now: Date = .now
    ) -> [HayReelPlannedNotification] {
        guard preferences.isCategoryEnabled(.liveTV) else { return [] }
        let lead = preferences.liveTVLead.timeInterval
        let planned = candidates.compactMap { program -> HayReelPlannedNotification? in
            guard program.end > now else { return nil }
            let fire = program.start.addingTimeInterval(-lead)
            guard fire > now.addingTimeInterval(minimumLeadSlack) else { return nil }
            return HayReelPlannedNotification(
                id: HayReelNotificationCategory.liveTV.idPrefix + program.programID,
                category: .liveTV,
                title: program.channelName,
                body: "\(program.programTitle) starts in \(preferences.liveTVLead.title).",
                fireDate: fire,
                threadID: "livetv.\(program.channelID)",
                userInfo: [
                    "category": HayReelNotificationCategory.liveTV.rawValue,
                    "channelID": program.channelID,
                    "programID": program.programID,
                ]
            )
        }
        .sorted { ($0.fireDate ?? .distantFuture) < ($1.fireDate ?? .distantFuture) }
        return Array(planned.prefix(maxScheduledLiveTV))
    }

    static func downloadReadyNotification(title: String, mediaID: String) -> HayReelPlannedNotification {
        HayReelPlannedNotification(
            id: HayReelNotificationCategory.downloads.idPrefix + "ready.\(mediaID).\(Int(Date().timeIntervalSince1970))",
            category: .downloads,
            title: "Download ready",
            body: "“\(title)” is ready to watch offline.",
            fireDate: nil,
            threadID: "downloads",
            userInfo: [
                "category": HayReelNotificationCategory.downloads.rawValue,
                "mediaID": mediaID,
                "outcome": "ready",
            ]
        )
    }

    static func downloadFailedNotification(
        title: String,
        mediaID: String,
        message: String
    ) -> HayReelPlannedNotification {
        HayReelPlannedNotification(
            id: HayReelNotificationCategory.downloads.idPrefix + "failed.\(mediaID).\(Int(Date().timeIntervalSince1970))",
            category: .downloads,
            title: "Download failed",
            body: "“\(title)” — \(truncate(message, limit: 120))",
            fireDate: nil,
            threadID: "downloads",
            userInfo: [
                "category": HayReelNotificationCategory.downloads.rawValue,
                "mediaID": mediaID,
                "outcome": "failed",
            ]
        )
    }

    static func requestStatusNotification(
        title: String,
        requestID: String,
        statusTitle: String
    ) -> HayReelPlannedNotification {
        HayReelPlannedNotification(
            id: HayReelNotificationCategory.requests.idPrefix + "\(requestID).\(statusTitle.lowercased())",
            category: .requests,
            title: "Request \(statusTitle.lowercased())",
            body: "“\(title)” is now \(statusTitle.lowercased()).",
            fireDate: nil,
            threadID: "requests",
            userInfo: [
                "category": HayReelNotificationCategory.requests.rawValue,
                "requestID": requestID,
                "status": statusTitle,
            ]
        )
    }

    static func inboxItem(
        from planned: HayReelPlannedNotification,
        kind: HayReelNotificationInboxItem.Kind,
        at date: Date = .now
    ) -> HayReelNotificationInboxItem {
        HayReelNotificationInboxItem(
            id: "\(planned.id).\(kind.rawValue).\(Int(date.timeIntervalSince1970))",
            category: planned.category,
            title: planned.title,
            body: planned.body,
            createdAt: date,
            kind: kind
        )
    }

    private static func truncate(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        let end = text.index(text.startIndex, offsetBy: limit)
        return String(text[..<end]).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }
}
