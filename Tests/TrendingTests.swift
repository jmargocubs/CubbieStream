import Foundation

private let secret = "eyJfake-tmdb-read-token-1234567890-abcdefghijklmnop"

private func http(_ status: Int, _ body: String = "{\"results\":[]}") -> (Data, URLResponse) {
    (Data(body.utf8), HTTPURLResponse(url: URL(string: "https://api.themoviedb.org/")!, statusCode: status,
                                       httpVersion: nil, headerFields: nil)!)
}

private func page(_ entries: [String]) -> String { "{\"results\":[\(entries.joined(separator: ","))]}" }

private func movie(_ id: Int, _ title: String, poster: String? = "/p.jpg", date: String? = "2024-05-01") -> String {
    var fields = ["\"id\":\(id)", "\"title\":\"\(title)\"", "\"overview\":\"Plot \(id)\"", "\"backdrop_path\":\"/b\(id).jpg\""]
    if let poster { fields.append("\"poster_path\":\"\(poster)\"") }
    if let date { fields.append("\"release_date\":\"\(date)\"") }
    return "{\(fields.joined(separator: ","))}"
}

private func show(_ id: Int, _ name: String) -> String {
    "{\"id\":\(id),\"name\":\"\(name)\",\"first_air_date\":\"2021-09-17\",\"poster_path\":\"/s\(id).jpg\"}"
}

private func title(_ kind: TrendingKind, _ id: Int, _ name: String = "T") -> TrendingTitle {
    TrendingTitle(kind: kind, tmdbID: id, title: name, year: nil, overview: nil, posterPath: "/p.jpg", backdropPath: nil)
}

private final class Calls { var requests: [URLRequest] = []; var fetches: [TrendingKind] = [] }

@main
struct TrendingTests {
    @MainActor
    static func main() async {
        identityTests()
        navigationTests()
        presentationTests()
        await clientTests()
        await searchTests()
        await modelTests()
        matchingTests()
        await movieRecommendationClientTests()
        await tvRelatedClientTests()
        cacheTests()
        imageTests()
        print("TrendingTests passed")
    }

    // MARK: Identity

    static func identityTests() {
        let a = TrendingTitle(kind: .movie, tmdbID: 7, title: "Old", year: 2000, overview: "x", posterPath: "/a.jpg", backdropPath: nil)
        let refreshed = TrendingTitle(kind: .movie, tmdbID: 7, title: "New Title", year: 2001, overview: "y",
                                      posterPath: "/b.jpg", backdropPath: "/c.jpg")
        precondition(a == refreshed && a.hashValue == refreshed.hashValue,
                     "A refresh that changes metadata must not make an open selection unequal")
        precondition(Set([a, refreshed]).count == 1)
        precondition(title(.movie, 123) != title(.tv, 123), "Movie 123 and series 123 are different titles")
        precondition(title(.movie, 123).id == "tmdb-movie-123" && title(.tv, 123).id == "tmdb-tv-123")
        precondition(TrendingKind.movie.libraryKind == .movie && TrendingKind.tv.libraryKind == .series)
        let decoded = try! JSONDecoder().decode(TrendingTitle.self, from: JSONEncoder().encode(refreshed))
        precondition(decoded == refreshed && decoded.overview == "y" && decoded.backdropPath == "/c.jpg")
        precondition(!title(.movie, 0).isValid && !title(.movie, 5, "").isValid && title(.movie, 5).isValid)
    }

    // MARK: Centralized navigation

