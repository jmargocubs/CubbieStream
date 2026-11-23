import Foundation

// Provenance: Kyro X original. No Silo-derived code.

/// Which browse controls a catalog can honestly serve. The shared browse screen draws only these,
/// so a provider that cannot sort or filter server-side (for example a paginated IPTV VOD catalog)
/// never shows controls that would fail or be faked.
struct LibraryBrowseCapabilities: Equatable, Sendable {
    enum GenreSupport: Equatable, Sendable {
        /// No genre/category menu.
        case none
        /// Movies only: the Jellyfin/Silo behaviour (series libraries sort and filter by watch state).
        case moviesOnly
        /// Every kind, when the provider reports genres or categories for it.
        case everyKind
    }

    /// Sort orders the provider can apply. The menu is hidden when this offers no real choice.
    var sorts: [LibrarySort]
    var watchFilters: [LibraryWatchFilter]
    var genres: GenreSupport
    /// Whether the screen may remember and restore the viewer's choices for this kind. A source
    /// with a limited control set must not overwrite (or restore) another provider's saved choices.
    var persistsChoices: Bool

    /// Everything the standard library providers support today.
    static let full = LibraryBrowseCapabilities(sorts: LibrarySort.allCases,
                                                watchFilters: LibraryWatchFilter.allCases,
                                                genres: .moviesOnly, persistsChoices: true)
    /// Title order and no watch state; category filtering optional (Xtream VOD).
    static func titleOrderOnly(categories: Bool) -> LibraryBrowseCapabilities {
        LibraryBrowseCapabilities(sorts: [.title], watchFilters: [.all],
                                  genres: categories ? .everyKind : .none, persistsChoices: false)
    }

    var offersSort: Bool { sorts.count > 1 }
    var offersWatchFilter: Bool { watchFilters.count > 1 }

    func offersGenre(for query: LibraryBrowseQuery) -> Bool {
        switch genres {
        case .none: false
        case .moviesOnly: query.offersGenreFilter
        case .everyKind: true
        }
    }
}

extension LibraryBrowseQuery {
    /// The query with every unsupported choice returned to its default, so a remembered or stale
    /// selection can never reach a source that cannot serve it.
    func constrained(by capabilities: LibraryBrowseCapabilities) -> LibraryBrowseQuery {
        var result = self
        if !capabilities.sorts.contains(sort) { result.sort = capabilities.sorts.first ?? .title }
        if !capabilities.watchFilters.contains(watchFilter) { result.watchFilter = capabilities.watchFilters.first ?? .all }
        if !capabilities.offersGenre(for: self) { result.genreSelection = Self.allGenres }
        return result
    }
}
