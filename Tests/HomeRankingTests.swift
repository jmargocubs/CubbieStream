import CoreGraphics
import Foundation

@main
struct HomeRankingTests {
    private static func title(_ kind: TrendingKind, _ id: Int, genres: [Int]? = nil, year: Int? = 2025) -> TrendingTitle {
        TrendingTitle(kind: kind, tmdbID: id, title: "Title \(id)", year: year, overview: nil,
                      posterPath: "/p\(id).jpg", backdropPath: nil, genreIDs: genres)
    }

    static func main() throws {
        try rankingOrderTests()
        navigationTests()
        genreTests()
        layoutTests()
        print("HomeRankingTests passed")
    }

    // MARK: Ranked list keeps TMDB's exact order and identity

    static func rankingOrderTests() throws {
        let titles = (1...15).map { title(.movie, 900 - $0) }
        let rows = RankedListPresentation.rows(titles)
        precondition(rows.map(\.rank) == Array(1...15), "Ranks run 1 through 15")
        precondition(rows.map(\.title.tmdbID) == titles.map(\.tmdbID), "Rows keep TMDB's order, never re-sorted")
        precondition(rows.allSatisfy { $0.title.kind == .movie }, "Media type is preserved")
        precondition(Set(rows.map(\.id)).count == 15, "Row identity is the exact TMDB identity")

        precondition(RankedListPresentation.state(titleCount: 15, isLoading: true, isConfigured: true) == .list,
                     "Loaded titles stay on screen during a refresh")
        precondition(RankedListPresentation.state(titleCount: 0, isLoading: true, isConfigured: true) == .loading)
        if case .unavailable = RankedListPresentation.state(titleCount: 0, isLoading: false, isConfigured: true) {} else {
            preconditionFailure("An empty, finished load explains itself")
        }
        if case .unavailable = RankedListPresentation.state(titleCount: 0, isLoading: true, isConfigured: false) {} else {
            preconditionFailure("A build without TMDB never shows an endless spinner")
        }

        // Trending payloads carry genre IDs; lists cached before this change still decode.
        let body = #"{"results":[{"id":7,"title":"Seven","poster_path":"/7.jpg","release_date":"2024-01-01","genre_ids":[18,9648]}]}"#
        let parsed = try TMDBTrendingClient.parse(Data(body.utf8), kind: .movie, limit: 15)
        precondition(parsed.first?.genreIDs == [18, 9648], "Genre IDs are kept in TMDB's order")
        let legacy = #"{"kind":"tv","tmdbID":5,"title":"Old","posterPath":"/o.jpg"}"#
        let decoded = try JSONDecoder().decode(TrendingTitle.self, from: Data(legacy.utf8))
        precondition(decoded.tmdbID == 5 && decoded.genreIDs == nil, "A pre-genre disk cache still decodes")
        precondition(title(.tv, 1, genres: [18]) == title(.tv, 1, genres: nil), "Equality stays identity-only")
    }

    // MARK: Ranking navigation

