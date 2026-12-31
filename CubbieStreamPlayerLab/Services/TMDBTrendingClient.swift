import Foundation

/// The TMDB read-access token baked into this private IPA through Config/Secrets.xcconfig. It is
/// extractable from the app bundle and must be treated as such: it is used only as a Bearer
/// credential for api.themoviedb.org, and never logged, shown, or sent anywhere else.
enum TMDBCredential {
    static let infoKey = "TMDBReadAccessToken"

    static func token(from bundle: Bundle = .main) -> String? {
        validated(bundle.object(forInfoDictionaryKey: infoKey) as? String)
    }

    /// Empty, unsubstituted (`$(...)`), and template-placeholder values all mean "not configured".
    static func validated(_ raw: String?) -> String? {
        guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty,
              !value.hasPrefix("$("), !value.hasPrefix("PASTE_TMDB") else { return nil }
        return value
    }
}

/// A fixed set of failures. Nothing here carries a URL, a header, or a system error message, so
/// no description of a failed request can contain the credential.
enum TMDBError: Error, Equatable {
    case notConfigured
    case unauthorized
    case rateLimited
    case network
    case badResponse
}

struct TMDBTrendingClient {
    typealias Transport = (URLRequest) async throws -> (Data, URLResponse)

    static let host = "api.themoviedb.org"
    static let listSize = 15

    private let token: String?
    private let transport: Transport

    init(token: String? = TMDBCredential.token(), transport: @escaping Transport = TMDBTransport.live) {
        self.token = token
        self.transport = transport
    }

    var isConfigured: Bool { token != nil }

    /// This week's trending titles for one kind, at most `limit`, in TMDB's order. With no
    /// credential nothing is requested at all.
    func weeklyTrending(_ kind: TrendingKind, limit: Int = TMDBTrendingClient.listSize) async throws -> [TrendingTitle] {
        try await weeklyTrendingPage(kind, page: 1, limit: limit)
    }

    func weeklyTrending(_ kind: TrendingKind, limit: Int, pageCount: Int, requiresPoster: Bool = true) async throws -> [TrendingTitle] {
        var result: [TrendingTitle] = []
        var ids = Set<Int>()
        for page in 1...max(1, min(pageCount, 5)) {
            let remaining = limit - result.count
            if remaining <= 0 { break }
            let titles = try await weeklyTrendingPage(kind, page: page, limit: remaining, requiresPoster: requiresPoster)
            result += titles.filter { ids.insert($0.tmdbID).inserted }
            if titles.isEmpty { break }
        }
        return result
    }

    private func weeklyTrendingPage(_ kind: TrendingKind, page: Int, limit: Int, requiresPoster: Bool = true) async throws -> [TrendingTitle] {
        guard let token else { throw TMDBError.notConfigured }
        var components = URLComponents()
        components.scheme = "https"
        components.host = Self.host
        components.path = "/3/trending/\(kind.rawValue)/week"
        components.queryItems = [URLQueryItem(name: "language", value: "en-US")]
        if page > 1 { components.queryItems?.append(URLQueryItem(name: "page", value: String(page))) }
        guard let url = components.url else { throw TMDBError.badResponse }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data: Data
        let response: URLResponse
        let operation = "trending-\(kind.rawValue) page=\(page)"
        do { (data, response) = try await homeTransport(request, operation: operation) }
        catch is CancellationError { throw CancellationError() }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        catch { throw TMDBError.network }
        guard let http = response as? HTTPURLResponse else { throw TMDBError.badResponse }
        switch http.statusCode {
        case 200..<300: break
        case 401, 403: throw TMDBError.unauthorized
        case 429: throw TMDBError.rateLimited
        default: throw TMDBError.badResponse
        }
        do {
            let titles = try Self.parse(data, kind: kind, limit: limit, requiresPoster: requiresPoster)
            ArtworkDiagnostics.recordHomeRequest("tmdb \(operation) decoded=\(titles.count)")
            return titles
        } catch {
            ArtworkDiagnostics.recordHomeRequest("tmdb \(operation) decode-failed")
            throw error
        }
    }

