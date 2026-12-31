import Foundation

// HayReel library browse: tabs, filter chips, recommended shelf plan, selector labels.

enum HayReelLibraryTab: String, CaseIterable, Identifiable, Hashable {
    case recommended, library, collections
    var id: String { rawValue }
    var title: String {
        switch self {
        case .recommended: "Recommended"
        case .library: "Library"
        case .collections: "Collections"
        }
    }

    static func available(supportsRecommended: Bool, supportsCollections: Bool) -> [HayReelLibraryTab] {
        var tabs: [HayReelLibraryTab] = []
        if supportsRecommended { tabs.append(.recommended) }
        tabs.append(.library)
        if supportsCollections { tabs.append(.collections) }
        return tabs
    }

    static func resolved(_ remembered: HayReelLibraryTab?, in tabs: [HayReelLibraryTab]) -> HayReelLibraryTab {
        if let remembered, tabs.contains(remembered) { return remembered }
        return tabs.first ?? .library
    }
}

extension LibrarySort {
    var hayDirectionLabel: String {
        switch self {
        case .title: "A–Z"
        case .dateAdded, .releaseDate: "Newest"
        case .rating: "Highest"
        }
    }

    var hayLabel: String {
        switch self {
        case .title: "Title"
        case .dateAdded: "Date Added"
        case .releaseDate: "Release Date"
        case .rating: "Rating"
        }
    }

    var siloDirectionLabel: String { hayDirectionLabel }
    var siloLabel: String { hayLabel }
}

enum HayReelFilterChip: Hashable, Identifiable {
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
    var hayChips: [HayReelFilterChip] {
        var chips: [HayReelFilterChip] = []
        if let genre { chips.append(.genre(genre)) }
        if watchFilter != .all { chips.append(.watch(watchFilter)) }
        return chips
    }

    var hayActiveFacetCount: Int { hayChips.count }

    var siloChips: [HayReelFilterChip] { hayChips }
    var siloActiveFacetCount: Int { hayActiveFacetCount }

    func removing(_ chip: HayReelFilterChip) -> LibraryBrowseQuery {
        var result = self
        switch chip {
        case .genre: result.genreSelection = Self.allGenres
        case .watch: result.watchFilter = .all
        }
        return result
    }
}

enum HayReelShelfSource: Hashable {
    case continueWatching
    case nextUp
    case query(sort: LibrarySort, genre: String?, watch: LibraryWatchFilter)
}

struct HayReelShelfSpec: Hashable, Identifiable {
    let id: String
    let title: String
    let source: HayReelShelfSource
    let usesStills: Bool
}

enum HayReelRecommendedPlan {
    static let genreShelfLimit = 4

    static func shelves(for kind: MediaKind, genres: [String]) -> [HayReelShelfSpec] {
        var specs: [HayReelShelfSpec] = [
            HayReelShelfSpec(id: "continue", title: "Continue Watching", source: .continueWatching, usesStills: true)
        ]
        if kind == .series {
            specs.append(HayReelShelfSpec(id: "nextup", title: "Next Up", source: .nextUp, usesStills: true))
        }
        specs += [
            HayReelShelfSpec(id: "recent", title: "Recently Added",
                             source: .query(sort: .dateAdded, genre: nil, watch: .all), usesStills: false),
            HayReelShelfSpec(id: "unwatched", title: kind == .series ? "Unwatched Shows" : "Unwatched Movies",
                             source: .query(sort: .dateAdded, genre: nil, watch: .unwatched), usesStills: false),
            HayReelShelfSpec(id: "top", title: "Top Rated",
                             source: .query(sort: .rating, genre: nil, watch: .all), usesStills: false),
            HayReelShelfSpec(id: "released", title: "Latest Releases",
                             source: .query(sort: .releaseDate, genre: nil, watch: .all), usesStills: false)
        ]
        var seen = Set<String>()
        let genreShelves = genres.map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
            .prefix(genreShelfLimit)
            .map {
                HayReelShelfSpec(id: "genre:\($0)", title: $0,
                                 source: .query(sort: .rating, genre: $0, watch: .all), usesStills: false)
            }
        return specs + genreShelves
    }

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

enum HayReelLibrarySelectorLabel {
    static func label(sourceName: String?, kind: MediaKind, isIPTV: Bool) -> (title: String, caption: String) {
        let type = kind == .series ? "TV Shows" : "Movies"
        let name = sourceName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !name.isEmpty else { return (type, isIPTV ? "IPTV" : "") }
        return (name, isIPTV ? "IPTV · \(type)" : type)
    }
}

typealias SiloLibraryTab = HayReelLibraryTab
typealias SiloFilterChip = HayReelFilterChip
typealias SiloShelfSource = HayReelShelfSource
typealias SiloShelfSpec = HayReelShelfSpec
typealias SiloRecommendedPlan = HayReelRecommendedPlan
typealias SiloLibrarySelectorLabel = HayReelLibrarySelectorLabel
