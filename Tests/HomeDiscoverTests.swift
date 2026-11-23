import Foundation

@main
struct HomeDiscoverTests {
    private static func item(_ id: String, kind: MediaKind = .movie) -> MediaItem {
        MediaItem(id: id, title: "Item \(id)", subtitle: "", kind: kind, imageURL: nil, accent: "purple")
    }

    private static func row(_ kind: DiscoveryKind, _ ids: [String]) -> DiscoveryRow {
        DiscoveryRow(kind: kind, items: ids.map { item($0) }, hasMore: false, nextStartIndex: ids.count)
    }

    private static func title(_ kind: TrendingKind, _ id: Int) -> TrendingTitle {
        TrendingTitle(kind: kind, tmdbID: id, title: "Title \(id)", year: 2025, overview: nil,
                      posterPath: "/p\(id).jpg", backdropPath: nil)
    }

    static func main() throws {
        homeRowTests()
        homeCustomizationShapeTests()
        homeNavigationTests()
        discoverNavigationTests()
        independentNavigationTests()
        try sourceGuardTests()
        print("HomeDiscoverTests passed")
    }

    // MARK: Home shows only library shelves

    static func homeRowTests() {
        let library = [
            row(.continueWatching, ["c1"]), row(.nextUp, ["n1"]), row(.recentMovies, ["m1", "m2"]),
            row(.recentEpisodes, []), row(.favorites, ["f1"]), row(.unwatched, ["u1"]),
        ]
        let rows = HomeRowPlanner.rows(from: library)
        precondition(rows.map(\.kind) == [.continueWatching, .recentMovies, .favorites],
                     "Home keeps library shelves in order and hides empty ones")
        precondition(!rows.contains { $0.kind == .nextUp || $0.kind == .unwatched },
                     "Next Up and Unwatched are never Home shelves")
        precondition(Set(HomeRowID.allCases.map(\.source))
                     == [.continueWatching, .recentMovies, .recentEpisodes, .favorites],
                     "Every Home shelf is backed by a library request")
        precondition(rows.flatMap(\.items).map(\.id) == ["c1", "m1", "m2", "f1"],
                     "Shelves carry the library's own items, unchanged")
        precondition(HomeRowPlanner.rows(from: []).isEmpty, "No library rows, no shelves")
    }

    static func homeCustomizationShapeTests() {
        let library = [row(.continueWatching, ["c1"]), row(.recentMovies, ["m1"]),
                       row(.recentEpisodes, ["e1"]), row(.favorites, ["f1"])]
        var custom = HomeRowConfiguration(order: [.favorites, .recentMovies, .favorites],
                                          hidden: [.recentEpisodes], preferredGenres: ["Drama"])
        precondition(custom.visibleRows == [.favorites, .recentMovies, .continueWatching],
                     "Order is honoured, duplicates dropped, unknown shelves appended, hidden removed")
        precondition(HomeRowPlanner.rows(from: library, configuration: custom).map(\.kind)
                     == [.favorites, .recentMovies, .continueWatching])
        custom.restoreDefaults()
        precondition(custom == .standard && custom.visibleRows == HomeRowID.allCases, "Restore defaults")

        let saved = try? JSONEncoder().encode(HomeRowConfiguration(order: [.favorites], hidden: [.continueWatching],
                                                                   preferredGenres: []))
        let decoded = saved.flatMap { try? JSONDecoder().decode(HomeRowConfiguration.self, from: $0) }
        precondition(decoded?.visibleRows == [.favorites, .recentMovies, .recentEpisodes],
                     "A saved configuration round-trips and keeps shelves it did not list")
    }

    // MARK: Navigation

    static func homeNavigationTests() {
        let movie = item("m1")
        let series = item("s1", kind: .series)
        precondition(HomeNavigation.selectFromHome(.library(movie), on: []) == .library(movie),
                     "A Home item opens its library detail directly")
        precondition(HomeNavigation.selectFromHome(.confirmedSeries(series, scope: "A"), on: [])
                     == .confirmedSeries(series, scope: "A"))
        precondition(HomeNavigation.selectFromHome(.trending(title(.movie, 1)), on: []) == nil,
                     "Home's root never opens TMDB details")
        precondition(HomeNavigation.selectFromHome(.ranking(.movie), on: []) == nil, "Home has no rankings")
        precondition(HomeNavigation.selectFromHome(.library(movie), on: [.library(movie)]) == nil,
                     "A rapid second tap cannot double-push")
        precondition(HomeNavigation.selectFromHome(.library(item("")), on: []) == nil, "Invalid items never open")
    }