    func artwork(kind: TrendingKind, tmdbID: Int) async throws -> TMDBArtworkPaths {
        guard tmdbID > 0, let token else { throw token == nil ? TMDBError.notConfigured : TMDBError.badResponse }
        var components = URLComponents()
        components.scheme = "https"; components.host = Self.host
        components.path = "/3/\(kind.rawValue == "tv" ? "tv" : "movie")/\(tmdbID)"
        components.queryItems = [URLQueryItem(name: "language", value: "en-US")]
        guard let url = components.url else { throw TMDBError.badResponse }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data: Data
        let response: URLResponse
        do { (data, response) = try await transport(request) }
        catch is CancellationError { throw CancellationError() }
        catch { throw TMDBError.network }
        guard let http = response as? HTTPURLResponse else { throw TMDBError.badResponse }
        guard (200..<300).contains(http.statusCode) else { throw http.statusCode == 429 ? TMDBError.rateLimited : TMDBError.badResponse }
        guard let entry = try? JSONDecoder().decode(ArtworkEntry.self, from: data) else { throw TMDBError.badResponse }
        return TMDBArtworkPaths(posterPath: entry.poster_path, backdropPath: entry.backdrop_path)
    }

    /// Cast and profile paths from the credits attached to an exact TMDB movie or TV identity.
    func credits(kind: TrendingKind, tmdbID: Int) async throws -> [TMDBCastMember] {
        guard tmdbID > 0, let token else { throw token == nil ? TMDBError.notConfigured : TMDBError.badResponse }
        var components = URLComponents()
        components.scheme = "https"; components.host = Self.host
        components.path = "/3/\(kind == .tv ? "tv" : "movie")/\(tmdbID)/credits"
        components.queryItems = [URLQueryItem(name: "language", value: "en-US")]
        guard let url = components.url else { throw TMDBError.badResponse }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data: Data
        let response: URLResponse
        do { (data, response) = try await transport(request) }
        catch is CancellationError { throw CancellationError() }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        catch { throw TMDBError.network }
        guard let http = response as? HTTPURLResponse else { throw TMDBError.badResponse }
        switch http.statusCode {
        case 200..<300: break
        case 401, 403: throw TMDBError.unauthorized
        case 429: throw TMDBError.rateLimited
        default: throw TMDBError.badResponse
        }
        guard let page = try? JSONDecoder().decode(CreditsPage.self, from: data) else { throw TMDBError.badResponse }
        var seen = Set<Int>()
        let members: [TMDBCastMember] = page.cast.compactMap(\.value).compactMap { entry -> TMDBCastMember? in
            guard let id = entry.id, id > 0,
                  let name = entry.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
                  seen.insert(id).inserted else { return nil }
            return TMDBCastMember(id: id, name: name,
                                  role: entry.character?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
                                  profilePath: entry.profile_path.flatMap { $0.hasPrefix("/") ? $0 : nil })
        }
        return Array(members.prefix(30))
    }

    struct Trailer: Identifiable, Equatable, Sendable {
        let id: String
        let name: String
        let youtubeKey: String
        var url: URL? { URL(string: "https://www.youtube.com/watch?v=\(youtubeKey)") }
        var thumbnailURL: URL? { URL(string: "https://img.youtube.com/vi/\(youtubeKey)/hqdefault.jpg") }
    }

    /// Official YouTube trailers/teasers for an exact TMDB identity.
    func trailers(kind: TrendingKind, tmdbID: Int) async throws -> [Trailer] {
        guard tmdbID > 0, let token else { throw token == nil ? TMDBError.notConfigured : TMDBError.badResponse }
        var components = URLComponents()
        components.scheme = "https"; components.host = Self.host
        components.path = "/3/\(kind == .tv ? "tv" : "movie")/\(tmdbID)/videos"
        components.queryItems = [URLQueryItem(name: "language", value: "en-US")]
        guard let url = components.url else { throw TMDBError.badResponse }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data: Data
        let response: URLResponse
        do { (data, response) = try await transport(request) }
        catch is CancellationError { throw CancellationError() }
        catch { throw TMDBError.network }
        guard let http = response as? HTTPURLResponse else { throw TMDBError.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw http.statusCode == 429 ? TMDBError.rateLimited : TMDBError.badResponse
        }
        struct Page: Decodable { let results: [Entry]? }
        struct Entry: Decodable {
            let id: String?; let key: String?; let name: String?
            let site: String?; let type: String?; let official: Bool?
        }
        guard let page = try? JSONDecoder().decode(Page.self, from: data) else { throw TMDBError.badResponse }
        let trailers = (page.results ?? []).compactMap { entry -> Trailer? in
            guard entry.site == "YouTube", let key = entry.key, !key.isEmpty,
                  ["Trailer", "Teaser"].contains(entry.type ?? "") else { return nil }
            return Trailer(id: entry.id ?? key, name: entry.name ?? "Trailer", youtubeKey: key)
        }
        return Array(trailers.prefix(8))
    }

