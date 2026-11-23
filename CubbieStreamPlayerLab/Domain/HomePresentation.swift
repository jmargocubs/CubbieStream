import CoreGraphics
import Foundation

/// TMDB's fixed genre IDs (`/genre/movie/list` and `/genre/tv/list`). Movies and TV use partly
/// different lists, so a name is always looked up for the title's own kind.
enum TMDBGenre {
    private static let movie: [Int: String] = [
        28: "Action", 12: "Adventure", 16: "Animation", 35: "Comedy", 80: "Crime",
        99: "Documentary", 18: "Drama", 10751: "Family", 14: "Fantasy", 36: "History",
        27: "Horror", 10402: "Music", 9648: "Mystery", 10749: "Romance", 878: "Science Fiction",
        10770: "TV Movie", 53: "Thriller", 10752: "War", 37: "Western",
    ]
    private static let tv: [Int: String] = [
        10759: "Action & Adventure", 16: "Animation", 35: "Comedy", 80: "Crime", 99: "Documentary",
        18: "Drama", 10751: "Family", 10762: "Kids", 9648: "Mystery", 10763: "News",
        10764: "Reality", 10765: "Sci-Fi & Fantasy", 10766: "Soap", 10767: "Talk",
        10768: "War & Politics", 37: "Western",
    ]

    static func name(_ id: Int, kind: TrendingKind) -> String? {
        (kind == .movie ? movie : tv)[id]
    }

    /// Up to `limit` known genre names in TMDB's order; unknown IDs are skipped, never guessed.
    static func names(_ ids: [Int]?, kind: TrendingKind, limit: Int = 2) -> [String] {
        Array((ids ?? []).compactMap { name($0, kind: kind) }.prefix(max(0, limit)))
    }
}

/// Rows of a ranked list: rank numbers follow TMDB's order exactly, starting at 1.
enum RankedListPresentation {
    struct Row: Identifiable, Equatable {
        let rank: Int
        let title: TrendingTitle
        var id: String { title.id }
    }

    static func rows(_ titles: [TrendingTitle]) -> [Row] {
        titles.enumerated().map { Row(rank: $0.offset + 1, title: $0.element) }
    }

    /// "Drama · Mystery" from TMDB's genre IDs, or nil when none are known.
    static func genreLine(for title: TrendingTitle) -> String? {
        let genres = TMDBGenre.names(title.genreIDs, kind: title.kind)
        return genres.isEmpty ? nil : genres.joined(separator: " · ")
    }

    /// "2025 · Movie" or "TV Show" when the year is unknown.
    static func detailLine(for title: TrendingTitle) -> String {
        [title.year.map(String.init), title.kind == .movie ? "Movie" : "TV Show"]
            .compactMap { $0 }.joined(separator: " · ")
    }

    enum State: Equatable {
        case list
        case loading
        case unavailable(String)
    }

    /// Titles already loaded are always shown, even while a refresh runs or after one failed.
    static func state(titleCount: Int, isLoading: Bool, isConfigured: Bool) -> State {
        if titleCount > 0 { return .list }
        if !isConfigured { return .unavailable("Trending isn't available in this build.") }
        if isLoading { return .loading }
        return .unavailable("Trending titles couldn't be loaded right now. Try again later.")
    }
}

/// Home's full-bleed hero. It is proportionally tall on iPhone and the first row below it
/// overlaps its faded lower edge, so the hero reads as part of the page rather than a card.
enum HomeHeroLayout {
    /// How far the first row (Continue Watching when present) rises over the hero's lower edge.
    static let rowOverlap: CGFloat = 112

    /// Total hero height including the area behind the status bar.
    static func height(width: CGFloat, topInset: CGFloat) -> CGFloat {
        guard width > 0 else { return 560 + max(0, topInset) }
        return min(max(width * 1.36, 500), 640) + max(0, topInset)
    }

    /// Where the page indicator sits, just above the overlapping row.
    static var indicatorBottomInset: CGFloat { rowOverlap + 12 }

    /// Bottom padding for the hero's text and controls. They always sit above the page indicator
    /// and the overlapping row, so neither ever covers a button.
    static var contentBottomInset: CGFloat { rowOverlap + 48 }
}

/// When a details page's navigation bar turns solid. Over the hero artwork it stays clear; once
/// the hero's title block scrolls up toward the bar, the bar is filled so the back button never
/// floats over text.
enum DetailNavigationChrome {
    /// Roughly the hero's title and action block, measured up from the hero's bottom edge.
    static let heroTextBand: CGFloat = 200
    static let barHeight: CGFloat = 44

    static func showsBar(offset: CGFloat, heroHeight: CGFloat, topInset: CGFloat) -> Bool {
        let threshold = max(0, heroHeight - heroTextBand - topInset - barHeight)
        return offset > threshold
    }
}
