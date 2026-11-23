import Foundation

// Capability-aware browse controls: what a source may offer, and constraining stale choices.
@main
struct LibraryBrowseCapabilityTests {
    @MainActor final class Plain: LibraryBrowseDataSource {
        var isLoading = false
        var errorMessage: String?
        func loadedItems(for kind: MediaKind) -> [MediaItem] { [] }
        func totalCount(for kind: MediaKind) -> Int { 0 }
        func isLoadingMore(for kind: MediaKind) -> Bool { false }
        func availableGenres(for kind: MediaKind) -> [String] { [] }
        func loadPage(_ query: LibraryBrowseQuery, reset: Bool) async {}
    }
    @MainActor final class Limited: LibraryBrowseDataSource {
        var isLoading = false
        var errorMessage: String?
        func loadedItems(for kind: MediaKind) -> [MediaItem] { [] }
        func totalCount(for kind: MediaKind) -> Int { 0 }
        func isLoadingMore(for kind: MediaKind) -> Bool { false }
        func availableGenres(for kind: MediaKind) -> [String] { [] }
        func loadPage(_ query: LibraryBrowseQuery, reset: Bool) async {}
        var browseIdentity: String { "provider-1|series|cat-9|alien" }
        func browseCapabilities(for kind: MediaKind) -> LibraryBrowseCapabilities { .titleOrderOnly(categories: true) }
    }

    @MainActor static func run() {
        // Default conformance is the full control set; an override wins through the protocol.
        let full = Plain().browseCapabilities(for: .movie)
        precondition(full == .full && full.offersSort && full.offersWatchFilter && full.persistsChoices)
        let source: any LibraryBrowseDataSource = Limited()
        let limited = source.browseCapabilities(for: .movie)
        precondition(limited == .titleOrderOnly(categories: true), "override is dispatched dynamically")
        precondition(!limited.offersSort && !limited.offersWatchFilter && !limited.persistsChoices)

        // Identity: empty by default, overridable, and never derived from loading state.
        let plain = Plain()
        precondition(plain.browseIdentity.isEmpty)
        plain.isLoading = true
        precondition(plain.browseIdentity.isEmpty, "loading does not change identity")
        precondition(source.browseIdentity == "provider-1|series|cat-9|alien", "override is dispatched dynamically")

        // Genre support by kind.
        let movie = LibraryBrowseQuery(kind: .movie), series = LibraryBrowseQuery(kind: .series)
        precondition(LibraryBrowseCapabilities.full.offersGenre(for: movie))
        precondition(!LibraryBrowseCapabilities.full.offersGenre(for: series), "Silo/Jellyfin series stay genre-less")
        precondition(limited.offersGenre(for: series) && limited.offersGenre(for: movie))
        precondition(!LibraryBrowseCapabilities.titleOrderOnly(categories: false).offersGenre(for: movie))

        // A stale Silo choice is returned to defaults before it reaches a limited source.
        var stale = LibraryBrowseQuery(kind: .movie)
        stale.sort = .rating; stale.watchFilter = .unwatched; stale.genreSelection = "Drama"
        let fixed = stale.constrained(by: .titleOrderOnly(categories: false))
        precondition(fixed.isDefault && fixed.kind == .movie, "\(fixed)")
        let keepGenre = stale.constrained(by: .titleOrderOnly(categories: true))
        precondition(keepGenre.sort == .title && keepGenre.watchFilter == .all && keepGenre.genre == "Drama")
        precondition(stale.constrained(by: .full) == stale, "full capabilities change nothing")
        var seriesStale = LibraryBrowseQuery(kind: .series); seriesStale.genreSelection = "Drama"
        precondition(seriesStale.constrained(by: .full).genre == nil)
        print("LibraryBrowseCapabilityTests OK")
    }

    static func main() { MainActor.assumeIsolated { run() } }
}