    /// Every episode still in one season of a verified TMDB series, keyed by episode number, from a
    /// single request. Episodes without a still are absent. A season TMDB doesn't have (404) is an
    /// empty answer, not a failure; network and server errors throw so callers can retry.
    func seasonStills(seriesID: Int, seasonNumber: Int) async throws -> [Int: String] {
        guard seriesID > 0, seasonNumber >= 0, let token else {
            throw token == nil ? TMDBError.notConfigured : TMDBError.badResponse
        }
        var components = URLComponents()
        components.scheme = "https"; components.host = Self.host
        components.path = "/3/tv/\(seriesID)/season/\(seasonNumber)"
        components.queryItems = [URLQueryItem(name: "language", value: "en-US")]
        guard let url = components.url else { throw TMDBError.badResponse }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data: Data
        let response: URLResponse
        do { (data, response) = try await transport(request) }
        catch is CancellationError { throw CancellationError() }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        catch { throw TMDBError.network }
        guard let http = response as? HTTPURLResponse else { throw TMDBError.badResponse }
        switch http.statusCode {
        case 200..<300: break
        case 404: return [:]
        case 401, 403: throw TMDBError.unauthorized
        case 429: throw TMDBError.rateLimited
        default: throw TMDBError.badResponse
        }
        guard let season = try? JSONDecoder().decode(SeasonEntry.self, from: data) else {
            throw TMDBError.badResponse
        }
        var stills: [Int: String] = [:]
        for episode in (season.episodes ?? []).compactMap(\.value) {
            guard let number = episode.episode_number, number > 0,
                  let still = episode.still_path, still.hasPrefix("/"), stills[number] == nil else { continue }
            stills[number] = still
        }
        return stills
    }

    /// Cast plus the directors, writers, and creators attached to one exact TMDB title.
    func titleCredits(kind: TrendingKind, tmdbID: Int) async throws -> TMDBTitleCredits {
        guard tmdbID > 0 else { throw TMDBError.badResponse }
        let path: String
        var query = [URLQueryItem(name: "language", value: "en-US")]
        if kind == .tv {
            path = "/3/tv/\(tmdbID)"
            query.append(URLQueryItem(name: "append_to_response", value: "credits"))
        } else {
            path = "/3/movie/\(tmdbID)/credits"
        }
        let data = try await authorizedData(path: path, query: query)
        guard let credits = TMDBPersonDecoding.titleCredits(from: data) else { throw TMDBError.badResponse }
        return credits
    }

    /// Biography, portrait, external IMDb id, and combined movie/TV credits for one person.
    func person(id: Int) async throws -> TMDBPersonRecord {
        guard id > 0 else { throw TMDBError.badResponse }
        let data = try await authorizedData(path: "/3/person/\(id)", query: [
            URLQueryItem(name: "language", value: "en-US"),
            URLQueryItem(name: "append_to_response", value: "combined_credits,external_ids")
        ])
        guard let record = TMDBPersonDecoding.person(from: data, expectedID: id) else { throw TMDBError.badResponse }
        return record
    }

    func subscriptionServices(kind: TrendingKind, id: Int, region: String) async throws -> [HomeStreamingService] {
        let operation = "watch-providers-\(kind.rawValue)"
        let data = try await authorizedData(path: "/3/\(kind.rawValue)/\(id)/watch/providers", query: [], homeOperation: operation)
        do {
            let services = try HomeStreamingService.decode(data, region: region)
            ArtworkDiagnostics.recordHomeRequest("tmdb \(operation) decoded=\(services.count)")
            return services
        } catch {
            ArtworkDiagnostics.recordHomeRequest("tmdb \(operation) decode-failed")
            throw error
        }
    }

