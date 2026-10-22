import Foundation

/// One shelf Home may show. Every case is read from the active server's library, so Home can never
/// list a title that is not on that server. TMDB-only lists (trending, rankings) live in Discover.
/// Next Up and Unwatched stay available to the library service but are deliberately not shelves.
enum HomeRowID: String, CaseIterable, Codable, Identifiable {
    case continueWatching
    case recentMovies
    case recentEpisodes
    case favorites

    var id: String { rawValue }

    /// The library request that backs this shelf.
    var source: DiscoveryKind {
        switch self {
        case .continueWatching: .continueWatching
        case .recentMovies: .recentMovies
        case .recentEpisodes: .recentEpisodes
        case .favorites: .favorites
        }
    }
}

/// Which Home shelves are shown and in what order. This is the shape a future
/// Settings → Home Customization screen edits; until then Home always uses `standard`.
struct HomeRowConfiguration: Codable, Equatable {
    var order: [HomeRowID]
    var hidden: Set<HomeRowID>
    /// Genres the user wants Home to favor. Reserved for genre shelves; nothing reads it yet.
    var preferredGenres: [String]

    static let standard = HomeRowConfiguration(order: HomeRowID.allCases, hidden: [], preferredGenres: [])

    /// The order with duplicates dropped and any shelf missing from a saved configuration (for
    /// example one added in a later release) appended in its default position, then hidden ones
    /// removed. A saved configuration therefore never loses a shelf it did not know about.
    var visibleRows: [HomeRowID] {
        var seen = Set<HomeRowID>()
        let known = order.filter { seen.insert($0).inserted }
        let complete = known + HomeRowID.allCases.filter { !seen.contains($0) }
        return complete.filter { !hidden.contains($0) }
    }

    mutating func restoreDefaults() { self = .standard }
}

/// Builds Home's shelves from the rows the library service already loaded. It takes only library
/// rows, so nothing from TMDB can reach Home, and it starts no requests of its own.
enum HomeRowPlanner {
    static func rows(from library: [DiscoveryRow],
                     configuration: HomeRowConfiguration = .standard) -> [DiscoveryRow] {
        configuration.visibleRows.compactMap { id in
            library.first { $0.kind == id.source && !$0.items.isEmpty }
        }
    }
}
