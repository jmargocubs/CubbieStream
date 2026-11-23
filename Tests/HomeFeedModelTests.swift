import Foundation

// Resume-first Home feed planning, card captions/progress, and browse preferences/seam helpers.
@main
struct HomeFeedModelTests {
    static func item(_ id: String, kind: MediaKind = .movie, title: String = "T", subtitle: String = "Sub",
                     ticks: Int64 = 0, minutes: Int? = nil, series: String? = nil, seriesID: String? = nil,
                     season: Int? = nil, episode: Int? = nil) -> MediaItem {
        MediaItem(id: id, title: title, subtitle: subtitle, kind: kind, imageURL: nil, accent: "000000",
                  runtimeMinutes: minutes, resumePositionTicks: ticks, seriesName: series, seriesID: seriesID,
                  seasonNumber: season, episodeNumber: episode)
    }
    static func row(_ kind: DiscoveryKind, _ ids: [String]) -> DiscoveryRow {
        DiscoveryRow(kind: kind, items: ids.map { item($0) }, hasMore: false, nextStartIndex: ids.count)
    }

    static func main() {
        // Planner: Continue Watching leads as stills, Next Up follows, posters after.
        let rows = [row(.recentMovies, ["m1"]), row(.continueWatching, ["c1"]), row(.favorites, [])]
        let next = [item("e1", kind: .episode, seriesID: "s1"), item("e2", kind: .episode, seriesID: "s1"),
                    item("e3", kind: .episode, seriesID: "s2")]
        let sections = HomeFeedPlanner.sections(rows: rows, nextUp: next)
        precondition(sections.map(\.kind) == [DiscoveryKind.continueWatching, .nextUp, .recentMovies],
                     "\(sections.map(\.kind))")
        precondition(sections.map(\.style) == [.still, .still, .poster])
        precondition(sections[1].items.map(\.id) == ["e1", "e3"], "one Next Up card per series")
        precondition(HomeFeedPlanner.sections(rows: [row(.recentMovies, ["m1"])], nextUp: next).first?.kind == .nextUp,
                     "Next Up leads when nothing is resuming")
        precondition(HomeFeedPlanner.sections(rows: [], nextUp: []).isEmpty)

        let mixed = HomeFeedPlanner.sections(rows: rows, nextUp: next,
                                             supplementalRows: [.continueWatching: [item("other-resume")]],
                                             catalogMovies: [item("indexed-movie")],
                                             catalogSeries: [item("indexed-series", kind: .series)])
        precondition(mixed.map(\.title) == ["Continue Watching", "Next Up", "Recently Added Movies", "Movies", "TV Shows"])
        precondition(Set(mixed.map(\.id)).count == mixed.count, "render each shelf only once")
        precondition(mixed[0].items.map(\.id) == ["c1", "other-resume"])
        precondition(mixed[3].items.map(\.id) == ["indexed-movie"] && mixed[4].items.map(\.id) == ["indexed-series"])
        let active = UnifiedProviderID("media-server:active")
        let other = UnifiedProviderID("media-server:other")
        let native = MediaItem(id: "native", title: "Same movie", subtitle: "", kind: .movie,
                               imageURL: nil, accent: "purple", year: 2000, tmdbID: 10)
        let duplicate = MediaItem(id: "remote", title: "Same movie", subtitle: "", kind: .movie,
                                  imageURL: nil, accent: "purple", year: 2000, tmdbID: 10)
        let duplicateRecord = UnifiedProviderMapping.item(duplicate, providerID: other)!
        let distinctRecord = UnifiedProviderMapping.item(item("unique"), providerID: other)!
        precondition(HomeFeedPlanner.additions([duplicateRecord, distinctRecord], excluding: [native],
                                               providerID: active).map(\.id) == [distinctRecord.id])

        // Progress and captions.
        let half = item("p", ticks: 30 * 60 * 10_000_000, minutes: 60)
        precondition(HomeFeedMeta.progress(for: half) == 0.5)
        precondition(HomeFeedMeta.remaining(for: half) == "30m left")
        precondition(HomeFeedMeta.remaining(for: item("q", ticks: 10_000_000, minutes: 125)) == "2h 5m left")
        precondition(HomeFeedMeta.progress(for: item("r", ticks: 1)) == nil)
        precondition(HomeFeedMeta.resumeCaption(for: item("r", ticks: 1)) == nil)
        precondition(HomeFeedMeta.progress(for: item("o", ticks: 999_999_999_999, minutes: 10)) == 1)
        precondition(HomeFeedMeta.remaining(for: item("o", ticks: 999_999_999_999, minutes: 10)) == nil)
        precondition(HomeFeedMeta.resumeCaption(for: item("o", ticks: 999_999_999_999, minutes: 10)) == "100% watched")
        let ep = item("e", kind: .episode, title: "Pilot", series: "Show", season: 1, episode: 2)
        precondition(HomeFeedMeta.cardTitle(for: ep) == "Show")
        precondition(HomeFeedMeta.cardSecondLine(for: ep) == "S01E02 · Pilot")
        precondition(HomeFeedMeta.cardTitle(for: item("m", title: "Movie")) == "Movie")
        precondition(HomeFeedMeta.cardSecondLine(for: item("m", subtitle: "2024")) == "2024")
        precondition(HomeFeedMetrics.stillHeight() == 135 && HomeFeedMetrics.posterHeight(width: 126) == 189)

        // Browse preferences persist per kind and clear.
        let suite = UserDefaults(suiteName: "kyrox.test.\(UUID().uuidString)")!
        let prefs = LibraryBrowsePreferences(defaults: suite)
        precondition(prefs.load(kind: .movie) == LibraryBrowseQuery(kind: .movie))
        var q = LibraryBrowseQuery(kind: .movie)
        q.sort = .rating; q.genreSelection = "Drama"; q.watchFilter = .unwatched
        prefs.save(q)
        precondition(prefs.load(kind: .movie) == q)
        precondition(prefs.load(kind: .series).isDefault, "kinds are independent")
        var s = LibraryBrowseQuery(kind: .series); s.genreSelection = "Drama"; prefs.save(s)
        precondition(prefs.load(kind: .series).genre == nil, "series never restores a genre")
        precondition(q.activeFilters == ["Sort: Rating", "Drama", "Unwatched"])
        precondition(q.cleared.isDefault && q.activeFilters.count == 3)
        prefs.reset(kind: .movie)
        precondition(prefs.load(kind: .movie).isDefault)

        // Page-oriented loading: request more only near the end of what is loaded.
        precondition(LibraryBrowseQuery.shouldLoadMore(appearingIndex: 95, loaded: 100, total: 500, isLoading: false))
        precondition(!LibraryBrowseQuery.shouldLoadMore(appearingIndex: 10, loaded: 100, total: 500, isLoading: false))
        precondition(!LibraryBrowseQuery.shouldLoadMore(appearingIndex: 99, loaded: 100, total: 100, isLoading: false))
        precondition(!LibraryBrowseQuery.shouldLoadMore(appearingIndex: 99, loaded: 100, total: 500, isLoading: true))
        print("HomeFeedModelTests passed")
    }
}