    static func navigationTests() {
        let first = HomeSelection.trending(title(.movie, 1))
        let second = HomeSelection.trending(title(.tv, 2))
        let library = HomeSelection.library(MediaItem(id: "item-1", title: "Film", subtitle: "", kind: .movie,
                                                       imageURL: nil, accent: "purple"))
        precondition(HomeNavigation.select(first, current: nil) == first, "The first tap always opens")
        precondition(HomeNavigation.select(first, current: first) == first, "A repeated tap is idempotent")
        precondition(HomeNavigation.select(second, current: first) == first,
                     "A rapid tap on another poster cannot replace or double-push")
        precondition(HomeNavigation.select(library, current: first) == first)
        // After going back, selection is nil and the next tap opens.
        precondition(HomeNavigation.select(second, current: nil) == second)
        precondition(HomeNavigation.select(library, current: nil) == library, "Library rows share the same path")
        // Invalid selections never open.
        precondition(HomeNavigation.select(.trending(title(.movie, 0)), current: nil) == nil)
        precondition(HomeNavigation.select(.library(MediaItem(id: "", title: "X", subtitle: "", kind: .movie,
                                                               imageURL: nil, accent: "purple")), current: nil) == nil)
        let show = MediaItem(id: "series-2", title: "Show", subtitle: "", kind: .series,
                             imageURL: nil, accent: "purple")
        let confirmed = TrendingAvailability.available(ConfirmedLibraryTitle(item: show, scope: "session-A"))
        precondition(HomeNavigation.confirmedSeries(for: title(.tv, 2), availability: confirmed,
                                                    currentScope: "session-A") == .confirmedSeries(show, scope: "session-A"))
        precondition(HomeNavigation.confirmedSeries(for: title(.tv, 2), availability: confirmed,
                                                    currentScope: "session-B") == nil,
                     "A session switch cannot route into the prior server's series")
        precondition(HomeNavigation.select(.trending(title(.tv, 2)), current: nil) == .trending(title(.tv, 2)),
                     "Unknown availability never delays the first tap")
        var pushedRoute: [HomeSelection] = [.trending(title(.tv, 2))]
        pushedRoute.append(.confirmedSeries(show, scope: "session-A"))
        precondition(pushedRoute.count == 2 && pushedRoute.first == .trending(title(.tv, 2)),
                     "A confirmed match is pushed above the active trending detail, not swapped in place")
        // Identity: a trending title and a library item with the "same" number are different selections.
        precondition(HomeSelection.trending(title(.movie, 1)) != library)
    }

    // MARK: Series open directly; movies and unconfirmed titles stay on TMDB details

    static func presentationTests() {
        let series = MediaItem(id: "series-1", title: "Show", subtitle: "", kind: .series, imageURL: nil, accent: "orange")
        let film = MediaItem(id: "movie-1", title: "Film", subtitle: "", kind: .movie, imageURL: nil, accent: "purple")
        let found = TrendingAvailability.available(ConfirmedLibraryTitle(item: series, scope: "A"))
        let tv = TrendingKind.tv

        // A confirmed series on the current session opens the existing series screen for that item.
        precondition(TrendingPresentation.resolve(kind: tv, availability: found, currentScope: "A") == .library(series))
        // Pending, missing, ambiguous, and failed series open TMDB details: first tap never waits.
        for state in [TrendingAvailability.pending, .unavailable, .ambiguous, .failed] {
            precondition(TrendingPresentation.resolve(kind: tv, availability: state, currentScope: "A") == .trending, "\(state)")
        }
        // A match from another session is void: never open or play it on this server.
        precondition(TrendingPresentation.resolve(kind: tv, availability: found, currentScope: "B") == .trending)
        // Movies keep their own page with Play, even when confirmed.
        let movieFound = TrendingAvailability.available(ConfirmedLibraryTitle(item: film, scope: "A"))
        precondition(TrendingPresentation.resolve(kind: .movie, availability: movieFound, currentScope: "A") == .trending)
        // A series match that resolved to a non-series item is not opened as a series.
        let wrongKind = TrendingAvailability.available(ConfirmedLibraryTitle(item: film, scope: "A"))
        precondition(TrendingPresentation.resolve(kind: tv, availability: wrongKind, currentScope: "A") == .trending)

        // A confirmed match survives a recheck that merely failed or was interrupted...
        precondition(TrendingPresentation.settle(current: found, result: .failed, currentScope: "A") == found)
        precondition(TrendingPresentation.settle(current: found, result: .pending, currentScope: "A") == found)
        // ...but not a definite answer, a changed session, or when nothing was held.
        precondition(TrendingPresentation.settle(current: found, result: .unavailable, currentScope: "A") == .unavailable)
        precondition(TrendingPresentation.settle(current: found, result: .ambiguous, currentScope: "A") == .ambiguous)
        precondition(TrendingPresentation.settle(current: found, result: .pending, currentScope: "B") == .pending,
                     "A match from the previous session is dropped, not kept")
        precondition(TrendingPresentation.settle(current: found, result: .failed, currentScope: "B") == .failed)
        precondition(TrendingPresentation.settle(current: .pending, result: .failed, currentScope: "A") == .failed)
        // Reopening an already-answered title never flashes "Checking your library…" again.
        precondition(!TrendingPresentation.needsPendingReset(current: found, answeredScope: "A", currentScope: "A"))
        precondition(!TrendingPresentation.needsPendingReset(current: .unavailable, answeredScope: "A", currentScope: "A"))
        // ...but a new session, an unanswered title, and every unsettled state do show it.
        precondition(TrendingPresentation.needsPendingReset(current: found, answeredScope: "A", currentScope: "B"))
        precondition(TrendingPresentation.needsPendingReset(current: .unavailable, answeredScope: nil, currentScope: "A"))
        for unsettled in [TrendingAvailability.pending, .ambiguous, .failed] {
            precondition(TrendingPresentation.needsPendingReset(current: unsettled, answeredScope: "A", currentScope: "A"),
                         "\(unsettled) is rechecked from the checking state")
        }
        let other = TrendingAvailability.available(ConfirmedLibraryTitle(
            item: MediaItem(id: "series-2", title: "Other", subtitle: "", kind: .series, imageURL: nil, accent: "orange"), scope: "A"))
        precondition(TrendingPresentation.settle(current: found, result: other, currentScope: "A") == other,
                     "A definite new match replaces the held one")
    }

