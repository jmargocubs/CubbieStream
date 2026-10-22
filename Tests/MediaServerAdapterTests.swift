import Foundation

private final class AdapterProtocol: URLProtocol {
    static let lock = NSLock()
    static var requests: [URLRequest] = []
    static var authenticationFields: [String: String] = [:]
    static var rejectInfo = false
    static var rejectReports = false
    static var reports: [(path: String, body: [String: Any], authorization: String?)] = []

    static func snapshot() -> [URLRequest] {
        lock.lock(); defer { lock.unlock() }
        return requests
    }

    static func expireSession() {
        lock.lock(); defer { lock.unlock() }
        rejectInfo = true
    }

    static func authSnapshot() -> [String: String] {
        lock.lock(); defer { lock.unlock() }
        return authenticationFields
    }

    static func reportSnapshot() -> [(path: String, body: [String: Any], authorization: String?)] {
        lock.lock(); defer { lock.unlock() }
        return reports
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        if url.path == "/Users/AuthenticateByName",
           let body = request.httpBody ?? Self.readBodyStream(request.httpBodyStream),
           let fields = try? JSONSerialization.jsonObject(with: body) as? [String: String] {
            Self.lock.lock(); Self.authenticationFields = fields; Self.lock.unlock()
        }
        if url.path.hasPrefix("/Sessions/Playing"),
           let data = request.httpBody ?? Self.readBodyStream(request.httpBodyStream),
           let fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            Self.lock.lock()
            Self.reports.append((url.path, fields, request.value(forHTTPHeaderField: "X-Emby-Authorization")))
            Self.lock.unlock()
        }
        Self.lock.lock()
        Self.requests.append(request)
        let rejectInfo = Self.rejectInfo
        let rejectReports = Self.rejectReports
        Self.lock.unlock()
        let status = rejectInfo && url.path == "/System/Info" ? 401 :
            rejectReports && url.path.hasPrefix("/Sessions/Playing") ? 503 : 200
        let body: String
        switch url.path {
        case "/Users/AuthenticateByName":
            body = "{\"AccessToken\":\"fixture-token\",\"User\":{\"Id\":\"u1\",\"Name\":\"Fixture\"}}"
        case "/System/Info":
            body = "{\"ServerName\":\"Silo Fixture\",\"Version\":\"1\",\"Id\":\"server-1\"}"
        case "/Users/u1/Views":
            body = "{\"Items\":[{\"Id\":\"library-1\",\"Name\":\"Movies\",\"Type\":\"CollectionFolder\",\"CollectionType\":\"movies\"}]}"
        case "/Users/u1/Items/m1":
            body = Self.movie
        case "/Shows/s1/Seasons":
            body = "{\"Items\":[{\"Id\":\"season-1\",\"Name\":\"Season 1\",\"Type\":\"Season\",\"IndexNumber\":1}]}"
        case "/Shows/s1/Episodes", "/Shows/NextUp":
            body = "{\"Items\":[{\"Id\":\"episode-1\",\"Name\":\"Pilot\",\"Type\":\"Episode\",\"SeriesId\":\"s1\",\"IndexNumber\":2,\"ParentIndexNumber\":1,\"UserData\":{\"Played\":false,\"PlaybackPositionTicks\":300000000}}]}"
        case "/Items/m1/PlaybackInfo":
            body = "{\"PlaySessionId\":\"play-top\",\"MediaSources\":[{\"Id\":\"source-1\",\"Container\":\"mkv\",\"SupportsDirectPlay\":true,\"SupportsDirectStream\":true,\"SupportsTranscoding\":false,\"DirectStreamUrl\":\"/Videos/m1/stream?api_key=fixture-token&PlaySessionId=play-1\"}]}"
        case "/Sessions/Playing", "/Sessions/Playing/Progress", "/Sessions/Playing/Stopped":
            body = ""
        case "/Users/u1/Items":
            if url.query?.contains("Fields=ProviderIds") == true {
                body = "{\"Items\":[{\"Id\":\"m1\",\"Name\":\"Film\",\"Type\":\"Movie\",\"ProviderIds\":{\"Imdb\":\"tt1\"}}],\"TotalRecordCount\":1}"
            } else {
                body = "{\"Items\":[\(Self.movie)],\"TotalRecordCount\":51}"
            }
        default:
            body = "{}"
        }
        let image = url.path.contains("/Images/")
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                       headerFields: ["Content-Type": image ? "image/jpeg" : "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: image ? Data([0xFF, 0xD8, 0xFF]) : Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func readBodyStream(_ stream: InputStream?) -> Data? {
        guard let stream else { return nil }
        stream.open(); defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count >= 0 else { return nil }
            if count == 0 { break }
            data.append(contentsOf: buffer.prefix(count))
        }
        return data
    }

    private static let movie = """
    {"Id":"m1","Name":"Film","Type":"Movie","PremiereDate":"2026-01-01T00:00:00Z",
    "RunTimeTicks":72000000000,"CommunityRating":8.4,"Genres":["Drama"],
    "ImageTags":{"Primary":"poster-tag"},"BackdropImageTags":["backdrop-tag"],"ProviderIds":{"Tmdb":"550"},
    "UserData":{"Played":false,"IsFavorite":true,"PlaybackPositionTicks":120000000}}
    """
}

