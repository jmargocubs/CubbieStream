import Foundation

private actor FeedTransport: SportsHTTPTransport {
    private(set) var calls = 0
    let body: Data
    init(body: Data) { self.body = body }
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        calls += 1
        let response = HTTPURLResponse(url: request.url!, statusCode: 200,
                                       httpVersion: nil, headerFields: ["ETag": "fixture"])!
        return (body, response)
    }
}

@main
struct SportsNetworkFeedTests {
    static func main() async throws {
        let scoreboard = Data(#"{"events":[{"id":"401","date":"2026-11-23T20:00Z","status":{"type":{"state":"in","shortDetail":"Q2"}},"competitions":[{"date":"2026-11-23T20:00Z","competitors":[{"homeAway":"away","score":"12","team":{"displayName":"Boston Celtics"}},{"homeAway":"home","score":"18","team":{"displayName":"Los Angeles Lakers"}}]}]},{"id":"bad","competitions":[]}]}"#.utf8)
        let games = try SportsFeedMapping.games(scoreboard, league: .nba)
        precondition(games.count == 1 && games[0].isLive)
        precondition(games[0].awayScore == "12" && games[0].homeScore == "18")
        let summary = Data(#"{"header":{"id":"401"},"boxscore":{"teams":[{"homeAway":"away","statistics":[{"name":"rebounds","label":"REB","displayValue":"30"}]},{"homeAway":"home","statistics":[{"name":"rebounds","label":"REB","displayValue":"35"}]}],"players":[{"team":{"displayName":"Boston Celtics"},"statistics":[{"athletes":[{"athlete":{"displayName":"A Player"},"stats":["10","5"]}]}]}]},"news":{"articles":[{"headline":"Game report","links":{"web":{"href":"https://example.test/report"}}}]}}"#.utf8)
        let detail = try SportsFeedMapping.detail(summary, expectedID: "401")
        precondition(detail.statistics.first?.home == "35")
        precondition(detail.players.first?.name == "A Player")
        precondition(detail.news.first?.title == "Game report")
        do {
            _ = try SportsFeedMapping.detail(summary, expectedID: "other")
            preconditionFailure("Mismatched summary ID must be rejected")
        } catch SportsFeedError.invalidResponse {}

        let provider = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        func channel(_ id: String, _ name: String) -> IPTVChannel {
            IPTVChannel(id: id, providerID: provider, guideID: id, name: name,
                        streamURL: URL(string: "https://example.test/\(id).m3u8"),
                        logoURL: nil, category: "Sports", number: nil)
        }
        let now = games[0].start.addingTimeInterval(1200)
        let listings = [
            SportsListing(channel: channel("event", "NBA Boston Celtics vs Los Angeles Lakers"), programs: []),
            SportsListing(channel: channel("generic", "NBA Sports"), programs: [])
        ]
        let matched = SportsFeedMatcher.channels(for: games[0], listings: listings, now: now)
        precondition(matched.map(\.id) == ["event"], "generic broadcaster must not be inferred")
        let playable = games[0].withChannels(matched)
        precondition(playable.watchEvent(now: now) != nil)

        let sleeperTeams = Data(#"[{"team":"BAL","metadata":{"full_name":"Baltimore Ravens"}},{"team":"CIN","metadata":{"full_name":"Cincinnati Bengals"}}]"#.utf8)
        let sleeperScores = Data(#"[{"game_id":"nfl-1","start_time":1795464000000,"status":"in_progress","metadata":{"home_team":"BAL","away_team":"CIN","home_score":17,"away_score":10,"is_in_progress":true}},{"game_id":"missing","start_time":1795464000000,"status":"in_progress","metadata":{}}]"#.utf8)
        let sleeperDay = Date(timeIntervalSince1970: 1_795_464_000)
        let sleeper = try SportsSleeperMapping.games(sleeperScores, teams: sleeperTeams, on: sleeperDay)
        precondition(sleeper.count == 1 && sleeper[0].home == "Baltimore Ravens")
        precondition(sleeper[0].isLive && sleeper[0].awayScore == "10")

        let transport = FeedTransport(body: scoreboard)
        let cache = SportsResponseCache(transport: transport, minimumInterval: 0)
        let url = URL(string: "https://site.api.espn.com/test")!
        async let first = cache.load(url, ttl: 60)
        async let second = cache.load(url, ttl: 60)
        let (one, two) = try await (first, second)
        precondition(one.data == two.data && !one.stale)
        let calls = await transport.calls
        precondition(calls == 1, "same-key requests must coalesce")
        print("SportsNetworkFeedTests passed")
    }
}
// host-test-extra: CubbieStreamPlayerLab/Sports/SportsHubCatalog.swift
// host-test-extra: CubbieStreamPlayerLab/Sports/SportsNetworkFeed.swift