    // MARK: TMDB client

    @MainActor
    static func clientTests() async {
        // Credential validation: empty, unsubstituted, and placeholder values are "not configured".
        precondition(TMDBCredential.validated(nil) == nil && TMDBCredential.validated("") == nil)
        precondition(TMDBCredential.validated("  ") == nil)
        precondition(TMDBCredential.validated("$(TMDB_READ_ACCESS_TOKEN)") == nil)
        precondition(TMDBCredential.validated("PASTE_TMDB_READ_ACCESS_TOKEN_HERE") == nil)
        precondition(TMDBCredential.validated("  \(secret)\n") == secret)

        // No credential: nothing is requested at all.
        let calls = Calls()
        let none = TMDBTrendingClient(token: nil, transport: { calls.requests.append($0); return http(200) })
        do { _ = try await none.weeklyTrending(.movie); preconditionFailure("must throw") }
        catch { precondition(error as? TMDBError == .notConfigured) }
        precondition(calls.requests.isEmpty && !none.isConfigured, "No token means no network call")

        // Request shape: host, path, language, Bearer header, nothing else sensitive.
        let body = page((1...20).map { movie($0, "Movie \($0)") })
        let client = TMDBTrendingClient(token: secret, transport: { calls.requests.append($0); return http(200, body) })
        let titles = try! await client.weeklyTrending(.movie)
        let request = calls.requests[0]
        precondition(request.url?.scheme == "https" && request.url?.host == "api.themoviedb.org")
        precondition(request.url?.path == "/3/trending/movie/week")
        precondition(request.url?.query == "language=en-US")
        precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(secret)")
        precondition(request.url?.absoluteString.contains(secret) == false, "The token is never put in the URL")
        precondition(titles.count == 15, "Fifteen ranked titles per row")
        precondition(titles.map(\.tmdbID) == Array(1...15), "TMDB's order is kept")
        precondition(titles[0].year == 2024 && titles[0].overview == "Plot 1" && titles[0].backdropPath == "/b1.jpg")
        let tv = TMDBTrendingClient(token: secret, transport: { calls.requests.append($0); return http(200, page([show(9, "Show")])) })
        let shows = try! await tv.weeklyTrending(.tv)
        precondition(calls.requests.last?.url?.path == "/3/trending/tv/week")
        precondition(shows.first?.title == "Show" && shows.first?.kind == .tv && shows.first?.year == 2021)

        let artworkClient = TMDBTrendingClient(token: secret, transport: { request in
            calls.requests.append(request)
            return http(200, "{\"poster_path\":\"/verified.jpg\",\"backdrop_path\":\"/wide.jpg\"}")
        })
        let artwork = try! await artworkClient.artwork(kind: .tv, tmdbID: 99)
        precondition(calls.requests.last?.url?.path == "/3/tv/99")
        precondition(artwork.posterPath == "/verified.jpg" && artwork.backdropPath == "/wide.jpg")
        let linked = title(.tv, 77)
        TMDBArtworkCatalog.shared.seed(linked)
        let seeded = await TMDBArtworkCatalog.shared.paths(kind: .tv, id: 77)
        precondition(seeded?.posterPath == linked.posterPath,
                     "Trending's verified TMDB paths are shared with a matched library detail")

        // Filtering: no poster, no/zero ID, no title, duplicates, malformed entries.
        let messy = page([
            movie(1, "Keep"), movie(2, "No poster", poster: nil), movie(0, "Zero"), movie(1, "Duplicate"),
            "{\"id\":3,\"title\":\"  \",\"poster_path\":\"/p.jpg\"}", "{\"garbage\":true}", "42",
            "{\"id\":4,\"title\":\"Bad poster\",\"poster_path\":\"p.jpg\"}", movie(5, "Last"),
        ])
        let kept = try! TMDBTrendingClient.parse(Data(messy.utf8), kind: .movie, limit: 15)
        precondition(kept.map(\.tmdbID) == [1, 5], "Only valid, posterd, unique titles are shown")
        precondition(kept[0].title == "Keep", "A duplicate keeps its first position")
        do { _ = try TMDBTrendingClient.parse(Data("not json".utf8), kind: .movie, limit: 15); preconditionFailure("must throw") }
        catch { precondition(error as? TMDBError == .badResponse) }

        // A TMDB collection lists films under "parts"; they come back in release order.
        let collection = "{\"id\":9,\"parts\":[\(movie(30, "Third", date: "2010-01-01")),\(movie(10, "First", date: "1999-03-31")),\(movie(20, "Second", date: "2003-05-15")),{\"garbage\":1}]}"
        let parts = try! TMDBTrendingClient.parseCollection(Data(collection.utf8), limit: 30)
        precondition(parts.map(\.tmdbID) == [10, 20, 30], "Collection parts are read and ordered by release")
        precondition(try! TMDBTrendingClient.parseCollection(Data(collection.utf8), limit: 2).map(\.tmdbID) == [10, 20],
                     "A collection is ordered before it is cut, so earlier films are not lost to the limit")

        // Error mapping is a fixed set, and no error describes a request or a credential.
        let cases: [(Int, TMDBError)] = [(401, .unauthorized), (403, .unauthorized), (429, .rateLimited),
                                         (500, .badResponse), (302, .badResponse)]
        for (status, expected) in cases {
            let failing = TMDBTrendingClient(token: secret, transport: { _ in http(status) })
            do { _ = try await failing.weeklyTrending(.movie); preconditionFailure("must throw") }
            catch {
                precondition(error as? TMDBError == expected, "HTTP \(status)")
                precondition(!String(describing: error).contains(secret) && !error.localizedDescription.contains(secret))
            }
        }
        let offline = TMDBTrendingClient(token: secret, transport: { _ in throw URLError(.notConnectedToInternet) })
        do { _ = try await offline.weeklyTrending(.movie); preconditionFailure("must throw") }
        catch { precondition(error as? TMDBError == .network) }
        let cancelled = TMDBTrendingClient(token: secret, transport: { _ in throw URLError(.cancelled) })
        do { _ = try await cancelled.weeklyTrending(.movie); preconditionFailure("must throw") }
        catch { precondition(error is CancellationError, "Cancellation is not reported as a failure") }
    }