    /// A bounded regional candidate feed, not proof of per-title subscription availability.
    func homeStreamingCandidates(_ kind: TrendingKind, region: String) async throws -> [TrendingTitle] {
        var results: [TrendingTitle] = []
        var seen = Set<Int>()
        for page in 1...3 {
            let data = try await authorizedData(path: "/3/discover/\(kind.rawValue)", query: [
                URLQueryItem(name: "watch_region", value: region),
                URLQueryItem(name: "with_watch_providers", value: HomeStreamingService.order.map(String.init).joined(separator: "|")),
                URLQueryItem(name: "with_watch_monetization_types", value: "flatrate"),
                URLQueryItem(name: "sort_by", value: "popularity.desc"),
                URLQueryItem(name: "include_adult", value: "false"),
                URLQueryItem(name: "page", value: String(page))
            ], homeOperation: "regional-discover-\(kind.rawValue) page=\(page)")
            let titles = try Self.parse(data, kind: kind, limit: 20, requiresPoster: false)
            results += titles.filter { seen.insert($0.tmdbID).inserted }
            if titles.isEmpty { break }
        }
        return results
    }

    func serviceLibraryPage(_ query: HomeServicePageQuery) async throws -> HomeServicePage {
        var filters: [URLQueryItem] = [
            .init(name: "watch_region", value: query.region),
            .init(name: "with_watch_providers", value: HomeStreamingService.providerFilter(query.service)),
            .init(name: "with_watch_monetization_types", value: "flatrate"),
            .init(name: "sort_by", value: "popularity.desc"),
            .init(name: "include_adult", value: "false"),
            .init(name: "page", value: String(query.page))
        ]
        if let years = query.years {
            let field = query.kind == .movie ? "primary_release_date" : "first_air_date"
            filters += [.init(name: "\(field).gte", value: "\(years.lowerBound)-01-01"),
                        .init(name: "\(field).lte", value: "\(years.upperBound)-12-31")]
        }
        let data = try await authorizedData(path: "/3/discover/\(query.kind.rawValue)", query: filters,
                                            homeOperation: "service-discover-\(query.kind.rawValue) page=\(query.page)")
        struct Response: Decodable {
            struct Result: Decodable { let id: Int? }
            let total_pages: Int
            let results: [Result]
        }
        let response = try JSONDecoder().decode(Response.self, from: data)
        return HomeServicePage(ids: response.results.compactMap(\.id).filter { $0 > 0 }, totalPages: response.total_pages)
    }

    private func homeTransport(_ request: URLRequest, operation: String) async throws -> (Data, URLResponse) {
        guard ArtworkDiagnostics.isEnabled else { return try await transport(request) }
        let start = ProcessInfo.processInfo.systemUptime
        do {
            let result = try await transport(request)
            ArtworkDiagnostics.recordHomeRequest("tmdb \(operation) status=\((result.1 as? HTTPURLResponse)?.statusCode ?? 0) ms=\(ArtworkDiagnostics.milliseconds(since: start))")
            return result
        } catch {
            let cancelled = error is CancellationError || (error as? URLError)?.code == .cancelled
            ArtworkDiagnostics.recordHomeRequest("tmdb \(operation) outcome=\(cancelled ? "cancelled" : "transport-failed") ms=\(ArtworkDiagnostics.milliseconds(since: start))")
            throw error
        }
    }

    private func authorizedData(path: String, query: [URLQueryItem], homeOperation: String? = nil) async throws -> Data {
        guard let token else { throw TMDBError.notConfigured }
        var components = URLComponents()
        components.scheme = "https"
        components.host = Self.host
        components.path = path
        components.queryItems = query
        guard let url = components.url else { throw TMDBError.badResponse }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data: Data
        let response: URLResponse
        do {
            if let homeOperation { (data, response) = try await homeTransport(request, operation: homeOperation) }
            else { (data, response) = try await transport(request) }
        }
        catch is CancellationError { throw CancellationError() }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        catch { throw TMDBError.network }
        guard let http = response as? HTTPURLResponse else { throw TMDBError.badResponse }
        switch http.statusCode {
        case 200..<300: return data
        case 401, 403: throw TMDBError.unauthorized
        case 429: throw TMDBError.rateLimited
        default: throw TMDBError.badResponse
        }
    }

