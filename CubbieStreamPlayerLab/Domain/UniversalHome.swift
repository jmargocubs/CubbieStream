import Foundation

enum UniversalHomeRow: String, CaseIterable, Codable, Identifiable, Sendable {
    case continueWatching, streamingServices, nextUp, recentLive, favoriteLive
    case sportsToday, myTeams, myLeagues, upcomingSports
    case favoriteMovies, favoriteShows, trendingMovies, trendingShows, recentMovies, recentShows

    var id: Self { self }
    var title: String {
        switch self {
        case .continueWatching: "Continue Watching"
        case .streamingServices: "Streaming Services"
        case .nextUp: "Next Up"
        case .recentLive: "Recently Watched Live TV"
        case .favoriteLive: "Favorite Live TV Channels"
        case .sportsToday: "Sports Today"
        case .myTeams: "My Teams"
        case .myLeagues: "My Leagues"
        case .upcomingSports: "Upcoming Sports"
        case .favoriteMovies: "Favorite Movies"
        case .favoriteShows: "Favorite TV Shows"
        case .trendingMovies: "Trending Movies"
        case .trendingShows: "Trending TV Shows"
        case .recentMovies: "Recently Added Movies"
        case .recentShows: "Recently Added TV Shows"
        }
    }
}

/// Only safe catalog metadata is stored. IPTV resolves saved activity against its channel cache.
struct UniversalHomeSnapshot: Codable, Sendable {
    let scope: String
    let rows: [UniversalHomeRow: [UnifiedLibraryItem]]
    let streaming: [Int: HomeServiceLibrary]
    let region: String?
    let savedAt: Date

    static func read(from url: URL, scope: String) -> Self? {
        guard let data = try? Data(contentsOf: url),
              let value = try? JSONDecoder().decode(Self.self, from: data),
              value.scope == scope else { return nil }
        return value
    }

    func write(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}

struct HomeRowAudit: Equatable, Sendable {
    var candidates = 0
    var matched = 0
    var failure = "none"
}

struct UniversalHomePreferences: Codable, Equatable {
    static let key = "kyrox.universalHome.v1"
    var order = UniversalHomeRow.allCases
    var hidden: Set<UniversalHomeRow> = []

    var orderedRows: [UniversalHomeRow] {
        var seen = Set<UniversalHomeRow>()
        return (order + UniversalHomeRow.allCases).filter { seen.insert($0).inserted }
    }

    func visibleRows(populated: Set<UniversalHomeRow>) -> [UniversalHomeRow] {
        orderedRows.filter { !hidden.contains($0) && populated.contains($0) }
    }

    init() {}
    init(data: Data) { self = (try? JSONDecoder().decode(Self.self, from: data)) ?? Self() }
    var data: Data { (try? JSONEncoder().encode(self)) ?? Data() }
}

/// Only content signals cross the provider boundary. There is no provider row descriptor here.
struct UniversalHomeSignals: Sendable {
    var resumes: [UnifiedLibraryItem] = []
    var upNext: [UnifiedLibraryItem] = []
    var favorites: [UnifiedLibraryItem] = []
    var failures = 0
    var unavailable: [UniversalHomeRow: String] = [:]
    var recent: [UnifiedLibraryItem] = []
    var orderedRecent: [UnifiedLibraryItem] = []

    static let activityRows: [UniversalHomeRow] = [.continueWatching, .nextUp, .favoriteMovies, .favoriteShows]

    static func combining(_ providers: [Self]) -> Self {
        func interleave(_ lists: [[UnifiedLibraryItem]]) -> [UnifiedLibraryItem] {
            (0..<(lists.map(\.count).max() ?? 0)).flatMap { index in
                lists.compactMap { $0.indices.contains(index) ? $0[index] : nil }
            }
        }
        return Self(resumes: interleave(providers.map(\.resumes)), upNext: interleave(providers.map(\.upNext)),
                    favorites: interleave(providers.map(\.favorites)), failures: providers.reduce(0) { $0 + $1.failures },
                    unavailable: providers.reduce(into: [:]) { $0.merge($1.unavailable) { first, _ in first } },
                    recent: providers.flatMap(\.recent), orderedRecent: interleave(providers.map(\.orderedRecent)))
    }

    static func nativeSignal(_ type: String) -> UniversalHomeRow? {
        switch type.lowercased().replacingOccurrences(of: "-", with: "_") {
        case "continue_watching", "in_progress": .continueWatching
        case "next_up", "up_next", "nextup", "next_episode": .nextUp
        default: nil
        }
    }

    static func nativeRecentKind(_ type: String, itemKind: UnifiedMediaKind) -> Bool {
        switch type.lowercased().replacingOccurrences(of: "-", with: "_") {
        case "recently_added", "recent_added": itemKind == .movie || itemKind == .series
        case "recently_added_movies", "recent_movies", "latest_movies": itemKind == .movie
        case "recently_added_shows", "recently_added_series", "recent_shows", "latest_series": itemKind == .series
        default: false
        }
    }

    func candidates(for row: UniversalHomeRow) -> [UnifiedLibraryItem] {
        switch row {
        case .continueWatching: resumes
        case .nextUp: upNext
        case .favoriteMovies: favorites.filter { $0.kind == .movie }
        case .favoriteShows: favorites.filter { $0.kind == .series }
        default: []
        }
    }