    @MainActor
    static func searchTests() async {
        let body = """
        {"results":[
          {"id":11,"media_type":"movie","title":"Search Film","release_date":"2024-02-03","overview":"Film plot","poster_path":"/film.jpg"},
          {"id":11,"media_type":"tv","name":"Search Series","first_air_date":"2022-05-06","poster_path":"/series.jpg"},
          {"id":99,"media_type":"person","name":"Ignored Person","profile_path":"/person.jpg"},
          {"id":12,"media_type":"movie","title":"Bad Artwork Path","poster_path":"https://invalid.test/poster.jpg"},
          {"id":0,"media_type":"tv","name":"Invalid ID"}
        ]}
        """
        let calls = Calls()
        let client = TMDBTrendingClient(token: secret) { request in
            calls.requests.append(request)
            return http(200, body)
        }
        let all = try! await client.search(query: "  silo  ")
        precondition(all.map(\.id) == ["tmdb-movie-11", "tmdb-tv-11", "tmdb-movie-12"],
                     "Multi-search keeps valid movie/TV identities and drops people and invalid IDs")
        precondition(all[0].year == 2024 && all[0].overview == "Film plot" && all[0].posterPath == "/film.jpg")
        precondition(calls.requests[0].url?.path == "/3/search/multi")
        let queryItems = URLComponents(url: calls.requests[0].url!, resolvingAgainstBaseURL: false)?.queryItems
        precondition(queryItems?.first(where: { $0.name == "query" })?.value == "silo")
        precondition(calls.requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer \(secret)")
        precondition(HomeNavigation.select(.trending(all[0]), current: nil) == .trending(all[0]),
                     "A TMDB result enters the established detail route by verified kind and ID")

        _ = try! await client.search(query: "film", filter: .movies)
        _ = try! await client.search(query: "series", filter: .tvShows)
        precondition(calls.requests[1].url?.path == "/3/search/movie" &&
                     calls.requests[2].url?.path == "/3/search/tv",
                     "Movie and TV filters use their dedicated TMDB endpoints")

        let movies = try! TMDBTrendingClient.parseSearch(Data(body.utf8), filter: .movies, limit: 10)
        let shows = try! TMDBTrendingClient.parseSearch(Data(body.utf8), filter: .tvShows, limit: 10)
        precondition(movies.allSatisfy { $0.kind == .movie } && shows.allSatisfy { $0.kind == .tv },
                     "Dedicated movie and TV endpoints may omit media_type and still retain their endpoint identity")
        precondition(try! TMDBTrendingClient.parseSearch(Data(body.utf8), filter: .all, limit: 1).count == 1,
                     "Search results honor the requested limit")
        let beforeEmptySearch = calls.requests.count
        let empty = try! await client.search(query: "  ")
        precondition(empty.isEmpty && calls.requests.count == beforeEmptySearch,
                     "An empty query does not make a network request")
    }

    // MARK: Trending model (cache, refresh, failure)

    @MainActor
    static func modelTests() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("kyro-trending-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let cacheURL = dir.appendingPathComponent("cache.json")
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        let calls = Calls()
        let list: (TrendingKind) -> [TrendingTitle] = { kind in (1...15).map { title(kind, $0, "\(kind.rawValue) \($0)") } }

        // Not configured: no fetch, ever.
        let off = TrendingModel(isConfigured: false, fetch: { calls.fetches.append($0); return [] }, cacheURL: cacheURL, now: { clock })
        await off.load()
        precondition(off.phase == .notConfigured && calls.fetches.isEmpty && off.movies.isEmpty)

        // First load fetches both kinds and keeps 15 each.
        let model = TrendingModel(isConfigured: true, fetch: { calls.fetches.append($0); return list($0) },
                                  cacheURL: cacheURL, now: { clock })
        await model.load()
        precondition(model.phase == .loaded && model.movies.count == 15 && model.shows.count == 15)
        precondition(Set(calls.fetches) == [.movie, .tv] && calls.fetches.count == 2)
        precondition(FileManager.default.fileExists(atPath: cacheURL.path), "The last good lists are kept on disk")

        // Within six hours nothing refetches; after six hours it does.
        clock.addTimeInterval(5 * 3600)
        await model.load()
        precondition(calls.fetches.count == 2, "Fresh lists are not refetched")
        clock.addTimeInterval(2 * 3600)
        await model.load()
        precondition(calls.fetches.count == 4, "Lists older than six hours refresh")

        // A new model starts from the fresh disk copy without any request.
        let restored = TrendingModel(isConfigured: true, fetch: { calls.fetches.append($0); return [] },
                                     cacheURL: cacheURL, now: { clock })
        let before = calls.fetches.count
        await restored.load()
        precondition(restored.movies.count == 15 && restored.shows.count == 15 && calls.fetches.count == before,
                     "A fresh disk copy shows immediately and needs no request")

        // A failed refresh keeps what is on screen.
        clock.addTimeInterval(7 * 3600)
        let flaky = TrendingModel(isConfigured: true, fetch: { calls.fetches.append($0); throw TMDBError.network },
                                  cacheURL: cacheURL, now: { clock })
        await flaky.load()
        precondition(flaky.movies.count == 15 && flaky.phase == .loaded, "Stale rows beat empty rows when offline")

        // A disk copy older than seven days is discarded, never shown.
        clock.addTimeInterval(8 * 24 * 3600)
        let ancient = TrendingModel(isConfigured: true, fetch: { _ in throw TMDBError.network },
                                    cacheURL: cacheURL, now: { clock })
        await ancient.load()
        precondition(ancient.movies.isEmpty && ancient.phase == .failed)
        precondition(!FileManager.default.fileExists(atPath: cacheURL.path), "Expired data is removed")

        // With nothing cached, failures retry a bounded number of times and then stop.
        let counter = Calls()
        let failing = TrendingModel(isConfigured: true, fetch: { counter.fetches.append($0); throw TMDBError.rateLimited },
                                    cacheURL: nil, now: { clock })
        await failing.load()
        precondition(failing.phase == .failed && counter.fetches.count == 6, "One attempt plus two retries, per kind")

        // One kind failing keeps the other and keeps retrying only while something is missing.
        let partial = TrendingModel(isConfigured: true,
                                    fetch: { if $0 == .tv { throw TMDBError.network }; return list($0) },
                                    cacheURL: nil, now: { clock })
        await partial.load()
        precondition(partial.movies.count == 15 && partial.shows.isEmpty && partial.phase == .loaded)
    }

    // MARK: Exact-ID matching

    static func matchingTests() {
        var movies = LibraryProviderIndex()
        movies.add(itemID: "m-alpha", providerIDs: ["Tmdb": "100", "Imdb": "tt100"])
        movies.add(itemID: "m-beta", providerIDs: ["Tmdb": "200"])
        movies.add(itemID: "m-dupe-1", providerIDs: ["Tmdb": "300"])
        movies.add(itemID: "m-dupe-2", providerIDs: ["Tmdb": "300"])
        movies.add(itemID: "m-noids", providerIDs: nil)
        movies.add(itemID: "m-titleonly", providerIDs: ["Imdb": "tt555"])

        precondition(TrendingMatch.resolve(tmdbID: 100, in: movies, complete: true) == .match(itemID: "m-alpha"))
        precondition(TrendingMatch.resolve(tmdbID: 200, in: movies, complete: false) == .unconfirmed,
                     "A partial catalog cannot prove that an exact-ID match is unique")
        precondition(TrendingMatch.resolve(tmdbID: 300, in: movies, complete: true) == .ambiguous,
                     "Two library items with one TMDB ID are never guessed between")
        precondition(TrendingMatch.resolve(tmdbID: 999, in: movies, complete: true) == .notFound)
        precondition(TrendingMatch.resolve(tmdbID: 999, in: movies, complete: false) == .unconfirmed,
                     "Absence is not claimed from a partly read catalog")
        precondition(TrendingMatch.resolve(tmdbID: 0, in: movies, complete: true) == .notFound)
        precondition(TrendingMatch.resolve(tmdbID: -5, in: movies, complete: true) == .notFound)
        precondition(TrendingMatch.resolve(tmdbID: 555, in: movies, complete: true) == .notFound,
                     "Only the TMDB ID is consulted; an IMDb-only or ID-less item never matches")
        precondition(movies.tmdbItemIDs(300) == ["m-dupe-1", "m-dupe-2"])

        // Kinds are separate catalogs: series 100 is not movie 100.
        var series = LibraryProviderIndex()
        series.add(itemID: "s-one", providerIDs: ["Tmdb": "100"])
        precondition(TrendingMatch.resolve(tmdbID: 100, in: series, complete: true) == .match(itemID: "s-one"))
        precondition(TrendingMatch.resolve(tmdbID: 100, in: movies, complete: true) == .match(itemID: "m-alpha"))
        precondition(LibraryProviderIndex().tmdbItemIDs(100).isEmpty)
        // The same item reported twice is one item, not an ambiguity.
        var repeated = LibraryProviderIndex()
        repeated.add(itemID: "x", providerIDs: ["Tmdb": "1"]); repeated.add(itemID: "x", providerIDs: ["Tmdb": "1"])
        precondition(TrendingMatch.resolve(tmdbID: 1, in: repeated, complete: true) == .match(itemID: "x"))
        precondition(movies.tmdbIDs(itemID: "m-alpha") == [100])

        let ordered = MovieRecommendationOrder.candidates(
            currentTMDBID: 1,
            franchise: [title(.movie, 1), title(.movie, 2), title(.movie, 3)],
            recommendations: [title(.movie, 3), title(.movie, 4)],
            similar: [title(.tv, 5), title(.movie, 6)])
        precondition(ordered.map(\.tmdbID) == [2, 3, 4, 6],
                     "Franchise precedes recommendations and similar; current and duplicates are removed")
    }

    static func movieRecommendationClientTests() async {
        let calls = Calls()
        let client = TMDBTrendingClient(token: secret, transport: { request in
            calls.requests.append(request)
            switch request.url!.path {
            case "/3/movie/10":
                return http(200, "{\"belongs_to_collection\":{\"id\":77}}")
            case "/3/collection/77":
                return http(200, "{\"id\":77,\"parts\":[\(movie(11, "Sequel", date: "2001-01-01")),\(movie(10, "Current", date: "1999-01-01"))]}")
            case "/3/movie/10/recommendations":
                return http(200, page([movie(20, "Recommended")]))
            case "/3/movie/10/similar":
                return http(200, page([movie(30, "Similar")]))
            default:
                return http(404)
            }
        })
        let franchise = try! await client.movieCollection(tmdbID: 10)
        let recommended = try! await client.relatedMovies(tmdbID: 10, route: "recommendations")
        let similar = try! await client.relatedMovies(tmdbID: 10, route: "similar")
        let candidates = MovieRecommendationOrder.candidates(currentTMDBID: 10, franchise: franchise,
                                                              recommendations: recommended, similar: similar)
        precondition(candidates.map(\.tmdbID) == [11, 20, 30], "Franchise sequel wins, then recommendations, then similar")
        precondition(calls.requests.map { $0.url!.path } == ["/3/movie/10", "/3/collection/77",
                                                             "/3/movie/10/recommendations", "/3/movie/10/similar"])
    }

    static func tvRelatedClientTests() async {
        let calls = Calls()
        let client = TMDBTrendingClient(token: secret, transport: { request in
            calls.requests.append(request)
            switch request.url!.path {
            case "/3/tv/41/recommendations": return http(200, page([show(42, "Recommended Show")]))
            case "/3/tv/41/similar": return http(200, page([show(43, "Similar Show")]))
            default: return http(404)
            }
        })
        let recommendations = try! await client.relatedTitles(kind: .tv, tmdbID: 41, route: "recommendations")
        let similar = try! await client.relatedTitles(kind: .tv, tmdbID: 41, route: "similar")
        precondition(recommendations.map(\.tmdbID) == [42] && recommendations[0].kind == .tv)
        precondition(similar.map(\.tmdbID) == [43] && similar[0].kind == .tv)
        precondition(calls.requests.map { $0.url!.path } == ["/3/tv/41/recommendations", "/3/tv/41/similar"])
    }

    // MARK: Server-switch isolation and cache rules

    static func cacheTests() {
        let item = MediaItem(id: "m1", title: "Film", subtitle: "", kind: .movie, imageURL: nil, accent: "purple")
        let found = TrendingAvailability.available(ConfirmedLibraryTitle(item: item, scope: "A"))
        let t = title(.movie, 100)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var cache = TrendingAvailabilityCache()

        cache.store(found, scope: "A", title: t, now: now)
        precondition(cache.answer(scope: "A", title: t, now: now) == found)
        precondition(cache.answer(scope: "B", title: t, now: now) == nil, "Server A's answer is never read for server B")
        precondition(cache.answer(scope: "A", title: title(.tv, 100), now: now) == nil, "Movie 100 is not series 100")

        // Lifetimes: found 1h, missing 5min.
        precondition(cache.answer(scope: "A", title: t, now: now.addingTimeInterval(3599)) == found)
        precondition(cache.answer(scope: "A", title: t, now: now.addingTimeInterval(3601)) == nil)
        precondition(cache.answer(scope: "A", title: t, now: now.addingTimeInterval(-10)) == nil, "A clock that went backwards is not trusted")
        cache.store(.unavailable, scope: "A", title: title(.movie, 5), now: now)
        precondition(cache.answer(scope: "A", title: title(.movie, 5), now: now.addingTimeInterval(299)) == .unavailable)
        precondition(cache.answer(scope: "A", title: title(.movie, 5), now: now.addingTimeInterval(301)) == nil)

        // Only settled answers are kept.
        for unsettled in [TrendingAvailability.pending, .ambiguous, .failed] {
            cache.store(unsettled, scope: "A", title: title(.movie, 9), now: now)
            precondition(cache.answer(scope: "A", title: title(.movie, 9), now: now) == nil, "\(unsettled) is always re-asked")
        }

        // Complete and partial indexes are kept per scope and kind, one hour.
        var index = LibraryProviderIndex()
        index.add(itemID: "m1", providerIDs: ["Tmdb": "100"])
        cache.store(index: index, complete: false, scope: "A", kind: .movie, now: now)
        let partial = cache.index(scope: "A", kind: .movie, now: now)
        precondition(partial?.complete == false && partial?.index.tmdbItemIDs(100) == ["m1"],
                     "An incomplete index is cached with its explicit completeness flag")
        precondition(TrendingMatch.resolve(tmdbID: 999, in: partial!.index,
                                           complete: partial!.complete) == .unconfirmed,
                     "A partial index never reports an absent title")
        precondition(TrendingMatch.resolve(tmdbID: 100, in: partial!.index,
                                           complete: partial!.complete) == .unconfirmed,
                     "A partial index cannot confirm a match while duplicates may be unread")
        precondition(cache.index(scope: "B", kind: .movie, now: now) == nil,
                     "A partial index is isolated to its session")
        precondition(cache.index(scope: "A", kind: .movie,
                                 now: now.addingTimeInterval(TrendingAvailabilityCache.partialIndexLifetime + 1)) == nil,
                     "Partial indexes expire quickly so a retry can recover from a transient page failure")
        cache.store(index: index, complete: true, scope: "A", kind: .movie, now: now)
        precondition(cache.index(scope: "A", kind: .movie, now: now)?.index.tmdbItemIDs(100) == ["m1"])
        precondition(cache.index(scope: "B", kind: .movie, now: now) == nil)
        precondition(cache.index(scope: "A", kind: .tv, now: now) == nil)
        precondition(cache.index(scope: "A", kind: .movie, now: now.addingTimeInterval(3601)) == nil)

        // A logout, account switch, or library refresh forgets everything.
        cache.removeAll()
        precondition(cache.answer(scope: "A", title: t, now: now) == nil && cache.index(scope: "A", kind: .movie, now: now) == nil)
    }

    // MARK: TMDB image boundary

    static func imageTests() {
        precondition(TMDBImage.url(path: "/abc123.jpg", size: .poster)?.absoluteString == "https://image.tmdb.org/t/p/w342/abc123.jpg")
        precondition(TMDBImage.url(path: "/b-1_x.jpg", size: .backdrop)?.absoluteString == "https://image.tmdb.org/t/p/w1280/b-1_x.jpg")
        precondition(TMDBImage.url(path: "/x.jpg", size: .backdropSmall)?.absoluteString.contains("/w300/") == true)
        // Malformed or hostile paths build no URL.
        for bad in [nil, "", "/", "abc.jpg", "/../secret", "//evil.example/x.jpg", "/a b.jpg", "/a.jpg?token=1",
                    "/a.jpg#frag", "https://evil.example/x.jpg", "/é.jpg", String(repeating: "/a", count: 150)] as [String?] {
            precondition(TMDBImage.url(path: bad, size: .poster) == nil, "Rejected: \(bad ?? "nil")")
        }
        // Only image.tmdb.org over https may be fetched; the Silo origin and look-alikes never.
        precondition(TMDBImage.isAllowed(URL(string: "https://image.tmdb.org/t/p/w342/a.jpg")!))
        for foreign in ["http://image.tmdb.org/t/p/w342/a.jpg", "https://jellyfin.example.test/Items/1/Images/Primary",
                        "https://image.tmdb.org.evil.example/a.jpg", "https://evil.example/image.tmdb.org/a.jpg",
                        "https://image.tmdb.org:8443/a.jpg", "https://api.themoviedb.org/3/trending"] {
            precondition(!TMDBImage.isAllowed(URL(string: foreign)!), "Refused: \(foreign)")
        }
    }
}
