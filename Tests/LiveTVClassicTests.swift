import Foundation

@main
struct LiveTVClassicTests {
    static func main() {
        precondition(LiveTVMode.allCases == [.home, .guide, .favorites, .channels, .search])
        precondition(LiveTVMode.favorites.icon(selected: true) == "star.fill")
        precondition(LiveTVGuideMode.initial == .list)
        precondition(LiveTVGuideMode.allCases == [.list, .grid])
        precondition(LiveTVGuideRowAnchor.index(at: -10, rowHeight: 100, count: 40_000) == 0)
        precondition(LiveTVGuideRowAnchor.index(at: 23_100, rowHeight: 100, count: 40_000) == 231)
        precondition(LiveTVGuideRowAnchor.index(at: 4_000_000, rowHeight: 100, count: 40_000) == 39_999)

        let a = UUID(), b = UUID()
        func channel(_ index: Int, provider: UUID = a) -> IPTVChannel {
            IPTVChannel(id: "\(provider):\(index)", providerID: provider, guideID: "\(provider):epg\(index)",
                        name: "Channel \(index)", streamURL: URL(string: "https://fixture.invalid/\(provider)/\(index)"),
                        logoURL: nil, category: "Category \(index % 40)", number: nil)
        }
        let duplicate = channel(39_999, provider: b)
        let channels = (0..<40_000).map { channel($0) } + [duplicate]
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let time = ContinuousClock()
        let catalogStart = time.now
        let catalog = IPTVGuideCatalog(channels: channels, providerID: a)
        let catalogDuration = catalogStart.duration(to: time.now)
        let filterStart = time.now
        let filtered = catalog.rows(category: "Category 39", favoritesOnly: false, favoriteIDs: [])
        let preview = catalog.preview(category: "Category 39", limit: 8)
        let filterDuration = filterStart.duration(to: time.now)
        precondition(filtered.count == 1000 && preview == Array(filtered.prefix(8)))
        precondition(catalog.channels(for: [duplicate.id]).isEmpty)
        precondition(catalog.favorites(for: [duplicate.id, channels[39_999].id]).map(\.id) == [channels[39_999].id])
        precondition(catalog.channels(for: [channels[339].id, channels[12].id]).map(\.id) ==
                     [channels[339].id, channels[12].id])

        let docs = IPTVChannelSearchEngine.build(channels: catalog.channels)
        let channelSearchStart = time.now
        let channelMatches = IPTVChannelSearchEngine.search(docs, query: "channel 39999", limit: 400)
        let channelSearchDuration = channelSearchStart.duration(to: time.now)
        precondition(channelMatches.first?.channel == channels[39_999])
        precondition(IPTVChannelSearchEngine.search(docs, query: "Category 39", limit: 400).count == 400)

        let programs = catalog.channels.enumerated().map { index, channel in
            EPGProgram(id: channel.id, channelID: channel.guideID!, title: index == 39_999 ? "Future Derby" : "Current bulletin",
                       startDate: now.addingTimeInterval(index == 39_999 ? 1800 : -1800),
                       endDate: now.addingTimeInterval(3600), synopsis: nil)
        }
        let guide = IPTVProviderGuide(programs: programs, aliases: [:], fetchedAt: now)
        let programSearchStart = time.now
        let programMatches = guide.searchChannels(channels, providerID: a, query: "future derby", now: now, limit: 120)
        let programDuration = programSearchStart.duration(to: time.now)
        precondition(programMatches.map(\.channel) == [channels[39_999]])
        precondition(programMatches[0].channel.streamURL != duplicate.streamURL)
        precondition(guide.searchChannels(channels, providerID: b, query: "future derby", now: now, limit: 120).isEmpty)
        precondition(guide.searchChannels(channels, providerID: a, query: "bulletin", now: now, limit: 120).count == 120)
        precondition(IPTVProviderGuide.empty.programs(for: channels[0]).isEmpty && channels[0].streamURL != nil)
        precondition(guide.searchChannels(channels, providerID: a, query: "derby",
                    now: now.addingTimeInterval(7200), limit: 120).isEmpty)

        var playback = PlaybackSessionState()
        precondition(playback.begin(mediaID: channels[39_999].id, presentation: .inline))
        playback.minimize()
        playback.restoreInlineIfMinimized()
        precondition(playback.generation == 1 && playback.presentation == .inline)
        precondition(!playback.begin(mediaID: channels[39_999].id, presentation: .inline))
        precondition(playback.begin(mediaID: duplicate.id, presentation: .inline) && playback.generation == 2)
        print("Live TV 40,000-channel host fixture: catalog \(catalogDuration), category filter + preview \(filterDuration), indexed channel search \(channelSearchDuration), program search \(programDuration)")
    }
}
