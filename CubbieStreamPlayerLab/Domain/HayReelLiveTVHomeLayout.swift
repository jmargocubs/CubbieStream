import Foundation

/// One Live TV channel prepared for a Home rail. `artworkURL` is programme art when the
/// guide has it; otherwise the card falls back to the channel logo.
struct HayReelLiveTVHomeCard: Identifiable, Equatable, Sendable {
    let channel: IPTVChannel
    var artworkURL: URL? = nil

    var id: String { channel.id }
}

/// Home rails built from a bounded recent list and the favorite lineup.
/// Continue Watching is a prefix of history and is not filtered by playability.
struct HayReelLiveTVHomeSections: Equatable, Sendable {
    static let continueWatchingLimit = 3
    static let featuredLimit = 6

    let featured: [HayReelLiveTVHomeCard]
    let continueWatching: [HayReelLiveTVHomeCard]
    let recentlyWatched: [HayReelLiveTVHomeCard]
    let lineup: [HayReelLiveTVHomeCard]

    static let empty = HayReelLiveTVHomeSections(featured: [], continueWatching: [], recentlyWatched: [], lineup: [])

    init(featured: [HayReelLiveTVHomeCard], continueWatching: [HayReelLiveTVHomeCard],
         recentlyWatched: [HayReelLiveTVHomeCard], lineup: [HayReelLiveTVHomeCard]) {
        self.featured = featured
        self.continueWatching = continueWatching
        self.recentlyWatched = recentlyWatched
        self.lineup = lineup
    }

    /// `recents` is newest first. The recent rail is capped, then split; favorites only fill the lineup and featured gaps.
    init(recents: [IPTVChannel], favorites: [IPTVChannel], isPlayable: (IPTVChannel) -> Bool) {
        let recentRail = HayReelLiveTVHomeSelection.recents(from: recents)
        let split = min(Self.continueWatchingLimit, recentRail.count)
        var taken = Set<String>()
        var featured: [HayReelLiveTVHomeCard] = []
        featured.reserveCapacity(Self.featuredLimit)
        for channel in recentRail + favorites {
            guard featured.count < Self.featuredLimit else { break }
            // First sight of an id consumes it, so an unplayable copy blocks a later duplicate.
            guard taken.insert(channel.id).inserted, isPlayable(channel) else { continue }
            featured.append(HayReelLiveTVHomeCard(channel: channel))
        }
        self.init(featured: featured,
                  continueWatching: recentRail.prefix(split).map { HayReelLiveTVHomeCard(channel: $0) },
                  recentlyWatched: recentRail.dropFirst(split).map { HayReelLiveTVHomeCard(channel: $0) },
                  lineup: HayReelLiveTVHomeSelection.lineup(from: favorites).map { HayReelLiveTVHomeCard(channel: $0) })
    }
}

/// Bounds for the Home hero, lineup, recent rail, and category chips.
enum HayReelLiveTVHomeSelection {
    static func hero(from channels: [IPTVChannel]) -> IPTVChannel? {
        channels.first
    }

    static func lineup(from favorites: [IPTVChannel], limit: Int = 12) -> [IPTVChannel] {
        prefix(favorites, limit)
    }

    static func recents(from channels: [IPTVChannel], limit: Int = 10) -> [IPTVChannel] {
        prefix(channels, limit)
    }

    static func categories(from categories: [String], limit: Int = 8) -> [String] {
        prefix(categories, limit)
    }

    private static func prefix<Element>(_ values: [Element], _ limit: Int) -> [Element] {
        guard limit > 0 else { return [] }
        return Array(values.prefix(limit))
    }
}

/// SF Symbol for a provider category name. The first matching keyword group wins.
enum HayReelLiveTVCategorySymbol {
    static let allChannels = "dot.radiowaves.left.and.right"
    static let fallback = "square.stack.3d.up.fill"

    private static let groups: [(words: [String], symbol: String)] = [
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

    static var allSymbols: [String] {
        groups.map(\.symbol) + [allChannels, fallback]
    }

    static func symbol(for name: String) -> String {
        let folded = name.lowercased()
        for group in groups where group.words.contains(where: { folded.contains($0) }) {
            return group.symbol
        }
        return fallback
    }
}

/// Which channel set the Live TV browser is showing.
enum HayReelLiveTVBrowserFilters: Equatable, Hashable, Sendable {
    case channels
    case favorites
    case category(String)
}

/// The programme on now and the one that follows it, when the guide has them.
struct HayReelLiveTVProgramPair: Equatable, Sendable {
    let current: EPGProgram?
    let next: EPGProgram?
}
