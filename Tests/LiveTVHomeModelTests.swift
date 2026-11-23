import Foundation
// host-test-extra: CubbieStreamPlayerLab/App/LiveTVHomeModel.swift

private func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { fatalError("FAIL: \(message)") }
}

@main
struct LiveTVHomeModelTests {
    static func main() {
        check(IPTVHomeContentState.resolve(hasProviders: false, isLoading: true,
                                           errorMessage: "ignored", channelCount: 0) == .setup,
              "unconfigured Home shows setup before loading")
        check(IPTVHomeContentState.resolve(hasProviders: true, isLoading: true,
                                           errorMessage: nil, channelCount: 0) == .loading,
              "Home shows import/loading state")
        check(IPTVHomeContentState.resolve(hasProviders: true, isLoading: false,
                                           errorMessage: "offline", channelCount: 0) == .failed("offline"),
              "Home shows recoverable error")
        check(IPTVHomeContentState.resolve(hasProviders: true, isLoading: false,
                                           errorMessage: nil, channelCount: 0) == .noChannels,
              "empty provider has an explicit Home state")
        check(IPTVHomeContentState.resolve(hasProviders: true, isLoading: true,
                                           errorMessage: "refresh failed", channelCount: 1) == .ready,
              "cached channels keep Home usable during refresh errors")
        let provider = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        let other = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
        let now = Date(timeIntervalSince1970: 1_704_110_400)
        func channel(_ index: Int, providerID: UUID = provider) -> IPTVChannel {
            IPTVChannel(id: "\(providerID):\(index)", providerID: providerID, guideID: "ch\(index)",
                        name: "Channel \(index)", streamURL: URL(string: "https://example.test/\(index)"),
                        logoURL: nil, category: "News", number: nil)
        }
        func program(_ name: String, channel: IPTVChannel, start: TimeInterval,
                     duration: TimeInterval = 1800) -> EPGProgram {
            EPGProgram(id: "\(channel.id)|\(name)", channelID: channel.guideID ?? "", title: name,
                       startDate: now.addingTimeInterval(start),
                       endDate: now.addingTimeInterval(start + duration), synopsis: nil)
        }

        let recents = (0..<11).map { channel($0) } + [channel(99, providerID: other)]
        let favorites = (0..<15).map { channel($0) } + [channel(99, providerID: other)]
        var inspected = Set<String>()
        let sections = IPTVHomeSections.build(providerID: provider, recents: recents,
                                               favorites: favorites, now: now) { value in
            inspected.insert(value.id)
            if value.id == channel(0).id {
                return [program("On now", channel: value, start: -600),
                        program("Later", channel: value, start: 3600),
                        program("Soon", channel: value, start: 1800)]
            }
            if value.id == channel(1).id {
                return [program("Past", channel: value, start: -3600),
                        program(" ", channel: value, start: 900)]
            }
            return [program("Next \(value.name)", channel: value, start: Double(2400 + Int(value.number ?? "0")!))]
        }
        check(sections.continueWatching.count == 3, "continue watching is bounded")
        check(sections.recentlyWatched.count == 7, "remaining recents are split without repetition")
        check(sections.favorites.count == 12, "favorites are bounded")
        check(inspected.count == 12, "overlapping rails query each channel guide once")
        check(sections.continueWatching.first?.current?.title == "On now", "only a real current listing is shown")
        check(sections.continueWatching[1].current == nil, "past listings do not become current")
        check(sections.upNext.count == 8, "up next is bounded")
        check(sections.upNext.first?.program.title == "Soon", "earliest real future listing wins")
        check(!sections.upNext.contains { $0.channel.id == channel(1).id }, "blank future titles are omitted")
        check(sections.upNext.allSatisfy { $0.program.startDate > now }, "no invented or past up next")

        let empty = IPTVHomeSections.build(providerID: nil, recents: recents, favorites: favorites,
                                            now: now) { _ in fatalError("no provider must not query EPG") }
        check(empty.continueWatching.isEmpty && empty.upNext.isEmpty, "no provider has an empty home")
        let scoped = IPTVHomeSections.build(providerID: provider,
                                             recents: [channel(99, providerID: other)],
                                             favorites: [channel(99, providerID: other)],
                                             now: now) { _ in fatalError("other provider must not query EPG") }
        check(scoped.favorites.isEmpty && scoped.continueWatching.isEmpty, "provider switch cannot leak rails")
        let sharedGuide = IPTVHomeSections.build(providerID: provider, recents: [],
                                                   favorites: [channel(0), channel(1)], now: now) { value in
            [EPGProgram(id: value.id, channelID: "SHARED", title: "Same listing",
                        startDate: now.addingTimeInterval(600),
                        endDate: now.addingTimeInterval(1800), synopsis: nil)]
        }
        check(sharedGuide.upNext.count == 1, "aliased channels do not duplicate one guide listing")
        print("Live TV Home model tests passed")
    }
}