    func rows() -> [UniversalHomeRow: [UnifiedLibraryItem]] {
        [
            .continueWatching: Self.shelf(resumes.filter { $0.kind != .series }) {
                $0.isPlayable && ($0.progress?.positionSeconds ?? 0) > 0 && $0.progress?.isPlayed != true
            },
            .nextUp: Self.shelf(upNext.filter { $0.kind == .episode }) {
                $0.isPlayable && $0.progress?.isPlayed != true
            },
            .favoriteMovies: Self.shelf(favorites.filter { $0.kind == .movie }),
            .favoriteShows: Self.shelf(favorites.filter { $0.kind == .series })
        ]
    }

    static func recentRows(_ catalog: [UnifiedLibraryItem], providerRanked: [UnifiedLibraryItem] = []) -> [UniversalHomeRow: [UnifiedLibraryItem]] {
        let dated = catalog.filter { $0.dateAdded?.isEmpty == false }.sorted {
            ($0.dateAdded ?? "", $0.id) > ($1.dateAdded ?? "", $1.id)
        }
        let ranked = dated + providerRanked
        return [
            .recentMovies: shelf(ranked.filter { $0.kind == .movie }),
            .recentShows: shelf(ranked.filter { $0.kind == .series })
        ]
    }

    /// Reconcile only safe identities. Keep input ranking and all exact eligible source IDs.
    static func shelf(_ input: [UnifiedLibraryItem], limit: Int = 40,
                      eligible: ((UnifiedAvailability) -> Bool)? = nil) -> [UnifiedLibraryItem] {
        var ranks: [String: Int] = [:]
        var seen = Set<String>()
        let records = input.enumerated().compactMap { rank, item -> UnifiedLibraryItem? in
            var record = item
            record.availability = item.availability.filter {
                (eligible?($0) ?? (item.kind == .series || $0.isPlayable)) && seen.insert($0.id).inserted
            }
            for source in record.availability { ranks[source.id] = rank }
            return record.availability.isEmpty ? nil : record
        }
        let merged = UnifiedLibraryIdentity.reconcile(records, matchTitleAndYear: false, requireUnambiguousIDs: true)
        let canonicalCounts = Dictionary(grouping: merged, by: \.id).mapValues(\.count)
        return merged.map { item -> UnifiedLibraryItem in
            var item = item
            item.availability.sort { ranks[$0.id, default: .max] < ranks[$1.id, default: .max] }
            // Conflicting records can have the same canonical ID; the exact source is unique.
            if (item.externalIDs.identifiers(for: item.kind).isEmpty && item.episode == nil)
                || canonicalCounts[item.id, default: 0] > 1 {
                item.id = item.availability.map(\.id).min() ?? item.id
            }
            return item
        }.sorted {
            (ranks[$0.availability.first?.id ?? "", default: .max], $0.id) <
            (ranks[$1.availability.first?.id ?? "", default: .max], $1.id)
        }.prefix(limit).map { $0 }
    }
}

/// Adapter-facing handoff for a future shared Sports Hub publisher. Nothing invents an event or
/// infers a user's teams/leagues from a channel name.
struct UniversalHomeSportsSnapshot {
    struct Entry: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        var isLive = false
        var awayScore: String?
        var homeScore: String?
        var status: String?
    }
    var today: [Entry] = []
    var teams: [Entry] = []
    var leagues: [Entry] = []
    var upcoming: [Entry] = []

    var rows: [UniversalHomeRow: [Entry]] {
        [.sportsToday: today, .myTeams: teams, .myLeagues: leagues, .upcomingSports: upcoming]
    }
}

struct HomeStreamingService: Identifiable, Codable, Equatable, Sendable {
    let id: Int
    let name: String
    let logoPath: String

    // TMDB/JustWatch subscription service identifiers. Studio and TV network identifiers
    // live in a separate namespace and never participate in this match.
    static let names = [
        8: "Netflix", 15: "Hulu", 337: "Disney+", 119: "Prime Video",
        1899: "HBO Max", 350: "Apple TV+", 386: "Peacock", 531: "Paramount+"
    ]
    static let order = [8, 15, 337, 119, 1899, 350, 386, 531]
    private static let aliases = [384: 1899, 387: 386]

    static func providerFilter(_ id: Int) -> String {
        ([id] + aliases.keys.filter { aliases[$0] == id }.sorted()).map(String.init).joined(separator: "|")
    }

    static func decode(_ data: Data, region: String) throws -> [Self] {
        struct Provider: Decodable {
            let provider_id: Int
            let logo_path: String?
        }
        struct Region: Decodable { let flatrate: [Provider]? }
        struct Response: Decodable { let results: [String: Region] }
        var seen = Set<Int>()
        let providers = try JSONDecoder().decode(Response.self, from: data).results[region.uppercased()]?.flatrate ?? []
        return providers.sorted { (aliases[$0.provider_id] != nil ? 1 : 0, $0.provider_id)
            < (aliases[$1.provider_id] != nil ? 1 : 0, $1.provider_id) }.compactMap {
            let id = aliases[$0.provider_id] ?? $0.provider_id
            guard let name = names[id], let path = $0.logo_path, path.hasPrefix("/"),
                  !path.dropFirst().contains("/"), seen.insert(id).inserted else { return nil }
            return Self(id: id, name: name, logoPath: path)
        }
    }
}

struct HomeServiceLibrary: Codable, Sendable {
    let service: HomeStreamingService
    var items: [UnifiedLibraryItem] = []
}
