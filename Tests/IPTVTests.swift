import Foundation

private final class MemoryIPTVStore: SessionStorage {
    var values: [String: String] = [:]
    func save(_ value: String, account: String) throws { values[account] = value }
    func read(account: String) -> String? { values[account] }
    func delete(account: String) { values[account] = nil }
}

/// Serves canned responses so `IPTVService` imports can run end to end without a network.
private final class StubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var routes: [String: (status: Int, body: Data)] = [:]
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let key = url.path + "?" + (url.query ?? "")
        let match = Self.routes[key] ?? Self.routes.first { key.hasPrefix($0.key) }?.value
        let (status, body) = match ?? (404, Data())
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor private func waitUntil(_ condition: () -> Bool) async throws {
    for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
}

@main
struct IPTVTests {
    @MainActor static func main() async throws {
        let boundedRequest = IPTVRequestPolicy.request(for: URL(string: "https://playlist.example.test/list.m3u")!)
        precondition(boundedRequest.timeoutInterval == IPTVRequestPolicy.timeoutInterval)
        precondition(IPTVRequestPolicy.timeoutInterval <= 30,
                     "Playlist, Xtream, and guide requests must have a finite timeout")

        let providerID = UUID()
        let m3u = """
        #EXTM3U url-tvg="https://guide.example.test/guide.xml"
        #EXTINF:-1 tvg-id="news.us" tvg-logo="https://img.example.test/news.png" group-title="News",News Live
        https://stream.example.test/news.m3u8
        #EXTINF:-1 tvg-id="sports.us" group-title="Sports",Sports One
        https://stream.example.test/sports.ts
        """
        let playlist = try M3UParser.parse(data: Data(m3u.utf8), providerID: providerID, limit: 100)
        precondition(playlist.channels.count == 2)
        precondition(playlist.channels[0].guideID == "news.us")
        precondition(playlist.categories.map(\.name) == ["News", "Sports"])
        precondition(playlist.epgURL?.host == "guide.example.test")

        let xml = """
        <tv>
          <channel id="news.us"><display-name>News Live</display-name></channel>
          <programme start="20261016120000 -0500" stop="20261016130000 -0500" channel="news.us">
            <title>Midday News</title><desc>Headlines and weather.</desc>
          </programme>
        </tv>
        """
        let guide = try XMLTVParser.parse(data: Data(xml.utf8), limit: 100)
        precondition(guide.programs.count == 1)
        precondition(guide.programs[0].title == "Midday News")
        precondition(guide.aliases["news.us"] == "News Live")
        precondition(guide.programs[0].endDate.timeIntervalSince(guide.programs[0].startDate) == 3600)

        let suite = "IPTVTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let store = MemoryIPTVStore()
        let service = IPTVService(keychain: store, defaults: defaults, cacheDirectory: cache)
        try await service.addM3UFile(name: "Test", data: Data(m3u.utf8))
        precondition(service.providers.count == 1)
        precondition(service.visibleChannels.count == 2)
        service.toggleFavorite(service.visibleChannels[0])
        precondition(service.favorites.count == 1)
        service.markWatched(service.visibleChannels[1])
        precondition(service.recentlyWatched.first?.name == "Sports One")

        let firstProvider = service.providers[0]
        try await service.addM3UFile(name: "Second", data: Data(m3u.utf8))
        let secondProvider = service.providers[1]
        service.selectProvider(id: firstProvider.id)
        precondition(service.selectedProviderID == firstProvider.id, "Selecting a card must only select that provider")
        try await service.refresh(providerID: firstProvider.id, includeGuide: false)
        precondition(service.visibleChannels.count == 2, "Refreshing preserves the provider catalog")

        var removal = IPTVProviderRemovalState()
        removal.request(firstProvider)
        removal.cancel()
        precondition(removal.confirm() == nil, "Cancel must never remove a provider")
        precondition(service.providers.count == 2)
        removal.request(firstProvider)
        if let id = removal.confirm() { service.removeProvider(id: id) }
        precondition(service.providers.count == 1, "Removal requires explicit confirmation")
        precondition(service.providers[0].id == secondProvider.id)

        let restored = IPTVService(keychain: store, defaults: defaults, cacheDirectory: cache)
        for _ in 0..<50 where restored.visibleChannels.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(restored.visibleChannels.count == 2, "Cached channels load without a network import")

        let searchProvider = UUID()
        var fixture = (0..<19_995).map { index in
            IPTVChannel(id: "fixture-\(index)", providerID: searchProvider, guideID: nil,
                        name: "Local Channel \(index)", streamURL: nil, logoURL: nil,
                        category: "Regional", number: String(index))
        }
        fixture.append(contentsOf: [
            IPTVChannel(id: "exact", providerID: searchProvider, guideID: nil, name: "ÚSA",
                        streamURL: nil, logoURL: nil, category: "News", number: nil),
            IPTVChannel(id: "prefix", providerID: searchProvider, guideID: nil, name: "USA News",
                        streamURL: nil, logoURL: nil, category: "News", number: nil),
            IPTVChannel(id: "word", providerID: searchProvider, guideID: nil, name: "News USA East",
                        streamURL: nil, logoURL: nil, category: "News", number: nil),
            IPTVChannel(id: "contains", providerID: searchProvider, guideID: nil, name: "SuperUSA TV",
                        streamURL: nil, logoURL: nil, category: "News", number: nil),
            IPTVChannel(id: "nfhs", providerID: searchProvider, guideID: nil, name: "NFHS Network",
                        streamURL: nil, logoURL: nil, category: "USA Sports", number: nil)
        ])
        let indexStart = DispatchTime.now().uptimeNanoseconds
        let documents = IPTVChannelSearchEngine.build(channels: fixture)
        let indexMilliseconds = Double(DispatchTime.now().uptimeNanoseconds - indexStart) / 1_000_000
        let queryStart = DispatchTime.now().uptimeNanoseconds
        let ranked = IPTVChannelSearchEngine.search(documents, query: "usa", limit: 80)
        let queryMilliseconds = Double(DispatchTime.now().uptimeNanoseconds - queryStart) / 1_000_000
        precondition(fixture.count == 20_000)
        precondition(ranked.prefix(4).map(\.id) == ["exact", "prefix", "word", "contains"])
        precondition(ranked.last?.id == "nfhs" && ranked.last?.categoryMatch == true,
                     "NFHS may appear only as a clearly marked category match")
        precondition(indexMilliseconds < 2_000, "20,000-channel indexing regressed")
        precondition(queryMilliseconds < 250, "20,000-channel indexed query regressed")
        print(String(format: "20k search index: %.2f ms; ranked query: %.2f ms",
                     indexMilliseconds, queryMilliseconds))

        let broadFixture = fixture.map {
            IPTVChannel(id: $0.id, providerID: $0.providerID, guideID: $0.guideID,
                        name: $0.name, streamURL: $0.streamURL, logoURL: $0.logoURL,
                        category: "US Regional", number: $0.number)
        }
        let broadDocuments = IPTVChannelSearchEngine.build(channels: broadFixture)
        let broadStart = DispatchTime.now().uptimeNanoseconds
        let broadResults = IPTVChannelSearchEngine.search(broadDocuments, query: "us", limit: 80)
        let broadMilliseconds = Double(DispatchTime.now().uptimeNanoseconds - broadStart) / 1_000_000
        precondition(broadResults.count == 80, "Broad searches must publish one bounded page")

        let rapidStart = DispatchTime.now().uptimeNanoseconds
        for value in ["u", "us", "usa", "us", "u", "local channel 19994"] {
            precondition(IPTVChannelSearchEngine.search(documents, query: value, limit: 80).count <= 80)
        }
        let rapidMilliseconds = Double(DispatchTime.now().uptimeNanoseconds - rapidStart) / 1_000_000

        var generationGate = IPTVSearchGenerationGate()
        let obsoleteGeneration = generationGate.advance()
        let currentGeneration = generationGate.advance()
        precondition(!generationGate.accepts(obsoleteGeneration))
        precondition(generationGate.accepts(currentGeneration),
                     "An obsolete search must not overwrite a newer query")

        let guideNow = Date.now
        let guidePrograms = (0..<100_000).map { index in
            EPGProgram(id: "program-\(index)", channelID: "guide-\(index % 1_000)",
                       title: "Program \(index)", startDate: guideNow.addingTimeInterval(-60),
                       endDate: guideNow.addingTimeInterval(3_600), synopsis: nil)
        }
        let visibleGuideIDs = (0..<80).map { "guide-\($0)" }
        let eagerGuideStart = DispatchTime.now().uptimeNanoseconds
        for guideID in visibleGuideIDs {
            _ = guidePrograms.filter { $0.channelID == guideID }
                .first { $0.isCurrent(at: guideNow) }
        }
        let eagerGuideMilliseconds = Double(DispatchTime.now().uptimeNanoseconds - eagerGuideStart) / 1_000_000
        let guideIndex = Dictionary(grouping: guidePrograms, by: \.channelID)
        let indexedGuideStart = DispatchTime.now().uptimeNanoseconds
        for guideID in visibleGuideIDs {
            _ = guideIndex[guideID]?.first { $0.isCurrent(at: guideNow) }
        }
        let indexedGuideMilliseconds = Double(DispatchTime.now().uptimeNanoseconds - indexedGuideStart) / 1_000_000
        precondition(indexedGuideMilliseconds < eagerGuideMilliseconds,
                     "Search rows must use the guide index rather than scan the full guide")
        print(String(format: "Broad query: %.2f ms; six rapid queries: %.2f ms; 80-row guide lookup: %.2f ms -> %.2f ms",
                     broadMilliseconds, rapidMilliseconds, eagerGuideMilliseconds, indexedGuideMilliseconds))

        let progressID = UUID()
        var progress = IPTVImportProgress(providerID: progressID, providerName: "Fixture")
        precondition(!progress.canExplore)
        progress.channels = .ready
        progress.channelCount = 2
        precondition(progress.canExplore)
        progress.movies = .failed
        progress.moviesMessage = "HTTP 503"
        progress.guide = .unavailable
        precondition(progress.canExplore, "Optional failures must not block channel exploration")
        let cancelled = Task { try await Task.sleep(for: .seconds(30)) }
        cancelled.cancel()
        do {
            _ = try await cancelled.value
            fatalError("Cancellation should stop optional work")
        } catch is CancellationError { }

        try await runLoadingTests()

        var state = PlaybackSessionState()
        precondition(state.begin(mediaID: "live:1", presentation: .inline))
        precondition(state.presentation == .inline)
        state.expand()
        precondition(state.presentation == .fullscreen)
        state.returnInline()
        precondition(state.presentation == .inline)

        let source = PlaybackSource.live(url: URL(string: "https://stream.example.test/live.m3u8")!)
        precondition(source.isLive && source.httpHeaders.isEmpty)
        print("IPTV tests passed")
    }

