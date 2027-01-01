import Foundation

@main
struct HomeDiscoverTests {
    private static func item(_ id: String, kind: MediaKind = .movie) -> MediaItem {
        MediaItem(id: id, title: "Item \(id)", subtitle: "", kind: kind, imageURL: nil, accent: "purple")
    }


    private static func title(_ kind: TrendingKind, _ id: Int) -> TrendingTitle {
        TrendingTitle(kind: kind, tmdbID: id, title: "Title \(id)", year: 2025, overview: nil,
                      posterPath: "/p\(id).jpg", backdropPath: nil)
    }

    static func main() throws {
        homeNavigationTests()
        discoverNavigationTests()
        independentNavigationTests()
        try sourceGuardTests()
        print("HomeDiscoverTests passed")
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
        let homeViews = try String(contentsOf: root.appendingPathComponent("CubbieStreamPlayerLab/App/HayReelHomeView.swift"),
                                   encoding: .utf8)
        let home = declaration("HomeView", in: homeViews)
        for forbidden in ["discoveryRows", "nextUpEpisodes", "nativeHome()", "indexedHomeShelves", "TopTenRow"] {
            precondition(!home.contains(forbidden), "Universal Home must not reference \(forbidden)")
        }
        precondition(home.contains("model.rooms.visibleRows(preferences: preferences, populated: populated)"))
        precondition(home.contains("runtime.homeActivity(for:") && home.contains("runtime.universalHomeCatalog()"))
        let runtime = try String(contentsOf: root.appendingPathComponent("CubbieStreamPlayerLab/Services/UnifiedLibraryRuntime.swift"),
                                 encoding: .utf8)
        precondition(runtime.contains("self.universalHomeSignals(onPartial:") && runtime.contains("self.universalHomeLatest()"),
                     "Coalesced Home activity still reads provider-neutral signals and latest titles")
        precondition(home.contains("runtime.playbackSource(for: availability)"))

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