@main
struct MediaServerAdapterTests {
    static func main() async throws {
        let markerJSON = #"{"Items":[{"Id":"seg-1","ItemId":"ep-1","Type":"Outro","StartTicks":100000000,"EndTicks":500000000},{"Id":"seg-2","ItemId":"ep-1","Type":"Recap","StartTicks":20000000,"EndTicks":30000000},{"Id":"seg-3","ItemId":"other","Type":"Intro","StartTicks":0,"EndTicks":10000000}]}"#
        let markerResponse = try JSONDecoder().decode(JellyfinMediaSegmentsResponse.self, from: Data(markerJSON.utf8))
        precondition(markerResponse.items.count == 3)
        let credits = markerResponse.items[0].mediaSegment
        precondition(credits?.kind == .credits && credits?.startSeconds == 10 && credits?.endSeconds == 50,
                     "Outro ticks normalize to credits seconds")
        precondition(markerResponse.items[1].mediaSegment?.kind == .recap)
        precondition(markerResponse.items[2].itemID != "ep-1", "Adapter rejects cross-item markers")
        let invalid = MediaSegment(kind: .intro, startSeconds: -.infinity, endSeconds: 10)
        precondition(invalid.validated(duration: 100) == nil)

        precondition(SiloMediaServerAdapter.verifiedTMDBID(["tmdb": "123"]) == 123)
        precondition(SiloMediaServerAdapter.verifiedTMDBID(["Tmdb": "0"]) == nil)
        precondition(SiloMediaServerAdapter.verifiedTMDBID(["Tmdb": "not-an-id"]) == nil)
        precondition(SiloMediaServerAdapter.verifiedTMDBID(["Imdb": "tt123"]) == nil)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AdapterProtocol.self]
        let adapter: any MediaServerAdapter = SiloMediaServerAdapter(session: URLSession(configuration: config))
        let url = URL(string: "https://fixture.invalid")!
        precondition(adapter.provider == .silo)
        precondition(adapter.operations.contains(.playbackSources) && adapter.operations.contains(.resumePositions))
        let session = try await adapter.authenticate(serverURL: url, username: "user", password: "password")
        precondition(session.userID == "u1" && session.userName == "Fixture")
        let authBody = AdapterProtocol.authSnapshot()
        precondition(authBody["Username"] == "user" && authBody["Pw"] == "password")
        let saved = try adapter.storedCredential(for: session)
        precondition(adapter.restoreSession(from: saved)?.credential == session.credential)
        precondition(adapter.restoreSession(from: "corrupt") == nil)
        let info = try await adapter.serverInfo(session: session)
        precondition(info.serverName == "Silo Fixture")
        let libraries = try await adapter.libraries(session: session)
        precondition(libraries.first?.id == "library-1")

        let page = try await adapter.libraryPage(session: session, kind: .movie, startIndex: 50,
                                                  sort: .rating, genre: "Drama", watchFilter: .unwatched)
        precondition(page.totalCount == 51 && page.items.count == 1)
        let movie = page.items[0]
        precondition(movie.title == "Film" && movie.kind == .movie && movie.year == 2026)
        precondition(movie.runtimeMinutes == 120 && movie.isFavorite && !movie.isPlayed)
        precondition(movie.resumePositionTicks == 120_000_000)
        precondition(movie.tmdbID == 550, "Artwork identity comes from Silo's explicit TMDB provider ID")
        precondition(movie.imageURL?.path == "/Items/m1/Images/Primary")
        let pageRequest = AdapterProtocol.snapshot().last { $0.url?.path == "/Users/u1/Items" }!
        let query = URLComponents(url: pageRequest.url!, resolvingAgainstBaseURL: false)!.queryItems!
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        precondition(value("StartIndex") == "50" && value("SortBy") == "CommunityRating")
        precondition(value("Genres") == "Drama" && value("IsPlayed") == "false")