    static func navigationTests() {
        let film = title(.movie, 1)
        let show = title(.tv, 2)
        precondition(HomeNavigation.select(.ranking(.movie), on: [], base: []) == .ranking(.movie),
                     "The heading opens the ranked list from Home")
        precondition(HomeNavigation.select(.trending(film), on: [.ranking(.movie)], base: [.ranking(.movie)])
                     == .trending(film), "A title opens from its ranked list")
        precondition(HomeNavigation.select(.trending(film), on: [.ranking(.movie), .trending(show)],
                                           base: [.ranking(.movie)]) == nil,
                     "A rapid second tap in the list cannot double-push")
        precondition(HomeNavigation.select(.trending(film), on: [.ranking(.movie)], base: []) == nil,
                     "Home's root cannot push while a list is open")
        precondition(HomeNavigation.select(.ranking(.tv), on: [.ranking(.movie)], base: [.ranking(.movie)]) == nil,
                     "Rankings never stack")
        precondition(HomeNavigation.select(.trending(title(.movie, 0)), on: [.ranking(.movie)],
                                           base: [.ranking(.movie)]) == nil, "Invalid titles never open")
        precondition(HomeNavigation.select(.trending(film), on: [.trending(show)], base: [.trending(show)]) == nil,
                     "Only Home and a ranked list may act as a base")

        precondition(HomeNavigation.canPushConfirmedSeries(for: show, on: [.trending(show)]))
        precondition(HomeNavigation.canPushConfirmedSeries(for: show, on: [.ranking(.tv), .trending(show)]),
                     "A series confirmed from the ranked list opens its library screen")
        precondition(!HomeNavigation.canPushConfirmedSeries(for: show, on: [.ranking(.tv)]))
        precondition(!HomeNavigation.canPushConfirmedSeries(for: show, on: [.trending(film)]),
                     "Only the title on screen can be swapped")
        let item = MediaItem(id: "series-2", title: "Show", subtitle: "", kind: .series, imageURL: nil, accent: "purple")
        precondition(!HomeNavigation.canPushConfirmedSeries(
            for: show, on: [.ranking(.tv), .trending(show), .confirmedSeries(item, scope: "A")]),
                     "A confirmed series is pushed once")
        precondition(TrendingKind.movie.heading == "Top 15 Trending Movies")
        precondition(TrendingKind.tv.heading == "Top 15 Trending TV Shows")
    }

    // MARK: Genres

    static func genreTests() {
        precondition(RankedListPresentation.genreLine(for: title(.movie, 1, genres: [28, 878, 53])) == "Action · Science Fiction",
                     "At most two genres, in TMDB's order")
        precondition(RankedListPresentation.genreLine(for: title(.tv, 1, genres: [10765, 18])) == "Sci-Fi & Fantasy · Drama",
                     "TV uses TMDB's TV genre list")
        precondition(TMDBGenre.name(10765, kind: .movie) == nil, "A TV-only genre is not named for a movie")
        precondition(RankedListPresentation.genreLine(for: title(.movie, 1, genres: [999_999])) == nil,
                     "Unknown IDs are skipped, never guessed")
        precondition(RankedListPresentation.genreLine(for: title(.movie, 1)) == nil)
        precondition(RankedListPresentation.detailLine(for: title(.movie, 1)) == "2025 · Movie")
        precondition(RankedListPresentation.detailLine(for: title(.tv, 1, year: nil)) == "TV Show")
    }

    // MARK: Hero and details chrome

    static func layoutTests() {
        let phone = HomeHeroLayout.height(width: 430, topInset: 59)
        precondition(phone > 600 && phone < 720, "iPhone 16 Plus gets a proportionally tall hero")
        precondition(HomeHeroLayout.height(width: 320, topInset: 20) >= 520, "Small phones keep a usable hero")
        precondition(HomeHeroLayout.height(width: 1024, topInset: 24) <= 664, "Wide windows don't get a TV-sized hero")
        precondition(HomeHeroLayout.contentBottomInset > HomeHeroLayout.indicatorBottomInset,
                     "Hero controls sit above the page dots")
        precondition(HomeHeroLayout.indicatorBottomInset > HomeHeroLayout.rowOverlap,
                     "The overlapping row never covers the page dots or controls")

        let hero: CGFloat = 619
        precondition(!DetailNavigationChrome.showsBar(offset: 0, heroHeight: hero, topInset: 59),
                     "The bar is clear over the artwork")
        precondition(DetailNavigationChrome.showsBar(offset: hero, heroHeight: hero, topInset: 59),
                     "The bar is solid once content scrolls beneath the back button")
        precondition(!DetailNavigationChrome.showsBar(offset: -40, heroHeight: hero, topInset: 59),
                     "Pulling down past the top never shows the bar")
    }
}