    /// TMDB movie relationships are candidates only; callers confirm exact IDs in the active library.
    func relatedMovies(tmdbID: Int, route: String, limit: Int = 20) async throws -> [TrendingTitle] {
        try await relatedTitles(kind: .movie, tmdbID: tmdbID, route: route, limit: limit)
    }

    /// TMDB movie or TV relationships are discovery candidates only. Playback still requires
    /// exact provider-ID confirmation against the active server catalog.
    func relatedTitles(kind: TrendingKind, tmdbID: Int, route: String,
                       limit: Int = 20) async throws -> [TrendingTitle] {
        guard route == "recommendations" || route == "similar", tmdbID > 0 else { throw TMDBError.badResponse }
        let mediaPath = kind == .movie ? "movie" : "tv"
        let data = try await authorizedData(path: "/3/\(mediaPath)/\(tmdbID)/\(route)",
                                            query: [URLQueryItem(name: "language", value: "en-US")])
        return try Self.parse(data, kind: kind, limit: limit)
    }

    func movieCollection(tmdbID: Int, limit: Int = 30) async throws -> [TrendingTitle] {
        guard tmdbID > 0 else { throw TMDBError.badResponse }
        let details = try await authorizedData(path: "/3/movie/\(tmdbID)",
                                               query: [URLQueryItem(name: "language", value: "en-US")])
        guard let decoded = try? JSONDecoder().decode(MovieDetails.self, from: details),
              let collectionID = decoded.belongs_to_collection?.id, collectionID > 0 else { return [] }
        let collection = try await authorizedData(path: "/3/collection/\(collectionID)",
                                                  query: [URLQueryItem(name: "language", value: "en-US")])
        return try Self.parseCollection(collection, limit: limit)
    }

