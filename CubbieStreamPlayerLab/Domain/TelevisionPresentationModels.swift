import Foundation

struct TelevisionFeed: Identifiable {
    enum Kind: String, CaseIterable, Hashable, Sendable {
        case resume = "Continue Watching", nextUp = "Next Up", recent = "Recently Added Episodes"

        var discovery: DiscoveryKind {
            switch self {
            case .resume: .continueWatching
            case .nextUp: .nextUp
            case .recent: .recentEpisodes
            }
        }
    }

    struct Entry: Identifiable {
        let series: UnifiedLibraryItem
        let episode: MediaItem
        let source: UnifiedAvailability
        let artworkScope: String
        var id: String { source.id }
        var selection: SeriesEpisodeSelection { .init(sourceID: id, season: episode.seasonNumber) }
    }

    let kind: Kind
    let entries: [Entry]
    var id: Kind { kind }
}

struct SeriesEpisodeSelection: Hashable {
    let sourceID: String
    let season: Int?
    var autoplay = false
}

struct SeriesInventory {
    struct SeasonSource {
        let series: UnifiedAvailability
        let seasonID: String?
        var embedded: [MediaItem] = []
    }

    var seasons: [Int: [SeasonSource]] = [:]
    var nextUp: [(sourceID: String, season: Int)] = []
    var partial = false
}

struct SeriesSeasonEpisodes {
    var items: [UnifiedLibraryItem] = []
    var providerItems: [String: MediaItem] = [:]
    var partial = false
}
