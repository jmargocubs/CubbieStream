// Kyro-original Build 111: jmargocubs/Kyro @ 840a9406807043bf81a235b17f054ce6850efd02
// Direct layout/selection port from LiveTVHomeLayout.swift and LiveTVModels.swift.
import Foundation

/// One channel as a Home card. `artworkURL` is program artwork; it stays nil until the guide
/// carries real images, and every card falls back to the channel logo on a brand gradient.
struct Build111LiveTVHomeCard: Identifiable, Equatable, Sendable {
    let channel: IPTVChannel
    var artworkURL: URL? = nil

    var id: String { channel.id }
}

/// The Home rails, derived from the bounded provider-scoped preview (at most 10 recents and
/// 12 favorites). Building this never touches the full catalog.
struct Build111LiveTVHomeSections: Equatable, Sendable {
    static let continueWatchingLimit = 3
    static let featuredLimit = 6

    /// Playable recents first, then playable favorites, without repeats.
    let featured: [Build111LiveTVHomeCard]
    /// The most recent channels.
    let continueWatching: [Build111LiveTVHomeCard]
    /// Older recents. Never repeats a Continue Watching channel.
    let recentlyWatched: [Build111LiveTVHomeCard]
    let lineup: [Build111LiveTVHomeCard]

    static let empty = Build111LiveTVHomeSections(featured: [], continueWatching: [], recentlyWatched: [], lineup: [])

    init(featured: [Build111LiveTVHomeCard], continueWatching: [Build111LiveTVHomeCard],
         recentlyWatched: [Build111LiveTVHomeCard], lineup: [Build111LiveTVHomeCard]) {
        self.featured = featured
        self.continueWatching = continueWatching
        self.recentlyWatched = recentlyWatched
        self.lineup = lineup
    }

    /// `recents` is newest first. History order is kept as-is; the rails only split it.
    init(recents: [IPTVChannel], favorites: [IPTVChannel], isPlayable: (IPTVChannel) -> Bool) {
        let recentRail = Build111LiveTVHomeSelection.recents(from: recents)
        let split = min(Self.continueWatchingLimit, recentRail.count)
        var seen = Set<String>()
        var featured: [Build111LiveTVHomeCard] = []
        for channel in recentRail + favorites where featured.count < Self.featuredLimit {
            guard seen.insert(channel.id).inserted, isPlayable(channel) else { continue }
            featured.append(Build111LiveTVHomeCard(channel: channel))
        }
        self.init(featured: featured,
                  continueWatching: recentRail[..<split].map { Build111LiveTVHomeCard(channel: $0) },
                  recentlyWatched: recentRail[split...].map { Build111LiveTVHomeCard(channel: $0) },
                  lineup: Build111LiveTVHomeSelection.lineup(from: favorites).map { Build111LiveTVHomeCard(channel: $0) })
    }
}

/// A symbol for a provider category name, from simple keywords. This only picks an icon; it
/// does not group or rename categories.
enum Build111LiveTVCategorySymbol {
    static let allChannels = "dot.radiowaves.left.and.right"
    static let fallback = "square.stack.3d.up.fill"

    /// Checked in order, so "Sports News" reads as sports.
    private static let rules: [(keywords: [String], symbol: String)] = [
        (["sport", "football", "soccer", "nfl", "nba", "nhl", "mlb", "golf", "tennis", "racing",
          "boxing", "ufc", "wwe", "espn", "cricket", "rugby"], "sportscourt.fill"),
        (["news"], "newspaper.fill"),
        (["movie", "cinema", "film"], "film.fill"),
        (["kid", "child", "cartoon", "family", "junior"], "figure.and.child.holdinghands"),
        (["music", "radio"], "music.note"),
        (["documentar", "nature", "science", "history", "discovery"], "globe.americas.fill"),
        (["comedy", "entertain", "series", "drama", "reality", "lifestyle"], "theatermasks.fill"),
        (["weather"], "cloud.sun.fill"),
        (["shop"], "bag.fill"),
        (["relig", "faith", "christian", "gospel"], "book.closed.fill"),
        (["food", "cook"], "fork.knife"),
        (["ppv", "pay per view", "event"], "ticket.fill"),
        (["local"], "mappin.and.ellipse"),
    ]

    /// Every symbol this can return.
    static var allSymbols: [String] { rules.map(\.symbol) + [allChannels, fallback] }

    static func symbol(for category: String) -> String {
        let name = category.lowercased()
        return rules.first { rule in rule.keywords.contains { name.contains($0) } }?.symbol ?? fallback
    }
}

enum Build111LiveTVHomeSelection {
    static func hero(from recentlyWatched: [IPTVChannel]) -> IPTVChannel? { recentlyWatched.first }
    static func lineup(from favorites: [IPTVChannel], limit: Int = 12) -> [IPTVChannel] {
        Array(favorites.prefix(max(0, limit)))
    }
    static func recents(from recentlyWatched: [IPTVChannel], limit: Int = 10) -> [IPTVChannel] {
        Array(recentlyWatched.prefix(max(0, limit)))
    }
    static func categories(from categories: [String], limit: Int = 8) -> [String] {
        Array(categories.prefix(max(0, limit)))
    }
}