    /// Searches TMDB's movie, TV, or multi-search endpoint. Multi-search people are ignored;
    /// only movie and TV records with valid TMDB identities are returned.
    func search(query: String, filter: TMDBSearchFilter = .all, limit: Int = 30) async throws -> [TrendingTitle] {
        guard let token else { throw TMDBError.notConfigured }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }
        var components = URLComponents()
        components.scheme = "https"; components.host = Self.host
        switch filter {
        case .movies: components.path = "/3/search/movie"
        case .tvShows: components.path = "/3/search/tv"
        case .all: components.path = "/3/search/multi"
        }
        components.queryItems = [URLQueryItem(name: "query", value: term),
                                 URLQueryItem(name: "language", value: "en-US"),
                                 URLQueryItem(name: "include_adult", value: "false")]
        guard let url = components.url else { throw TMDBError.badResponse }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data: Data
        let response: URLResponse
        do { (data, response) = try await transport(request) }
        catch is CancellationError { throw CancellationError() }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        catch { throw TMDBError.network }
        guard let http = response as? HTTPURLResponse else { throw TMDBError.badResponse }
        switch http.statusCode {
        case 200..<300: break
        case 401, 403: throw TMDBError.unauthorized
        case 429: throw TMDBError.rateLimited
        default: throw TMDBError.badResponse
        }
        return try Self.parseSearch(data, filter: filter, limit: limit)
    }
    /// Entries without an ID, a title, or a poster are dropped (a numbered poster row needs a
    /// poster), duplicates keep their first position, and the list is cut to `limit`.
    static func parse(_ data: Data, kind: TrendingKind, limit: Int, requiresPoster: Bool = true) throws -> [TrendingTitle] {
        guard let page = try? JSONDecoder().decode(Page.self, from: data) else { throw TMDBError.badResponse }
        var seen = Set<Int>()
        var titles: [TrendingTitle] = []
        for entry in page.results.compactMap(\.value) {
            guard titles.count < limit, let id = entry.id, id > 0,
                  let name = (kind == .movie ? entry.title : entry.name)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty,
                  (!requiresPoster || entry.poster_path?.hasPrefix("/") == true),
                  seen.insert(id).inserted else { continue }
            let date = kind == .movie ? entry.release_date : entry.first_air_date
            titles.append(TrendingTitle(
                kind: kind, tmdbID: id, title: name, year: date.flatMap { Int($0.prefix(4)) },
                overview: entry.overview?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
                posterPath: entry.poster_path.flatMap { $0.hasPrefix("/") ? $0 : nil },
                backdropPath: entry.backdrop_path.flatMap { $0.hasPrefix("/") ? $0 : nil },
                genreIDs: entry.genre_ids))
        }
        return titles
    }

    /// A collection lists its films under `parts`, not `results`. Parts are put in release order
    /// so the film after the current one comes first.
    static func parseCollection(_ data: Data, limit: Int) throws -> [TrendingTitle] {
        guard let collection = try? JSONDecoder().decode(CollectionPage.self, from: data) else { throw TMDBError.badResponse }
        let page = try JSONEncoder().encode(["results": collection.parts.compactMap(\.value)])
        // Order the whole collection first; cutting before sorting could drop the current film
        // or the one after it.
        let ordered = try parse(page, kind: .movie, limit: Int.max).enumerated().sorted { lhs, rhs in
            switch (lhs.element.year, rhs.element.year) {
            case let (l?, r?) where l != r: l < r
            case (nil, _?): false
            case (_?, nil): true
            default: lhs.offset < rhs.offset
            }
        }.map(\.element)
        return Array(ordered.prefix(max(0, limit)))
    }

    static func parseSearch(_ data: Data, filter: TMDBSearchFilter, limit: Int) throws -> [TrendingTitle] {
        guard let page = try? JSONDecoder().decode(SearchPage.self, from: data) else { throw TMDBError.badResponse }
        var seen = Set<String>()
        var titles: [TrendingTitle] = []
        for entry in page.results.compactMap(\.value) {
            guard titles.count < max(0, limit), let id = entry.id, id > 0,
                  let kind = searchKind(for: entry.media_type, filter: filter),
                  (filter == .all || (filter == .movies && kind == .movie) || (filter == .tvShows && kind == .tv)),
                  let name = (kind == .movie ? entry.title : entry.name)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty, seen.insert("\(kind.rawValue):\(id)").inserted else { continue }
            let date = kind == .movie ? entry.release_date : entry.first_air_date
            let poster = entry.poster_path.flatMap { $0.hasPrefix("/") ? $0 : nil }
            let backdrop = entry.backdrop_path.flatMap { $0.hasPrefix("/") ? $0 : nil }
            titles.append(TrendingTitle(kind: kind, tmdbID: id, title: name,
                                        year: date.flatMap { Int($0.prefix(4)) },
                                        overview: entry.overview?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
                                        posterPath: poster, backdropPath: backdrop,
                                        genreIDs: entry.genre_ids))
        }
        return titles
    }

    private static func searchKind(for mediaType: String?, filter: TMDBSearchFilter) -> TrendingKind? {
        switch filter {
        case .movies: .movie
        case .tvShows: .tv
        case .all: mediaType.flatMap(TrendingKind.init(rawValue:))
        }
    }

    private struct Page: Decodable { let results: [Failable<Entry>] }

    private struct CollectionPage: Decodable { let parts: [Failable<Entry>] }

    private struct MovieDetails: Decodable {
        struct Collection: Decodable { let id: Int? }
        let belongs_to_collection: Collection?
    }

    private struct ArtworkEntry: Decodable { let poster_path: String?; let backdrop_path: String? }

    private struct SeasonEntry: Decodable { let episodes: [Failable<SeasonEpisodeEntry>]? }

    private struct SeasonEpisodeEntry: Decodable { let episode_number: Int?; let still_path: String? }

    private struct CreditsPage: Decodable { let cast: [Failable<CreditsEntry>] }

    private struct CreditsEntry: Decodable {
        let id: Int?
        let name: String?
        let character: String?
        let profile_path: String?
    }

    private struct SearchPage: Decodable { let results: [Failable<SearchEntry>] }

    private struct SearchEntry: Decodable {
        let id: Int?
        let media_type: String?
        let title: String?
        let name: String?
        let release_date: String?
        let first_air_date: String?
        let overview: String?
        let poster_path: String?
        let backdrop_path: String?
        let genre_ids: [Int]?
    }

    private struct Entry: Codable {
        let id: Int?
        let title: String?
        let name: String?
        let release_date: String?
        let first_air_date: String?
        let overview: String?
        let poster_path: String?
        let backdrop_path: String?
        let genre_ids: [Int]?
    }

    /// One malformed entry must not discard the whole list.
    private struct Failable<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }
}