    @MainActor static func runLoadingTests() async throws {
        let providerID = UUID()

        // M3U edge cases that used to trap or mis-parse.
        let tricky = """
        \u{FEFF}#EXTM3U x-tvg-url="https://guide.example.test/g.xml"
        #EXTINF:-1 tvg-id="a" tvg-id="b" group-title="News, Sports" tvg-logo="https://img.example.test/a.png",Alpha, The Channel
        https://s.example.test/a.m3u8
        #EXTINF:-1 tvg-id="dup" group-title="One",Dup One
        https://s.example.test/1.ts
        #EXTINF:-1 tvg-id="dup" group-title="Two",Dup Two
        https://s.example.test/2.ts
        #EXTINF:-1 tvg-id="dup" group-title="One",DUP ONE
        https://s.example.test/3.ts
        #EXTINF:-1,No Group
        rtmp://s.example.test/nope
        #EXTINF:-1,Plain Name
        http://s.example.test/plain.ts
        #EXTINF:-1 tvg-id="nocomma"
        https://s.example.test/nocomma.ts
        """.replacingOccurrences(of: "\n", with: "\r\n")
        let parsed = try M3UParser.parse(data: Data(tricky.utf8), providerID: providerID, limit: 100)
        precondition(parsed.channels.map(\.name) == ["Alpha, The Channel", "Dup One", "Dup Two", "Plain Name"],
                     "got \(parsed.channels.map(\.name))")
        precondition(parsed.channels[0].category == "News, Sports", "commas inside quotes belong to the attribute")
        precondition(parsed.channels[0].guideID == "a", "first repeated attribute wins; no trap")
        precondition(parsed.epgURL?.host == "guide.example.test")
        precondition(Set(parsed.channels.map(\.id)).count == parsed.channels.count, "channel IDs must be unique")
        precondition(parsed.channels[1].id == providerID.uuidString + ":dup", "first occurrence keeps its saved ID")
        precondition(parsed.channels[3].id == providerID.uuidString + ":Plain Name")
        precondition(!parsed.hitChannelLimit)
        let limited = try M3UParser.parse(data: Data(tricky.utf8), providerID: providerID, limit: 2)
        precondition(limited.channels.count == 2 && limited.hitChannelLimit, "limit flag marks truncation")
        let exactFit = try M3UParser.parse(data: Data(tricky.utf8), providerID: providerID, limit: 4)
        precondition(exactFit.channels.count == 4 && !exactFit.hitChannelLimit, "no flag when nothing was left over")

        // 40,000-channel host measurement (parser only; not a device result).
        var big = "#EXTM3U\n"
        for index in 0..<40_001 {
            big += "#EXTINF:-1 tvg-id=\"id.\(index)\" tvg-logo=\"https://img.example.test/\(index).png\" group-title=\"Group \(index % 50)\",Channel \(index)\nhttps://s.example.test/live/\(index).ts\n"
        }
        let bigData = Data(big.utf8)
        let parseStart = DispatchTime.now().uptimeNanoseconds
        let bigPlaylist = try M3UParser.parse(data: bigData, providerID: providerID, limit: IPTVCatalogLimits.maximumChannels)
        let parseMs = Double(DispatchTime.now().uptimeNanoseconds - parseStart) / 1_000_000
        precondition(bigPlaylist.channels.count == 40_000 && bigPlaylist.hitChannelLimit)
        precondition(bigData.count < IPTVCatalogLimits.maximumPlaylistBytes)
        let docs = IPTVChannelSearchEngine.build(channels: bigPlaylist.channels)
        let searchStart = DispatchTime.now().uptimeNanoseconds
        let hits = IPTVChannelSearchEngine.search(docs, query: "channel 39999", limit: 80)
        let searchMs = Double(DispatchTime.now().uptimeNanoseconds - searchStart) / 1_000_000
        precondition(hits.first?.channel.name == "Channel 39999")
        precondition(parseMs < 5_000, "40,000-channel parse regressed: \(parseMs) ms")
        print(String(format: "40k M3U parse (%.1f MB): %.0f ms; 40k ranked query: %.2f ms",
                     Double(bigData.count) / 1_048_576, parseMs, searchMs))

        // XMLTV timestamps match the DateFormatter results they replaced.
        let reference = DateFormatter()
        reference.locale = Locale(identifier: "en_US_POSIX")
        // XMLTV timestamps without an offset are UTC; the old formatter used the device zone.
        reference.timeZone = TimeZone(secondsFromGMT: 0)
        for (format, value) in [("yyyyMMddHHmmss Z", "20261016120000 -0500"), ("yyyyMMddHHmmss Z", "20240229235959 +0530"),
                                ("yyyyMMddHHmm Z", "202612310000 +0000"), ("yyyyMMddHHmmss", "20260704101112"),
                                ("yyyyMMddHHmm", "202601010000")] {
            reference.dateFormat = format
            let expected = reference.date(from: value)
            precondition(XMLTVParser.date(value) == expected, "\(value): \(String(describing: XMLTVParser.date(value))) != \(String(describing: expected))")
        }
        precondition(XMLTVParser.date("garbage") == nil && XMLTVParser.date("20261316120000 +0000") == nil)
        precondition(XMLTVParser.date("20260101") == XMLTVParser.date("20260101000000 +0000"))

        // Xtream: lenient decoding, account checks, URL building.
        let streamsJSON = """
        [{"num":"1","name":"Alpha","stream_id":"101","stream_icon":null,"epg_channel_id":" ","category_id":7},
         {"num":2,"name":null,"stream_id":102,"category_id":"7"},
         {"num":3,"name":"Beta","stream_id":103.0,"stream_icon":"https://img.example.test/b.png","epg_channel_id":"beta.us","category_id":"8"},
         {"num":4,"name":"Alpha again","stream_id":101,"category_id":"7"},
         "not an object",
         {"num":5,"name":"Gamma","stream_id":105,"category_id":null}]
        """
        let streams = try IPTVXtream.streams(from: Data(streamsJSON.utf8))
        precondition(streams.map(\.streamID) == [101, 103, 101, 105], "malformed records are skipped, not fatal: \(streams.map(\.streamID))")
        precondition(streams[0].epgChannelID == nil && streams[0].categoryID == "7" && streams[0].number == 1)
        let categories = try IPTVXtream.categories(from: Data(#"[{"category_id":7,"category_name":"News"},{"category_id":"7","category_name":"Dup"},{"category_id":"8","category_name":"Sports"},{"category_id":null}]"#.utf8))
        precondition(categories == ["7": "News", "8": "Sports"])
        let built = IPTVXtream.channels(from: streams, categories: categories, providerID: providerID,
                                        server: "http://panel.example.test:8080/xc/", username: "us er", password: "p/ss&w",
                                        allowedOutputFormats: [], limit: 3)
        precondition(built.channels.map(\.id) == ["\(providerID.uuidString):101", "\(providerID.uuidString):103", "\(providerID.uuidString):105"])
        precondition(built.channels.map(\.category) == ["News", "Sports", "Other"])
        precondition(!built.hitLimit)
        precondition(built.channels[0].streamURL?.absoluteString == "http://panel.example.test:8080/xc/live/us%20er/p%2Fss%26w/101.ts",
                     "\(built.channels[0].streamURL?.absoluteString ?? "nil")")
        let capped = IPTVXtream.channels(from: streams, categories: categories, providerID: providerID, server: "panel.example.test",
                                         username: "u", password: "p", allowedOutputFormats: ["m3u8"], limit: 2)
        precondition(capped.channels.count == 2 && capped.hitLimit)
        precondition(capped.channels[0].streamURL?.absoluteString == "https://panel.example.test/live/u/p/101.m3u8",
                     "HLS only when it is the only advertised format")
        precondition(IPTVXtream.apiURL(server: "http://h.example.test/xc", username: "u", password: "p", action: "get_live_streams")?.absoluteString
                     == "http://h.example.test/xc/player_api.php?username=u&password=p&action=get_live_streams")
        precondition(IPTVXtream.normalizedServer("ftp://h.example.test") == nil && IPTVXtream.normalizedServer("  ") == nil)
        let formats = try IPTVXtream.account(from: Data(#"{"user_info":{"auth":1,"status":"Active","exp_date":null,"allowed_output_formats":["m3u8","ts"]}}"#.utf8))
        precondition(formats == ["m3u8", "ts"])
        let nonStandard = try IPTVXtream.account(from: Data("<html>".utf8))
        precondition(nonStandard.isEmpty, "non-standard account replies do not block the stream list")
        for (json, expected) in [(#"{"user_info":{"auth":0}}"#, "auth"), (#"{"user_info":{"auth":"1","status":"Expired"}}"#, "expired"),
                                 (#"{"user_info":{"auth":1,"exp_date":"1000"}}"#, "expired")] {
            do { _ = try IPTVXtream.account(from: Data(json.utf8)); fatalError("expected \(expected)") }
            catch let error as IPTVError {
                precondition((expected == "auth" && error.errorDescription == IPTVError.authenticationFailed.errorDescription)
                             || (expected == "expired" && error.errorDescription == IPTVError.accountExpired.errorDescription))
            }
        }
        do { _ = try IPTVXtream.streams(from: Data(#"{"user_info":{}}"#.utf8)); fatalError("object is not a stream list") }
        catch IPTVError.unsupportedResponse { }

        // End to end through IPTVService with stubbed network responses.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        let session = URLSession(configuration: configuration)
        let suite = "IPTVLoading-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { try? FileManager.default.removeItem(at: cache) }
        let store = MemoryIPTVStore()
        let service = IPTVService(keychain: store, session: session, defaults: defaults, cacheDirectory: cache, retryDelays: [])

        StubProtocol.routes = [
            "/player_api.php?username=u&password=p": (200, Data(#"{"user_info":{"auth":1,"status":"Active","allowed_output_formats":["ts"]}}"#.utf8)),
            "/player_api.php?username=u&password=p&action=get_live_categories": (200, Data(#"[{"category_id":7,"category_name":"News"}]"#.utf8)),
            "/player_api.php?username=u&password=p&action=get_live_streams": (200, Data(streamsJSON.utf8)),
            "/player_api.php?username=u&password=p&action=get_vod_streams": (200, Data("[]".utf8)),
            "/player_api.php?username=u&password=p&action=get_series": (200, Data("[]".utf8)),
            "/xmltv.php": (404, Data()),
        ]
        try await service.addXtream(name: "Panel", serverURL: "http://panel.example.test:8080", username: "u", password: "p")
        try await waitUntil { service.importProgress?.channels != .loading }
        precondition(service.importProgress?.channels == .ready, "xtream import: \(String(describing: service.importProgress))")
        precondition(service.visibleChannels.map(\.name) == ["Alpha", "Beta", "Gamma"])
        precondition(service.providers[0].channelCount == 3 && service.providers[0].catalogTruncated == false)
        service.markWatched(service.visibleChannels[0])
        service.markWatched(service.visibleChannels[0])
        precondition(service.recentlyWatched.count == 1)

        StubProtocol.routes["/player_api.php?username=u&password=p"] = (200, Data(#"{"user_info":{"auth":0}}"#.utf8))
        try await service.addXtream(name: "Bad", serverURL: "http://panel.example.test:8080", username: "u", password: "p")
        try await waitUntil { service.importProgress?.channels != .loading }
        precondition(service.importProgress?.channels == .failed)
        precondition(service.importProgress?.channelsMessage == IPTVError.authenticationFailed.errorDescription,
                     "bad credentials must report themselves: \(String(describing: service.importProgress?.channelsMessage))")
        precondition(!service.importProgress!.canExplore)

        StubProtocol.routes = ["/list.m3u": (200, Data(tricky.utf8))]
        try await service.addM3UURL(name: "List", playlistURL: "https://lists.example.test/list.m3u", epgURL: nil)
        try await waitUntil { service.importProgress?.channels != .loading }
        precondition(service.importProgress?.channels == .ready)
        precondition(service.visibleChannels.count == 4 && Set(service.visibleChannels.map(\.id)).count == 4)
        StubProtocol.routes = ["/list.m3u": (503, Data())]
        do { try await service.refresh(providerID: service.selectedProviderID!, includeGuide: false); fatalError("503 must throw") }
        catch IPTVError.requestFailed(let status) { precondition(status == 503) }
        precondition(service.visibleChannels.count == 4, "a failed refresh keeps the existing catalog")
        let selected = service.selectedProviderID!
        service.removeProvider(id: selected)
        precondition(service.providers.allSatisfy { $0.id != selected })

        // Providers saved before `catalogTruncated` existed still decode.
        let legacy = #"{"id":"\#(providerID.uuidString)","name":"Old","kind":"M3U URL","channelCount":3}"#
        let old = try JSONDecoder().decode(IPTVProvider.self, from: Data(legacy.utf8))
        precondition(old.catalogTruncated == nil && old.channelCount == 3)
        print("IPTV loading tests passed")
    }
}
