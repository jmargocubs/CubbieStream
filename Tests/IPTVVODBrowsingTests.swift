import Foundation

private final class VODMemoryStore: SessionStorage {
    var values: [String: String] = [:]
    func save(_ value: String, account: String) throws { values[account] = value }
    func read(account: String) -> String? { values[account] }
    func delete(account: String) { values[account] = nil }
}

private final class VODStub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var routes: [String: (Int, Data)] = [:]
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let key = request.url!.path + "?" + (request.url!.query ?? "")
        let (status, body) = Self.routes[key] ?? (404, Data())
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                       headerFields: ["Content-Length": "\(body.count)"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor private func waitUntil(_ condition: () -> Bool) async throws {
    for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    precondition(condition(), "Timed out waiting for import")
}

@main struct IPTVVODBrowsingTests {
    @MainActor static func main() async throws {
        let suite = "IPTVVODBrowsing-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: cache)
        }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [VODStub.self]
        let session = URLSession(configuration: config)
        let a = "/player_api.php?username=a&password=p"
        let b = "/player_api.php?username=b&password=p"
        let account = Data(#"{"user_info":{"auth":1,"status":"Active"}}"#.utf8)
        let live = Data(#"[{"stream_id":1,"name":"Live","category_id":"1"}]"#.utf8)
        let categories = Data(#"[{"category_id":"1","category_name":"Action"},{"category_id":"2","category_name":"Drama"}]"#.utf8)
        let movies = Data(("[" + (1...125).map { index in
            #"{"stream_id":\#(index),"name":"Movie \#(index)","category_id":"\#(index % 2 + 1)","container_extension":"mkv"}"#
        }.joined(separator: ",") + "]").utf8)
        let series = Data(#"[{"series_id":7,"name":"Series Seven","category_id":"2"}]"#.utf8)
        for prefix in [a, b] {
            VODStub.routes[prefix] = (200, account)
            VODStub.routes[prefix + "&action=get_live_categories"] = (200, categories)
            VODStub.routes[prefix + "&action=get_live_streams"] = (200, live)
            VODStub.routes[prefix + "&action=get_vod_categories"] = (200, categories)
            VODStub.routes[prefix + "&action=get_series_categories"] = (200, categories)
            VODStub.routes[prefix + "&action=get_vod_streams"] = (200, movies)
            VODStub.routes[prefix + "&action=get_series"] = (200, series)
            VODStub.routes[prefix + "&action=get_series_info&series_id=7"] = (200, Data(#"{"episodes":{"1":[{"id":71,"title":"Pilot","episode_num":1,"container_extension":"mp4"}]}}"#.utf8))
        }
        let keychain = VODMemoryStore()
        let service = IPTVService(keychain: keychain, session: session, defaults: defaults,
                                  cacheDirectory: cache, retryDelays: [])
        try await service.addXtream(name: "A", serverURL: "http://a.example.test", username: "a", password: "p")
        let first = service.providers[0].id
        try await waitUntil { service.vodCount(providerID: first, kind: .movie) == 125 }
        try await service.addXtream(name: "B", serverURL: "http://b.example.test", username: "b", password: "p")
        let second = service.providers[1].id
        try await waitUntil { service.vodCount(providerID: second, kind: .movie) == 125 }
        let browse = IPTVVODBrowsing(service: service)
        await browse.select(providerID: first, kind: .movie)
        precondition(browse.items.count == 60 && browse.totalCount == 125 && browse.hasMore)
        precondition(browse.loadedItems(for: .movie).count == 60 && browse.totalCount(for: .movie) == 125)
        precondition(browse.availableGenres(for: .movie).contains("Drama"))
        await browse.loadMore()
        precondition(browse.items.count == 120 && browse.hasMore)
        await browse.loadMore()
        precondition(browse.items.count == 125 && !browse.hasMore)
        await browse.select(providerID: first, kind: .movie, categoryID: "2", query: "Movie 1")
        precondition(browse.items.count == 19 && browse.items.allSatisfy { $0.subtitle == "Drama" })
        await browse.select(providerID: second, kind: .movie)
        precondition(browse.items.count == 60 && browse.items.allSatisfy { $0.id.contains(second.uuidString) })
        var sharedQuery = LibraryBrowseQuery(kind: .movie)
        sharedQuery.genreSelection = "Drama"
        await browse.loadPage(sharedQuery, reset: true)
        precondition(browse.items.count == 60 && browse.totalCount == 63)
        await browse.select(providerID: second, kind: .movie, categoryID: browse.categoryID, query: "Movie 1")
        await browse.loadPage(sharedQuery, reset: true)
        precondition(browse.items.count == 19 && browse.totalCount == 19,
                     "Shared category paging must preserve the active search")
        sharedQuery.watchFilter = .watched
        await browse.loadPage(sharedQuery, reset: true)
        precondition(browse.items.isEmpty && browse.errorMessage != nil,
                     "Unsupported watch filtering must not silently show unfiltered titles")
        await browse.select(providerID: second, kind: .movie)
        let source = try await browse.playbackSource(for: browse.items[0])
        precondition(source.url.host == "b.example.test" && source.url.path == "/movie/b/p/1.mkv" && !source.isLive)
        await browse.select(providerID: first, kind: .series)
        precondition(browse.items.count == 1 && browse.items[0].kind == .series)
        await browse.openDetail(browse.items[0])
        precondition(browse.detail?.title == "Series Seven" && browse.episodes.count == 1)
        let episodeSource = try await browse.playbackSource(for: browse.episodes[0])
        precondition(episodeSource.url.path == "/series/a/p/71.mp4")
        precondition(episodeSource.reporting != nil, "IPTV episodes must use local progress reporting")
        try await episodeSource.reporting?.send(.progress(positionTicks: 900_000_000, isPaused: false))
        let resumedEpisodes = try await service.seriesEpisodes(itemID: browse.detail!.id)
        precondition(resumedEpisodes[0].resumePositionTicks == 900_000_000)
        try await source.reporting?.send(.stop(positionTicks: 600_000_000))
        let restartedProgress = IPTVService(keychain: keychain, session: session, defaults: defaults,
            cacheDirectory: cache, retryDelays: [])
        precondition(restartedProgress.vodProgressItems().contains { $0.resumePositionTicks == 900_000_000 })
        precondition(restartedProgress.vodProgressItems().contains { $0.resumePositionTicks == 600_000_000 })
        await browse.select(providerID: second, kind: .series)
        do { _ = try await browse.playbackSource(for: browse.episodes.first ??
            MediaItem(id: IPTVVODItemID.make(providerID: first, part: .episode, key: "71.mp4"),
                      title: "Pilot", subtitle: "", kind: .episode, imageURL: nil, accent: "orange"))
            fatalError("Cross-provider playback must be rejected")
        } catch IPTVError.invalidSource { }

        // The manual probe uses the saved connection and bounded, category-only lists.
        service.selectedProviderID = first
        VODStub.routes[a + "&action=get_vod_streams&category_id=2"] = (200, Data(#"[{"stream_id":1,"name":"[EN] Movie (2020) 4K","tmdb_id":"42","stream_icon":"https://probe-secret.example.test/movie/u/secret/1.mkv"},{"stream_id":3,"name":"Movie Three","external_ids":{"imdb_id":"tt1234"}}]"#.utf8))
        VODStub.routes[a + "&action=get_vod_streams&category_id=1"] = (200, Data(repeating: 32, count: XtreamVODMetadataProbe.listBytes + 1))
        VODStub.routes[a + "&action=get_series&category_id=2"] = (200, series)
        VODStub.routes[a + "&action=get_vod_info&vod_id=1"] = (200, Data(#"{"info":{"name":"Movie Details https://probe-secret.example.test/movie/u/secret/1.mkv token=do-not-export","tmdbId":42,"imdb_id":"tt1234","releasedate":"2020-01-01"}}"#.utf8))
        let probe = await service.probeVODMetadata().joined(separator: "\n")
        precondition(probe.contains("Movies: 3 local samples") && probe.contains("Series: 1 local samples"))
        precondition(probe.contains("get_vod_streams: category response") && probe.contains("get_series: category response"))
        precondition(probe.contains("get_vod_info: response inspected") && probe.contains("get_series_info: response inspected"))
        precondition(probe.contains("get_vod_streams: response exceeded the probe size limit"))
        precondition(probe.contains("tmdb_id (string, present)") && probe.contains("info.tmdbId (number, present)") && probe.contains("external_ids.imdb_id"))
        precondition(probe.contains("not consumed by current movie importer") && probe.contains("episodes only; external IDs not imported"))
        precondition(!probe.contains("probe-secret") && !probe.contains("do-not-export") && !probe.contains("tt1234"))
        VODStub.routes[a + "&action=get_vod_streams&category_id=2"] = (503, Data())
        let repeated = await service.probeVODMetadata().joined(separator: "\n")
        precondition(repeated.contains("get_vod_streams: cached category response evidence"))
        let selectedMovieID = IPTVVODItemID.make(providerID: first, part: .movie, key: "1")
        let enrichedMovie = await service.movieMetadata(itemID: selectedMovieID)
        precondition(enrichedMovie?.tmdbID == 42 && enrichedMovie?.imdbID == "tt1234")
        let restartedMetadata = IPTVService(keychain: keychain, session: session, defaults: defaults,
            cacheDirectory: cache, retryDelays: [])
        let persistedMovie = await restartedMetadata.vodItem(id: selectedMovieID)
        precondition(persistedMovie?.tmdbID == 42 && persistedMovie?.imdbID == "tt1234")
        let episodeOnly = try XtreamVODMetadataProbe.detail(Data(#"{"episodes":{"1":[{"info":{"tmdb_id":123,"imdb_id":"tt1234"}}]}}"#.utf8),
                                                            kind: .series, redactor: .init(secrets: []))
        precondition(!episodeOnly.tmdb && !episodeOnly.imdb && episodeOnly.fields.contains { $0.contains("episodes.<season>[].info.tmdb_id") })
        let scrubbed = XtreamVODMetadataProbe.Redactor(secrets: ["FixtureUser", "private pass"]).title(
            "[EN] Movie (2020) 4K FixtureUser private%20pass //host.internal/a\nBearer abc123")
        precondition(scrubbed.hasPrefix("[EN] Movie (2020) 4K") && !scrubbed.contains("FixtureUser") && !scrubbed.contains("private")
                     && !scrubbed.contains("host.internal") && !scrubbed.contains("abc123") && !scrubbed.contains("\n"))

        // Refresh failure leaves the saved page available, reports an error, and can be retried.
        VODStub.routes[a + "&action=get_vod_streams"] = (503, Data())
        await browse.select(providerID: first, kind: .movie)
        await browse.refresh()
        precondition(browse.items.count == 60 && browse.errorMessage != nil)
        if case .failed = browse.catalogState {} else { fatalError("Failure state missing") }
        VODStub.routes[a + "&action=get_vod_streams"] = (200, Data(#"[{"stream_id":999,"name":"Refreshed"}]"#.utf8))
        await browse.refresh()
        precondition(browse.items.map(\.title) == ["Refreshed"] && browse.errorMessage == nil)

        // A cut-off list is explicitly partial, never silently presented as complete.
        VODStub.routes[a + "&action=get_vod_streams"] = (200, Data(#"[{"stream_id":999,"name":"Refreshed"},"#.utf8))
        await browse.refresh()
        if case .failed = browse.catalogState {} else { fatalError("Incomplete replacement must fail without replacing saved data") }
        precondition(browse.items.map(\.title) == ["Refreshed"])
        let restored = IPTVService(keychain: keychain, session: session, defaults: defaults,
                                   cacheDirectory: cache, retryDelays: [])
        if case .ready = restored.vodCatalogState(providerID: first, kind: .movie) {}
        else { fatalError("Last validated catalog must survive app restart") }
        print("IPTV VOD browsing tests passed")
    }
}
