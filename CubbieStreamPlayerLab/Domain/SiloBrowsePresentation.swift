import Foundation

// Adapted from Silo (AGPL-3.0-or-later), Copyright (C) 2026 Silo Media L.L.C. and contributors.
// Donor: jmargocubs/Kyro @ ae62d49f8ecb7d4cd4f8ba7a76d98e15b46bf0ca
//   iosApp/iosApp/Screens/Browse/BrowseView.swift              (LibraryPageTab: Recommended/Library/Collections)
//   iosApp/iosApp/Screens/Browse/Filtering/CatalogSortKey.swift (sort labels, direction labels A–Z/Newest/Highest)
//   iosApp/iosApp/Screens/Browse/Filtering/CatalogFilterState.swift (active facet count, removable chips)
//   iosApp/iosApp/Screens/Browse/LibrariesTabView.swift        (library selector title + type caption)
//   iosApp/iosApp/Screens/Home/Feed/HomeFeedRow.swift          (resume rows use 16:9 stills)
// Modified for Kyro X (2026-11-23): Silo's server-built "Recommended" sections are rebuilt from the
// provider-neutral queries every Kyro X provider can answer (sort/genre/watch-state pages and the
// shared Continue Watching / Next Up feed). Tabs are offered only where the active source supports
// them. Foundation-only for the host test harness.

/// The library page's top-level tabs.
enum SiloLibraryTab: String, CaseIterable, Identifiable, Hashable {
    case recommended, library, collections
    var id: String { rawValue }
    var title: String {
        switch self {
        case .recommended: "Recommended"
        case .library: "Library"
        case .collections: "Collections"
        }
    }

    /// Tabs a source can honestly serve. A catalog that can only page titles (IPTV VOD) gets the
    /// Library tab alone, so the tab row is hidden for it.
    static func available(supportsRecommended: Bool, supportsCollections: Bool) -> [SiloLibraryTab] {
        var tabs: [SiloLibraryTab] = []
        if supportsRecommended { tabs.append(.recommended) }
        tabs.append(.library)
        if supportsCollections { tabs.append(.collections) }
        return tabs
    }

    /// The tab to show: the remembered one while it is still offered, else the first offered.
    static func resolved(_ remembered: SiloLibraryTab?, in tabs: [SiloLibraryTab]) -> SiloLibraryTab {
        if let remembered, tabs.contains(remembered) { return remembered }
        return tabs.first ?? .library
    }
}

extension LibrarySort {
    /// Silo's sort chip trailing label. Kyro X providers apply one fixed direction per key.
    var siloDirectionLabel: String {
        switch self {
        case .title: "A–Z"
        case .dateAdded, .releaseDate: "Newest"
        case .rating: "Highest"
        }
    }

    var siloLabel: String {
        switch self {
        case .title: "Title"
        case .dateAdded: "Date Added"
        case .releaseDate: "Release Date"
        case .rating: "Rating"
        }
    }
}

/// A removable chip under the browse control bar (facets only; the sort shows in its own chip).
enum SiloFilterChip: Hashable, Identifiable {
    case genre(String)
    case watch(LibraryWatchFilter)

    var id: String {
        switch self {
        case .genre(let genre): "genre:\(genre)"
        case .watch(let filter): "watch:\(filter.rawValue)"
        }
    }

    var label: String {
        switch self {
        case .genre(let genre): genre
        case .watch(let filter): filter.rawValue
        }
    }
}

extension LibraryBrowseQuery {
    var siloChips: [SiloFilterChip] {
        var chips: [SiloFilterChip] = []
        if let genre { chips.append(.genre(genre)) }
        if watchFilter != .all { chips.append(.watch(watchFilter)) }
        return chips
    }

    /// Badge on the Filter chip.
    var siloActiveFacetCount: Int { siloChips.count }

    func removing(_ chip: SiloFilterChip) -> LibraryBrowseQuery {
        var result = self
        switch chip {
        case .genre: result.genreSelection = Self.allGenres
        case .watch: result.watchFilter = .all
        }
        return result
    }
}

/// What a Recommended shelf shows.
enum SiloShelfSource: Hashable {
    /// Items from the shared Continue Watching feed, filtered to the page's kind.
    case continueWatching
    /// Next Up episodes (TV only).
    case nextUp
    /// One provider page for a sort / genre / watch-state query.
    case query(sort: LibrarySort, genre: String?, watch: LibraryWatchFilter)
}

struct SiloShelfSpec: Hashable, Identifiable {
    let id: String
    let title: String
    let source: SiloShelfSource
    /// Resume shelves draw 16:9 stills; the rest posters.
    let usesStills: Bool
}

enum SiloRecommendedPlan {
    /// Number of genre shelves appended after the standard ones.
    static let genreShelfLimit = 4

    static func shelves(for kind: MediaKind, genres: [String]) -> [SiloShelfSpec] {
        var specs: [SiloShelfSpec] = [
            SiloShelfSpec(id: "continue", title: "Continue Watching", source: .continueWatching, usesStills: true)
        ]
        if kind == .series {
            specs.append(SiloShelfSpec(id: "nextup", title: "Next Up", source: .nextUp, usesStills: true))
        }
        specs += [
            SiloShelfSpec(id: "recent", title: "Recently Added",
                          source: .query(sort: .dateAdded, genre: nil, watch: .all), usesStills: false),
            SiloShelfSpec(id: "unwatched", title: kind == .series ? "Unwatched Shows" : "Unwatched Movies",
                          source: .query(sort: .dateAdded, genre: nil, watch: .unwatched), usesStills: false),
            SiloShelfSpec(id: "top", title: "Top Rated",
                          source: .query(sort: .rating, genre: nil, watch: .all), usesStills: false),
            SiloShelfSpec(id: "released", title: "Latest Releases",
                          source: .query(sort: .releaseDate, genre: nil, watch: .all), usesStills: false)
        ]
        var seen = Set<String>()
        let genreShelves = genres.map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
            .prefix(genreShelfLimit)
            .map { SiloShelfSpec(id: "genre:\($0)", title: $0,
                                 source: .query(sort: .rating, genre: $0, watch: .all), usesStills: false) }
        return specs + genreShelves
    }

    /// Continue Watching items that belong on this page: movies on Movies, episodes (or series) on TV.
    static func continueWatching(_ items: [MediaItem], for kind: MediaKind) -> [MediaItem] {
        items.filter { item in
            switch kind {
            case .movie: item.kind == .movie
            case .series: item.kind == .episode || item.kind == .series
            default: false
            }
        }
    }
}

/// Silo's library selector: the catalog's name over a type caption ("Movies", "IPTV · TV Shows").
enum SiloLibrarySelectorLabel {
    static func label(sourceName: String?, kind: MediaKind, isIPTV: Bool) -> (title: String, caption: String) {
        let type = kind == .series ? "TV Shows" : "Movies"
        let name = sourceName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !name.isEmpty else { return (type, isIPTV ? "IPTV" : "") }
        return (name, isIPTV ? "IPTV · \(type)" : type)
    }
}
