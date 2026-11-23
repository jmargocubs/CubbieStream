import Foundation

/// The filter state of a Movies or TV Shows library screen, independent of any provider.
///
/// Provenance: Kyro X original. It names behavior `MediaGridView` already had (the "All genres"
/// sentinel, the sort/genre/watch-state query identity, and the default-query check) so the
/// browsing screens and tests share one definition. It carries no Silo-derived code or layout.
struct LibraryBrowseQuery: Equatable {
    /// Menu label for "no genre filter". Never sent to a provider as a genre.
    static let allGenres = "All genres"

    var kind: MediaKind
    var sort: LibrarySort = .title
    /// The genre menu's current choice, including the `allGenres` sentinel.
    var genreSelection: String = LibraryBrowseQuery.allGenres
    var watchFilter: LibraryWatchFilter = .all

    /// The genre to request, or nil for every genre.
    var genre: String? { genreSelection == Self.allGenres ? nil : genreSelection }

    /// Only movies offer a genre menu; series libraries filter by sort and watch state alone.
    var offersGenreFilter: Bool { kind == .movie }

    /// Changes whenever the request changes, so the screen reloads from the first page.
    /// Matches LibraryService's persisted request signature: the UI sentinel is never part of
    /// the server query identity, so the default screen shares the startup `Title||All` request.
    var key: String { "\(sort.rawValue)|\(genre ?? "")|\(watchFilter.rawValue)" }

    /// True for the unfiltered, title-sorted query a library first loads with.
    var isDefault: Bool { sort == .title && genre == nil && watchFilter == .all }
}
