import Foundation
import SwiftUI
// Compile the actual donor-port views on the host, not UI stand-ins or a simulator.
// host-test-extra: CubbieStreamPlayerLab/App/LiveTVHomeModel.swift
// host-test-extra: CubbieStreamPlayerLab/App/Build111LiveTVHome.swift
// host-test-extra: CubbieStreamPlayerLab/App/Build111LiveTVAdapter.swift
// host-test-extra: CubbieStreamPlayerLab/App/Build111LiveTVWatchDetailsView.swift
// host-test-extra: CubbieStreamPlayerLab/App/Build111LiveTVWatchGuide.swift
// host-test-extra: CubbieStreamPlayerLab/App/Build111LiveTVGuideListRow.swift
// host-test-extra: CubbieStreamPlayerLab/App/IPTVGuideViews.swift
// host-test-extra: CubbieStreamPlayerLab/App/IPTVGuideListView.swift

@main
struct Build111LiveTVTests {
    @MainActor static func main() throws {
        let a = UUID(), b = UUID()
        func channel(_ index: Int, provider: UUID = a, playable: Bool = true) -> IPTVChannel {
            IPTVChannel(id: "\(provider):\(index)", providerID: provider, guideID: "epg\(index)",
                        name: "Station \(index)", streamURL: playable ? URL(string: "https://fixture.invalid/live/\(index)") : nil,
                        logoURL: nil, category: "News", number: nil)
        }
        let recents = (0..<10).map { channel($0) }
        let favorites = (5..<17).map { channel($0) }
        let sections = Build111LiveTVHomeSections(recents: recents, favorites: favorites, isPlayable: { $0.streamURL != nil })
        precondition(sections.continueWatching.map(\.id) == Array(recents.prefix(3)).map(\.id))
        precondition(sections.recentlyWatched.map(\.id) == Array(recents.dropFirst(3)).map(\.id))
        precondition(Set(sections.featured.map(\.id)).count == 6)
        precondition(sections.featured.map(\.id) == Array(recents.prefix(6)).map(\.id))
        precondition(sections.lineup.count == 12)
        let distinct = Build111LiveTVHomeSections(recents: [channel(1)], favorites: [channel(1, provider: b)], isPlayable: { _ in true })
        precondition(distinct.featured.count == 2, "Same-name channels from different providers stay distinct")
        var fetchedCatalog = false
        func providerChannels() -> [IPTVChannel] { fetchedCatalog = true; return recents }
        precondition(LiveTVPlaybackContext.channels(for: recents[0], route: [recents[0]],
                                                   providerChannels: providerChannels()).count == 1)
        precondition(!fetchedCatalog, "The original route must not eagerly scan the provider catalog")
        precondition(LiveTVPlaybackContext.channels(for: recents[1], route: [recents[0]],
                                                   providerChannels: providerChannels()) == recents)
        precondition(fetchedCatalog)
        let otherProvider = channel(1, provider: b)
        precondition(LiveTVPlaybackContext.channels(for: otherProvider, route: recents,
                                                   providerChannels: []).map(\.id) == [otherProvider.id])
        let noStream = Build111LiveTVHomeSections(recents: [channel(0, playable: false)], favorites: [], isPlayable: { $0.streamURL != nil })
        precondition(noStream.featured.isEmpty)
        precondition(Build111LiveTVHomeSelection.categories(from: (0..<50).map(String.init)).count == 8)
        precondition(Build111LiveTVHomeMetrics.continueSize == CGSize(width: 280, height: 158))
        precondition(Build111LiveTVHomeMetrics.lineupSize == CGSize(width: 120, height: 76))
        precondition(Build111LiveTVHomeMetrics.categorySize == CGSize(width: 104, height: 92))
        var actions: [String] = []
        let callbacks = Build111LiveTVHomeActions(browse: {
            switch $0 { case .channels: actions.append("channels"); case .favorites: actions.append("favorites"); case .category: break }
        }, showGuide: { actions.append("guide") })
        Build111LiveTVHomeQuickDestination.allCases.forEach { $0.activate(callbacks) }
        precondition(actions == ["guide", "channels", "favorites"])
        let policy = Build111LiveTVHomeCarouselPolicy.self
        precondition(policy.page(after: "b", in: ["a", "b"]) == "a")
        precondition(policy.selection(keeping: "removed", in: ["new"]) == "new")
        precondition(policy.shouldRotate(candidateCount: 2, enabled: true, visible: true, interacting: false,
                                         infoPresented: false, reduceMotion: false, voiceOver: false))
        for pause in 0..<5 {
            precondition(!policy.shouldRotate(candidateCount: 2, enabled: true, visible: pause != 0, interacting: pause == 1,
                                              infoPresented: pause == 2, reduceMotion: pause == 3, voiceOver: pause == 4))
        }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func program(_ index: Int, offset: TimeInterval, duration: TimeInterval = 1800) -> EPGProgram {
            EPGProgram(id: "p\(index)", channelID: "epg0", title: "Program \(index)",
                       startDate: now.addingTimeInterval(offset), endDate: now.addingTimeInterval(offset + duration), synopsis: nil)
        }
        let schedule = [program(0, offset: -900)] + (1...12).map { program($0, offset: Double($0) * 1800) }
        let details = Build111LiveTVWatchDetails.make(channel: recents[0], programs: schedule.reversed(), now: now)
        precondition(details.current?.title == "Program 0" && details.progress == 0.5)
        precondition(details.current?.subtitle == nil && details.current?.episode == nil)
        precondition(details.upcoming.count == 6 && details.upcoming.first?.title == "Program 1")
        precondition(Build111LiveTVWatchDetails.make(channel: recents[0], programs: [], now: now).current == nil)
        precondition(Build111LiveTVWatchDetails.remainingText(end: now.addingTimeInterval(3900), now: now) == "1 hr 5 min left")
        precondition(Build111LiveTVHomeText.elapsedFraction(program(0, offset: 900), at: now) == 0)
        precondition(Build111LiveTVHomeChannelInfo.summary("  ") == nil)

        let root = try String(contentsOfFile: "CubbieStreamPlayerLab/App/AppViews.swift", encoding: .utf8)
        let live = try String(contentsOfFile: "CubbieStreamPlayerLab/App/IPTVViews.swift", encoding: .utf8)
        precondition(!root.contains("LiveTVClassicDock(") && !live.contains("LiveTVClassicDock("))
        precondition(root.contains("MoviesModeSelector(mode: $moviesMode") && root.contains("MoviesModeSelector(mode: $showsMode"))
        precondition(!root.contains("liveCanMinimize") && !root.contains("liveRootVisible"))
        precondition(live.contains(".fullScreenCover(item: $route)") && live.contains(".navigationDestination(isPresented: Binding("))
        print("Build 111: bounded original rails/metrics, navigation actions, hero pause policy, real EPG details, provider identity and dock isolation passed; actual port views compiled on host")
    }
}