struct TMDBArtworkPaths: Equatable {
    let posterPath: String?
    let backdropPath: String?
}

struct TMDBCastMember: Hashable, Identifiable {
    let id: Int
    let name: String
    let role: String?
    let profilePath: String?
}

@MainActor
final class TMDBArtworkCatalog {
    static let shared = TMDBArtworkCatalog()
    typealias Priority = TMDBLookupGate.Priority

    /// What a still lookup settled on. `failed` is a request that didn't complete (offline, timed
    /// out, rate limited) and is worth retrying; `missing` means TMDB has no still for it.
    enum StillLookup: Equatable {
        case found(String)
        case missing
        case failed
    }

    private let client: TMDBTrendingClient
    let gate: TMDBLookupGate
    private var paths: [String: TMDBArtworkPaths] = [:]
    private var pending: [String: Task<TMDBArtworkPaths?, Never>] = [:]
    private var cast: [String: [TMDBCastMember]] = [:]
    private var pendingCast: [String: Task<[TMDBCastMember]?, Never>] = [:]
    private var titleCreditsCache: [String: TMDBTitleCredits] = [:]
    private var pendingTitleCredits: [String: Task<TMDBTitleCredits?, Never>] = [:]
    private var people: [Int: TMDBPersonRecord] = [:]
    private var pendingPeople: [Int: Task<TMDBPersonRecord?, Never>] = [:]
    private let maxCachedCastLists = 30
    private let maxCachedPeople = 20
    /// Whole seasons of stills, keyed "series:season". One request serves every episode card.
    private var seasonStillCache: [String: [Int: String]] = [:]
    private var pendingSeasonStills: [String: Task<[Int: String]?, Never>] = [:]
    private let maxCachedSeasons = 40

    init(client: TMDBTrendingClient = TMDBTrendingClient(), gate: TMDBLookupGate = TMDBLookupGate()) {
        self.client = client
        self.gate = gate
    }

    func seed(_ title: TrendingTitle) {
        guard title.posterPath != nil || title.backdropPath != nil else { return }
        paths[Self.key(title.kind, title.tmdbID)] = .init(posterPath: title.posterPath, backdropPath: title.backdropPath)
    }

    func paths(kind: TrendingKind, id: Int, priority: Priority = .visible) async -> TMDBArtworkPaths? {
        guard id > 0 else { return nil }
        let key = Self.key(kind, id)
        let gateKey = "paths:\(key)"
        if let value = paths[key] { return value }
        if let task = pending[key] {
            if priority == .visible { gate.promote(key: gateKey) }
            return await task.value
        }
        let gate = gate, client = client
        let task = Task {
            let lane = await gate.acquire(priority, key: gateKey)
            defer { gate.release(lane) }
            return try? await client.artwork(kind: kind, tmdbID: id)
        }
        pending[key] = task
        let result = await task.value
        pending[key] = nil
        if let result { paths[key] = result }
        return result
    }

    func cast(kind: TrendingKind, id: Int) async -> [TMDBCastMember]? {
        guard id > 0 else { return nil }
        let key = Self.key(kind, id)
        if let value = cast[key] { return value }
        if let task = pendingCast[key] { return await task.value }
        let gate = gate, client = client
        let task = Task {
            let lane = await gate.acquire(.visible, key: "cast:\(key)")
            defer { gate.release(lane) }
            return try? await client.credits(kind: kind, tmdbID: id)
        }
        pendingCast[key] = task
        let result = await task.value
        pendingCast[key] = nil
        if let result {
            if cast.count >= maxCachedCastLists, let evictionKey = cast.keys.first { cast[evictionKey] = nil }
            cast[key] = result
        }
        return result
    }

