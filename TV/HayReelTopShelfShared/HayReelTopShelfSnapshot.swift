import Foundation

/// Shared Top Shelf contract between the HayReel tvOS app and its TV Services extension.
/// Persisted via the App Group so the extension can read shelves the app publishes.
struct HayReelTopShelfSnapshot: Codable, Equatable, Sendable {
    var updatedAt: Date
    var sections: [Section]

    struct Section: Codable, Equatable, Identifiable, Sendable {
        var id: String
        var title: String
        var items: [Item]
    }

    struct Item: Codable, Equatable, Identifiable, Sendable {
        var id: String
        var title: String
        var subtitle: String?
        var badge: String?
        var imageShape: ImageShape
        var deepLink: String
    }

    enum ImageShape: String, Codable, Sendable {
        case poster
        case landscape
    }

    var isEmpty: Bool {
        sections.allSatisfy(\.items.isEmpty)
    }

    /// Shown by the extension when the app has not published a snapshot yet.
    static func previewFallback(now: Date = .now) -> HayReelTopShelfSnapshot {
        HayReelTopShelfSnapshot(
            updatedAt: now,
            sections: [
                Section(
                    id: "continue",
                    title: "Continue Watching",
                    items: [
                        Item(
                            id: "fallback-movie",
                            title: "Open HayReel",
                            subtitle: "Browse your library",
                            badge: nil,
                            imageShape: .poster,
                            deepLink: HayReelDeepLink.tab(.library).absoluteString
                        )
                    ]
                ),
                Section(
                    id: "live",
                    title: "Live TV",
                    items: [
                        Item(
                            id: "fallback-live",
                            title: "Live TV Guide",
                            subtitle: "Channels and EPG",
                            badge: "LIVE",
                            imageShape: .landscape,
                            deepLink: HayReelDeepLink.tab(.liveTV).absoluteString
                        )
                    ]
                ),
                Section(
                    id: "sports",
                    title: "Sports",
                    items: [
                        Item(
                            id: "fallback-sports",
                            title: "Sports Hub",
                            subtitle: "Scores and schedules",
                            badge: nil,
                            imageShape: .landscape,
                            deepLink: HayReelDeepLink.tab(.sports).absoluteString
                        )
                    ]
                )
            ]
        )
    }
}

enum HayReelDeepLinkTab: String, Codable, Sendable {
    case home, liveTV, sports, library, downloads, settings
}

/// `hayreel://` URLs for Top Shelf and future remote deep links.
enum HayReelDeepLink {
    static let scheme = "hayreel"

    static func tab(_ tab: HayReelDeepLinkTab) -> URL {
        URL(string: "\(scheme)://tab/\(tab.rawValue)")!
    }

    static func playLibrary(itemID: String) -> URL {
        URL(string: "\(scheme)://play/library/\(itemID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? itemID)")!
    }

    static func playLive(channelID: String) -> URL {
        URL(string: "\(scheme)://play/live/\(channelID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? channelID)")!
    }

    static func playSports(eventID: String, channelID: String) -> URL {
        let event = eventID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? eventID
        let channel = channelID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? channelID
        return URL(string: "\(scheme)://play/sports/\(event)/\(channel)")!
    }

    static func openSports(eventID: String) -> URL {
        let event = eventID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? eventID
        return URL(string: "\(scheme)://open/sports/\(event)")!
    }

    static func openLibrary(itemID: String) -> URL {
        let id = itemID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? itemID
        return URL(string: "\(scheme)://open/library/\(id)")!
    }

    enum Destination: Equatable, Sendable {
        case tab(HayReelDeepLinkTab)
        case playLibrary(itemID: String)
        case playLive(channelID: String)
        case playSports(eventID: String, channelID: String)
        case openSports(eventID: String)
        case openLibrary(itemID: String)
    }

    static func parse(_ url: URL) -> Destination? {
        guard url.scheme?.lowercased() == scheme else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        let host = url.host?.lowercased() ?? ""

        switch host {
        case "tab":
            guard let raw = parts.first, let tab = HayReelDeepLinkTab(rawValue: raw) else { return nil }
            return .tab(tab)
        case "play":
            guard let kind = parts.first else { return nil }
            switch kind {
            case "library":
                guard parts.count >= 2 else { return nil }
                return .playLibrary(itemID: parts[1].removingPercentEncoding ?? parts[1])
            case "live":
                guard parts.count >= 2 else { return nil }
                return .playLive(channelID: parts[1].removingPercentEncoding ?? parts[1])
            case "sports":
                guard parts.count >= 3 else { return nil }
                return .playSports(
                    eventID: parts[1].removingPercentEncoding ?? parts[1],
                    channelID: parts[2].removingPercentEncoding ?? parts[2]
                )
            default:
                return nil
            }
        case "open":
            guard let kind = parts.first, parts.count >= 2 else { return nil }
            let value = parts[1].removingPercentEncoding ?? parts[1]
            switch kind {
            case "sports": return .openSports(eventID: value)
            case "library": return .openLibrary(itemID: value)
            default: return nil
            }
        default:
            return nil
        }
    }
}

enum HayReelTopShelfStore {
    static let appGroupID = "group.com.cubbiestream.hayreel"
    static let snapshotKey = "hayreel.topshelf.snapshot"

    private static var suite: UserDefaults? {
        UserDefaults(suiteName: appGroupID)
    }

    static func load() -> HayReelTopShelfSnapshot? {
        guard let data = suite?.data(forKey: snapshotKey) else { return nil }
        return try? JSONDecoder().decode(HayReelTopShelfSnapshot.self, from: data)
    }

    @discardableResult
    static func save(_ snapshot: HayReelTopShelfSnapshot) -> Bool {
        guard let data = try? JSONEncoder().encode(snapshot) else { return false }
        guard let suite else { return false }
        suite.set(data, forKey: snapshotKey)
        return true
    }

    /// In-app preview when the App Group suite is unavailable (unsigned local builds).
    static func loadOrEmpty() -> HayReelTopShelfSnapshot {
        load() ?? HayReelTopShelfSnapshot(updatedAt: .distantPast, sections: [])
    }
}
