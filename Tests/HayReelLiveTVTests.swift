import Foundation
import SwiftUI
// Compile the Live TV views on the host. Assertions cover behavior, not donor card sizes.
// host-test-extra: CubbieStreamPlayerLab/App/LiveTVHomeModel.swift
// host-test-extra: CubbieStreamPlayerLab/App/HayReelLiveTVHome.swift
// host-test-extra: CubbieStreamPlayerLab/App/HayReelLiveTVChrome.swift
// host-test-extra: CubbieStreamPlayerLab/App/HayReelLiveTVWatchDetailsView.swift
// host-test-extra: CubbieStreamPlayerLab/App/HayReelLiveTVWatchGuide.swift
// host-test-extra: CubbieStreamPlayerLab/App/HayReelLiveTVGuideListRow.swift
// host-test-extra: CubbieStreamPlayerLab/App/IPTVGuideViews.swift
// host-test-extra: CubbieStreamPlayerLab/App/IPTVGuideListView.swift

@main
struct HayReelLiveTVTests {
    @MainActor static func main() throws {
        let a = UUID(), b = UUID()
        func channel(_ index: Int, provider: UUID = a, playable: Bool = true, category: String = "News") -> IPTVChannel {
            IPTVChannel(id: "\(provider.uuidString):\(index)", providerID: provider, guideID: "epg\(index)",
                        name: "Station \(index)", streamURL: playable ? URL(string: "https://fixture.invalid/live/\(index)") : nil,
                        logoURL: nil, category: category, number: nil)
        }
        let recents = (0..<10).map { channel($0) }
        let favorites = (5..<17).map { channel($0) }
        let sections = HayReelLiveTVHomeSections(recents: recents, favorites: favorites, isPlayable: { $0.streamURL != nil })
        precondition(sections.continueWatching.map(\.id) == Array(recents.prefix(3)).map(\.id), "continue is the newest three")
        precondition(sections.recentlyWatched.map(\.id) == Array(recents.dropFirst(3)).map(\.id), "recent rail does not repeat continue")
        precondition(sections.featured.map(\.id) == Array(recents.prefix(6)).map(\.id), "featured prefers playable recents")
        precondition(sections.lineup.count == 12, "favorites lineup is capped")
        let distinct = HayReelLiveTVHomeSections(
            recents: [channel(1)], favorites: [channel(1, provider: b)], isPlayable: { _ in true })
        precondition(distinct.featured.count == 2, "channels stay distinct by id, not display name")
        let blocked = HayReelLiveTVHomeSections(
            recents: [channel(0, playable: false)], favorites: [], isPlayable: { $0.streamURL != nil })
        precondition(blocked.featured.isEmpty, "an unplayable channel is not featured")
        precondition(blocked.continueWatching.count == 1, "history still shows a channel that cannot play")
        precondition(HayReelLiveTVHomeSelection.categories(from: (0..<50).map(String.init)).count == 8)
        precondition(HayReelLiveTVHomeSelection.lineup(from: favorites, limit: 0).isEmpty)
        precondition(HayReelLiveTVCategorySymbol.symbol(for: "Sports News") == "sportscourt.fill")
        precondition(HayReelLiveTVCategorySymbol.symbol(for: "Local Weather") == "cloud.sun.fill")
        precondition(HayReelLiveTVCategorySymbol.symbol(for: "Something Else") == HayReelLiveTVCategorySymbol.fallback)

        var fetchedCatalog = false
        func providerChannels() -> [IPTVChannel] { fetchedCatalog = true; return recents }
        precondition(LiveTVPlaybackContext.channels(for: recents[0], route: [recents[0]],
                                                   providerChannels: providerChannels()).count == 1)
        precondition(!fetchedCatalog, "a route that already contains the channel must not scan the catalog")
        precondition(LiveTVPlaybackContext.channels(for: recents[1], route: [recents[0]],
                                                   providerChannels: providerChannels()) == recents)
        precondition(fetchedCatalog)
        let other = channel(1, provider: b)
        precondition(LiveTVPlaybackContext.channels(for: other, route: recents, providerChannels: []).map(\.id) == [other.id])
        precondition(LiveTVGuideRowAnchor.index(at: 250, rowHeight: 100, count: 4) == 2)
        precondition(LiveTVGuideRowAnchor.index(at: .nan, rowHeight: 100, count: 4) == 0)

        var actions: [String] = []
        let callbacks = HayReelLiveTVHomeActions(browse: {
            switch $0 {
            case .channels: actions.append("channels")
            case .favorites: actions.append("favorites")
            case .category(let name): actions.append(name)
            }
        }, showGuide: { actions.append("guide") })
        HayReelLiveTVHomeQuickDestination.allCases.forEach { $0.activate(callbacks) }
        precondition(actions == ["guide", "channels", "favorites"])

        let policy = HayReelLiveTVHomeCarouselPolicy.self
        precondition(policy.page(after: "b", in: ["a", "b"]) == "a")
        precondition(policy.page(after: nil, in: ["only"]) == nil)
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
        let details = HayReelLiveTVWatchSchedule.make(channel: recents[0], programs: schedule.reversed(), now: now)
        precondition(details.current?.title == "Program 0" && details.progress == 0.5)
        precondition(details.current?.subtitle == nil && details.current?.episode == nil)
        precondition(details.upcoming.count == 6 && details.upcoming.first?.title == "Program 1")
        precondition(HayReelLiveTVWatchSchedule.make(channel: recents[0], programs: [], now: now).current == nil)
        precondition(HayReelLiveTVPresentation.remainingText(end: now.addingTimeInterval(3900), at: now) == "1 hr 5 min left")
        precondition(HayReelLiveTVWatchSchedule.durationText(start: now, end: now.addingTimeInterval(75 * 60)) == "1 hr 15 min")
        precondition(HayReelLiveTVWatchSchedule.startsInText(start: now.addingTimeInterval(12 * 60), now: now) == "Starts in 12 min")
        precondition(HayReelLiveTVWatchSchedule.startsInText(start: now, now: now) == "Starting now")
        precondition(HayReelLiveTVHomeText.elapsedFraction(program(0, offset: 900), at: now) == 0)
        precondition(HayReelLiveTVHomeChannelInfo.summary("  ") == nil)
        precondition(HayReelLiveTVWatchTab.details.title == "Details" && HayReelLiveTVWatchTab.guide.title == "Guide")

        precondition(IPTVGuideMetrics.compact.rowHeight == 54 && IPTVGuideMetrics.regular.channelColumnWidth == 116,
                     "shared guide geometry stays on the tvOS contract")
        precondition(IPTVGuideCellCache.capacity == 96)

        let live = try String(contentsOfFile: "CubbieStreamPlayerLab/App/IPTVViews.swift", encoding: .utf8)
        let home = try String(contentsOfFile: "CubbieStreamPlayerLab/App/HayReelHomeView.swift", encoding: .utf8)
        precondition(live.contains(".navigationDestination(item: $route)"))
        precondition(!live.contains("fullScreenCover"))
        precondition(!live.contains("Build111"))
        precondition(home.contains("HayReelLiveTVContinueCard"))
        precondition(!home.contains("Build111"))
        print("HayReel Live TV: rails, guide contract, watch schedule, and push navigation passed")
    }
}