    func titleCredits(kind: TrendingKind, id: Int) async -> TMDBTitleCredits? {
        guard id > 0 else { return nil }
        let key = Self.key(kind, id)
        if let value = titleCreditsCache[key] { return value }
        if let task = pendingTitleCredits[key] { return await task.value }
        let gate = gate, client = client
        let task = Task {
            let lane = await gate.acquire(.visible, key: "credits:\(key)")
            defer { gate.release(lane) }
            return try? await client.titleCredits(kind: kind, tmdbID: id)
        }
        pendingTitleCredits[key] = task
        let result = await task.value
        pendingTitleCredits[key] = nil
        if let result {
            if titleCreditsCache.count >= maxCachedCastLists, let evictionKey = titleCreditsCache.keys.first {
                titleCreditsCache[evictionKey] = nil
            }
            titleCreditsCache[key] = result
        }
        return result
    }

    func person(id: Int) async -> TMDBPersonRecord? {
        guard id > 0 else { return nil }
        if let value = people[id] { return value }
        if let task = pendingPeople[id] { return await task.value }
        let gate = gate, client = client
        let task = Task {
            let lane = await gate.acquire(.visible, key: "person:\(id)")
            defer { gate.release(lane) }
            return try? await client.person(id: id)
        }
        pendingPeople[id] = task
        let result = await task.value
        pendingPeople[id] = nil
        if let result {
            if people.count >= maxCachedPeople, let evictionKey = people.keys.first { people[evictionKey] = nil }
            people[id] = result
        }
        return result
    }

    func episodeStill(seriesID: Int, seasonNumber: Int, episodeNumber: Int,
                      priority: Priority = .visible) async -> String? {
        guard case .found(let path) = await episodeStillLookup(
            seriesID: seriesID, seasonNumber: seasonNumber, episodeNumber: episodeNumber, priority: priority)
        else { return nil }
        return path
    }

    func episodeStillLookup(seriesID: Int, seasonNumber: Int, episodeNumber: Int,
                            priority: Priority = .visible) async -> StillLookup {
        guard seriesID > 0, seasonNumber >= 0, episodeNumber > 0 else { return .missing }
        guard let stills = await seasonStills(seriesID: seriesID, seasonNumber: seasonNumber, priority: priority)
        else { return .failed }
        return stills[episodeNumber].map(StillLookup.found) ?? .missing
    }

    /// One request per season, shared by every episode card and prefetch that needs it. Failures
    /// are not cached, so a later view retries.
    private func seasonStills(seriesID: Int, seasonNumber: Int, priority: Priority) async -> [Int: String]? {
        let key = "\(seriesID):\(seasonNumber)"
        let gateKey = "season:\(key)"
        if let value = seasonStillCache[key] { return value }
        if let task = pendingSeasonStills[key] {
            if priority == .visible { gate.promote(key: gateKey) }
            return await task.value
        }
        let gate = gate, client = client
        let task = Task {
            let lane = await gate.acquire(priority, key: gateKey)
            defer { gate.release(lane) }
            return try? await client.seasonStills(seriesID: seriesID, seasonNumber: seasonNumber)
        }
        pendingSeasonStills[key] = task
        let result = await task.value
        pendingSeasonStills[key] = nil
        if let result {
            if seasonStillCache.count >= maxCachedSeasons, let evictionKey = seasonStillCache.keys.first {
                seasonStillCache[evictionKey] = nil
            }
            seasonStillCache[key] = result
        }
        return result
    }

    private static func key(_ kind: TrendingKind, _ id: Int) -> String { "\(kind.rawValue):\(id)" }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

enum TMDBTransport {
    /// A dedicated ephemeral session: no cookies, no shared cache, and none of the Silo
    /// session's headers. A redirect is refused outright, so the Bearer token can never be
    /// forwarded to another host.
    static let live: TMDBTrendingClient.Transport = { request in
        try await session.data(for: request, delegate: RefuseRedirects())
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 15
        return URLSession(configuration: configuration)
    }()

    private final class RefuseRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