    static func discoverNavigationTests() {
        let film = title(.movie, 1)
        let show = title(.tv, 2)
        let series = item("series-2", kind: .series)
        let confirmed = TrendingAvailability.available(ConfirmedLibraryTitle(item: series, scope: "A"))

        precondition(DiscoverNavigation.select(.trending(film), on: [], base: [], known: nil, currentScope: "A")
                     == .trending(film), "An unchecked title opens TMDB details, which check availability")
        precondition(DiscoverNavigation.select(.trending(show), on: [], base: [], known: confirmed, currentScope: "A")
                     == .confirmedSeries(series, scope: "A"), "A series confirmed on this session opens directly")
        precondition(DiscoverNavigation.select(.trending(show), on: [], base: [], known: confirmed, currentScope: "B")
                     == .trending(show), "A match from another session is void")
        precondition(DiscoverNavigation.select(.trending(show), on: [], base: [], known: .unavailable,
                                               currentScope: "A") == .trending(show))
        let movieMatch = TrendingAvailability.available(ConfirmedLibraryTitle(item: item("m1"), scope: "A"))
        precondition(DiscoverNavigation.select(.trending(film), on: [], base: [], known: movieMatch, currentScope: "A")
                     == .trending(film), "Movies keep TMDB details, where confirmed ones get Play")
        precondition(DiscoverNavigation.select(.ranking(.tv), on: [], base: [], known: nil, currentScope: "A")
                     == .ranking(.tv), "Discover opens ranked lists")
        precondition(DiscoverNavigation.select(.trending(film), on: [.ranking(.movie)], base: [.ranking(.movie)],
                                               known: nil, currentScope: "A") == .trending(film),
                     "A title opens from its ranked list")
        precondition(DiscoverNavigation.select(.trending(film), on: [.trending(show)], base: [], known: nil,
                                               currentScope: "A") == nil, "A second tap is ignored")
    }

    /// Home and Discover each own a separate path; neither one's stack blocks the other.
    static func independentNavigationTests() {
        let movie = item("m1")
        let film = title(.movie, 1)
        var homePath: [HomeSelection] = []
        var discoverPath: [HomeSelection] = [.ranking(.movie), .trending(film)]

        if let next = HomeNavigation.selectFromHome(.library(movie), on: homePath) { homePath.append(next) }
        precondition(homePath == [.library(movie)], "Home opens while Discover has a deep stack")
        precondition(discoverPath == [.ranking(.movie), .trending(film)], "Opening on Home leaves Discover's stack")

        discoverPath.removeAll()
        if let next = DiscoverNavigation.select(.trending(film), on: discoverPath, base: [], known: nil,
                                                currentScope: "A") { discoverPath.append(next) }
        precondition(discoverPath == [.trending(film)], "Discover opens while Home has a pushed detail")
        precondition(homePath == [.library(movie)])
    }

    // MARK: Source guards for view wiring that has no pure seam

    private static func declaration(_ name: String, in source: String) -> String {
        guard let start = source.range(of: "\nstruct \(name): View {") else {
            preconditionFailure("\(name) not found")
        }
        let rest = source[start.upperBound...]
        let end = rest.range(of: "\nstruct ")?.lowerBound ?? rest.endIndex
        return String(rest[..<end])
    }

    static func sourceGuardTests() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let views = try String(contentsOf: root.appendingPathComponent("CubbieStreamPlayerLab/App/AppViews.swift"),
                               encoding: .utf8)
        let home = declaration("HomeView", in: views)
        for forbidden in ["warmTrendingAvailability", "TrendingModel", "TopTenRow", "trending.load",
                          "knownTrendingAvailability"] {
            precondition(!home.contains(forbidden), "Home must not reference \(forbidden)")
        }
        precondition(home.contains("HomeFeedPlanner.sections(rows: service.discoveryRows"),
                     "Home's shelves come from the library rows")
        precondition(!home.lowercased().contains("text(\"your libraries\")") && !home.contains("UnifiedHomeShelf"),
                     "Home must not mount a second library feed")
        precondition(home.components(separatedBy: "SiloFeedRow(").count == 2,
                     "Home uses one renderer for its planned shelves")
        precondition(home.contains(".task(id: runtime.catalogGeneration)") && home.contains("await runtime.homeCatalog()"),
                     "Catalog generation changes must reread the Home index")
        precondition(home.contains("HomeNavigation.selectFromHome"), "Home opens library titles only")

        let discover = declaration("DiscoverView", in: views)
        for required in ["TopTenRow(kind: .movie", "TopTenRow(kind: .tv", "TrendingModel()", "RankedTitleListView",
                         "client.search(query:", "SearchRecents", "TrendingRouteDestination"] {
            precondition(discover.contains(required), "Discover must contain \(required)")
        }
        precondition(!discover.contains("warmTrendingAvailability(for: trending"),
                     "Discover never warms whole trending shelves")

        let tabs = try String(contentsOf: root.appendingPathComponent("CubbieStreamPlayerLab/App/AppViewModel.swift"),
                              encoding: .utf8)
        precondition(tabs.contains("discover = \"Discover\"") && !tabs.contains("search = \"Search\""),
                     "Discover replaces the Search tab")
        precondition(views.contains("NavigationStack(path: $homePath)")
                     && views.contains("NavigationStack(path: $discoverPath)"),
                     "Home and Discover keep separate navigation paths")
    }
}
