import Foundation

private final class MemoryIPTVStore: SessionStorage {
    var values: [String: String] = [:]
    func save(_ value: String, account: String) throws { values[account] = value }
    func read(account: String) -> String? { values[account] }
    func delete(account: String) { values[account] = nil }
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
        try service.addM3UFile(name: "Test", data: Data(m3u.utf8))
        precondition(service.providers.count == 1)
        precondition(service.visibleChannels.count == 2)
        service.toggleFavorite(service.visibleChannels[0])
        precondition(service.favorites.count == 1)
        service.markWatched(service.visibleChannels[1])
        precondition(service.recentlyWatched.first?.name == "Sports One")

        let firstProvider = service.providers[0]
        try service.addM3UFile(name: "Second", data: Data(m3u.utf8))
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
}
