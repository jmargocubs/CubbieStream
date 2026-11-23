import Foundation

@main
struct SportsHubTests {
    @MainActor static func main() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let firstProvider = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let secondProvider = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        func channel(_ id: String, provider: UUID = firstProvider, name: String = "NBA HD") -> IPTVChannel {
            IPTVChannel(id: id, providerID: provider, guideID: "nba.guide", name: name,
                        streamURL: URL(string: "https://stream.example.test/\(id).m3u8"),
                        logoURL: nil, category: "Sports", number: nil)
        }
        func program(_ title: String, id: String = "game") -> EPGProgram {
            EPGProgram(id: id, channelID: "nba.guide", title: title,
                       startDate: now.addingTimeInterval(-900), endDate: now.addingTimeInterval(7_200),
                       synopsis: nil)
        }
        let game = program("NBA: Boston Celtics at Los Angeles Lakers")
        let listings = [SportsListing(channel: channel("one"), programs: [game]),
                        SportsListing(channel: channel("two"), programs: [game])]
        let events = SportsHubCatalog.events(from: listings, now: now)
        precondition(events.count == 1, "duplicate guide broadcasts should be one event")
        precondition(events[0].channels.map(\.id) == ["one", "two"])
        precondition(events[0].away == "Boston Celtics" && events[0].home == "Los Angeles Lakers")
        precondition(events[0].league == .nba && events[0].isLive(at: now))

        let otherAccount = SportsHubCatalog.events(from: listings + [
            SportsListing(channel: channel("three", provider: secondProvider), programs: [game])
        ], now: now)
        precondition(otherAccount.count == 2, "provider accounts must not merge")
        precondition(SportsHubCatalog.parse("NBA: Boston Celtics at Los Angeles Lakers (Replay)",
                                             channel: channel("one")) == nil)
        precondition(SportsHubCatalog.parse("NBA Tonight", channel: channel("one")) == nil)
        precondition(SportsHubCatalog.parse("Iowa vs Iowa State", channel: channel("plain", name: "News")) == nil)
        let college = SportsHubCatalog.parse("College Football: Sam Houston at Jacksonville State",
                                             channel: channel("college", name: "College Sports"))
        precondition(college?.league == .collegeFootball && college?.away == "Sam Houston")
        precondition(SportsHubCatalog.parse("College Football: Iowa vs Northwestern (Replay)",
                                             channel: channel("college")) == nil)

        let store = SportsHubStore()
        store.update(providerID: firstProvider, listings: listings, now: now)
        precondition(store.events.count == 1 && !store.isShowingCachedGuide)
        store.update(providerID: firstProvider,
                     listings: [SportsListing(channel: channel("one"), programs: [])], now: now)
        precondition(store.events.count == 1 && store.isShowingCachedGuide,
                     "transient empty guide should retain an explicitly labelled snapshot")
        store.selectedLeague = .nfl
        precondition(store.visibleEvents.isEmpty)
        store.update(providerID: secondProvider,
                     listings: [SportsListing(channel: channel("three", provider: secondProvider), programs: [])],
                     now: now)
        precondition(store.events.isEmpty && !store.isShowingCachedGuide,
                     "cached guide must not cross accounts")
        print("SportsHubTests passed")
    }
}
// host-test-extra: CubbieStreamPlayerLab/Sports/SportsHubCatalog.swift
// host-test-extra: CubbieStreamPlayerLab/Sports/SportsHubStore.swift