        let favorites = try await adapter.discoveryPage(session: session, kind: .favorites, startIndex: 0)
        precondition(favorites.items.first?.isFavorite == true)
        let search = try await adapter.search(session: session, query: "Film", startIndex: 0)
        precondition(search.items.count == 1)
        let detail = try await adapter.item(session: session, id: "m1")
        precondition(detail.id == "m1")
        let seasons = try await adapter.seasons(session: session, seriesID: "s1")
        precondition(seasons.first?.seasonNumber == 1)
        let episodes = try await adapter.episodes(session: session, seriesID: "s1", seasonID: "season-1")
        precondition(episodes.first?.episodeNumber == 2 && episodes.first?.resumePositionTicks == 300_000_000)
        let nextUp = try await adapter.nextUpPage(session: session, seriesID: "s1", limit: 1)
        precondition(nextUp.items.first?.id == "episode-1")
        let ids = try await adapter.providerIDPage(session: session, kind: .movie, startIndex: 0, limit: 500)
        precondition(ids.items.first?.ids?["Imdb"] == "tt1")
        _ = try await adapter.exactProviderIDPage(session: session, kind: .movie, tmdbID: 603)
        let exactRequest = AdapterProtocol.snapshot().last { $0.url?.path == "/Users/u1/Items" }!
        let exactQuery = URLComponents(url: exactRequest.url!, resolvingAgainstBaseURL: false)!.queryItems!
        precondition(exactQuery.first(where: { $0.name == "AnyProviderIdEquals" })?.value == "Tmdb.603")
        precondition(exactQuery.first(where: { $0.name == "Limit" })?.value == "2",
                     "Exact provider lookups remain bounded")
        let artwork = try await adapter.artworkData(session: session, at: movie.imageURL!)
        precondition(artwork.count == 3)
        // The Silo token must never reach another host: foreign artwork URLs are refused outright.
        for foreign in ["https://image.tmdb.org/t/p/w342/poster.jpg", "http://fixture.invalid/Items/m1/Images/Primary",
                        "https://other.example.test/Items/m1/Images/Primary"] {
            do {
                _ = try await adapter.artworkData(session: session, at: URL(string: foreign)!)
                preconditionFailure("A foreign artwork URL must not be fetched with the Silo token")
            } catch let error as JellyfinAPIError {
                guard case .invalidResponse = error else { preconditionFailure("Unexpected error \(error)") }
            }
        }
        let source = try await adapter.playbackSource(session: session, itemID: "m1")
        precondition(source.mode == .directPlay && source.url.query?.contains("PlaySessionId=play-1") == true)
        precondition(source.url.query?.contains("api_key") != true)
        precondition(source.httpHeaders["X-Emby-Authorization"] == "MediaBrowser Token=fixture-token")
        precondition(adapter.operations.contains(.playbackProgressReporting))
        let reporting = source.reporting!
        try await reporting.send(.start(positionTicks: 120_000_000, isPaused: false))
        try await reporting.send(.progress(positionTicks: 180_000_000, isPaused: true))
        try await reporting.send(.stop(positionTicks: 200_000_000))
        let reports = AdapterProtocol.reportSnapshot()
        precondition(reports.map(\.path) == ["/Sessions/Playing", "/Sessions/Playing/Progress",
                                               "/Sessions/Playing/Stopped"])
        precondition(reports.allSatisfy { $0.authorization == "MediaBrowser Token=fixture-token" })
        precondition(reports.allSatisfy { $0.body["ItemId"] as? String == "m1" &&
                                         $0.body["MediaSourceId"] as? String == "source-1" &&
                                         $0.body["PlaySessionId"] as? String == "play-top" })
        precondition(reports[0].body["PositionTicks"] as? Int == 120_000_000)
        precondition(reports[0].body["PlayMethod"] as? String == "DirectPlay")
        precondition(reports[1].body["IsPaused"] as? Bool == true)
        precondition(reports[2].body["Failed"] as? Bool == false)
        AdapterProtocol.rejectReports = true
        do { try await reporting.send(.progress(positionTicks: 220_000_000, isPaused: false));
            fatalError("Expected a failed progress request") }
        catch let error as JellyfinAPIError {
            if case .requestFailed(503) = error {} else { fatalError("Unexpected report error") }
        }

        AdapterProtocol.expireSession()
        do { _ = try await adapter.serverInfo(session: session); fatalError("Expected expired session") }
        catch { precondition(adapter.isAuthenticationFailure(error)) }
        print("Media server adapter tests passed")
    }
}
