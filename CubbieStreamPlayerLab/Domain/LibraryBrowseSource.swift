import Foundation

// Provenance: Kyro X original. The data-source seam behind the Movies / TV Shows browse screens.
// It contains no Silo-derived code. The screens read only this protocol, so any provider that can
// serve one page at a time (Jellyfin/Silo through `LibraryService`, or a paginated IPTV VOD catalog
// bridged later) can drive the same screens without the screens loading a whole library.

/// What a browse screen needs from a catalog. All access is page-oriented: the screen shows
/// `items(for:)` (the pages loaded so far), asks for the next page as the user nears the end, and
/// never requires `total` items to be in memory.
@MainActor
protocol LibraryBrowseDataSource: AnyObject {
    /// Pages loaded so far for the kind's current query, in display order.
    func loadedItems(for kind: MediaKind) -> [MediaItem]
    /// The server-reported size of the filtered catalog (may exceed `loadedItems`), or 0 if unknown.
    func totalCount(for kind: MediaKind) -> Int
    func isLoadingMore(for kind: MediaKind) -> Bool
    /// True during the initial connect/startup load.
    var isLoading: Bool { get }
    var errorMessage: String? { get }
    /// Genres the provider can filter by, for kinds that offer a genre menu.
    func availableGenres(for kind: MediaKind) -> [String]
    /// Loads one page. `reset` restarts from the first page for `query`; otherwise the next page.
    func loadPage(_ query: LibraryBrowseQuery, reset: Bool) async
    /// The sort, watch-state and genre controls this catalog can serve for `kind`. Defaults to
    /// `.full`; a source with fewer capabilities overrides it so the screen hides the rest.
    func browseCapabilities(for kind: MediaKind) -> LibraryBrowseCapabilities
    /// Names what the screen is browsing (account/session, provider, kind, search/category). The
    /// screen reloads from the first page when this or the query changes, and never because a
    /// load started or finished. Must not change while pages load. Empty when nothing varies.
    var browseIdentity: String { get }
}

extension LibraryBrowseDataSource {
    func browseCapabilities(for kind: MediaKind) -> LibraryBrowseCapabilities { .full }
    var browseIdentity: String { "" }
}

/// Persisted per-kind sort / genre / watch-state choice for Movies and TV Shows.
///
/// Provenance: Kyro X original (the concept of remembered browse preferences follows the Silo
/// client's browse screen; no code was copied).
struct LibraryBrowsePreferences {
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private func key(_ kind: MediaKind) -> String { "kyrox.browse.\(kind.rawValue)" }

    func load(kind: MediaKind) -> LibraryBrowseQuery {
        var query = LibraryBrowseQuery(kind: kind)
        guard let stored = defaults.dictionary(forKey: key(kind)) as? [String: String] else { return query }
        if let sort = stored["sort"].flatMap(LibrarySort.init(rawValue:)) { query.sort = sort }
        if let watch = stored["watch"].flatMap(LibraryWatchFilter.init(rawValue:)) { query.watchFilter = watch }
        if query.offersGenreFilter, let genre = stored["genre"], !genre.isEmpty { query.genreSelection = genre }
        return query
    }

    func save(_ query: LibraryBrowseQuery) {
        defaults.set(["sort": query.sort.rawValue, "watch": query.watchFilter.rawValue,
                      "genre": query.genre ?? ""], forKey: key(query.kind))
    }

    func reset(kind: MediaKind) { defaults.removeObject(forKey: key(kind)) }
}

extension LibraryBrowseQuery {
    /// Non-default choices, for the active-filter chips under the control bar.
    var activeFilters: [String] {
        var chips: [String] = []
        if sort != .title { chips.append("Sort: \(sort.rawValue)") }
        if let genre { chips.append(genre) }
        if watchFilter != .all { chips.append(watchFilter.rawValue) }
        return chips
    }

    /// The same query with every filter cleared (sort returns to title).
    var cleared: LibraryBrowseQuery { LibraryBrowseQuery(kind: kind) }

    /// Whether the next page should be requested when the card at `index` appears.
    static func shouldLoadMore(appearingIndex index: Int, loaded: Int, total: Int,
                               isLoading: Bool, lookahead: Int = 6) -> Bool {
        !isLoading && loaded < total && index >= loaded - lookahead
    }
}
