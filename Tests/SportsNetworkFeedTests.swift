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
        precondition(SportsFeedMapping.path(for: .collegeBasketballWomen) == "basketball/womens-college-basketball")
        let scoreboard = Data(#"{"events":[{"id":"401","date":"2026-11-23T20:00Z","status":{"type":{"state":"in","shortDetail":"Q2"}},"competitions":[{"date":"2026-11-23T20:00Z","competitors":[{"homeAway":"away","score":"12","team":{"displayName":"Boston Celtics"}},{"homeAway":"home","score":"18","team":{"displayName":"Los Angeles Lakers"}}]}]},{"id":"bad","competitions":[]}]}"#.utf8)
        let games = try SportsFeedMapping.games(scoreboard, league: .nba)
        precondition(games.count == 1 && games[0].isLive)
        precondition(games[0].awayScore == "12" && games[0].homeScore == "18")
        let summary = Data(#"{"header":{"id":"401"},"boxscore":{"teams":[{"homeAway":"away","statistics":[{"name":"rebounds","label":"REB","displayValue":"30"}]},{"homeAway":"home","statistics":[{"name":"rebounds","label":"REB","displayValue":"35"}]}],"players":[{"team":{"displayName":"Boston Celtics"},"statistics":[{"athletes":[{"athlete":{"displayName":"A Player"},"stats":["10","5"]}]}]}]},"news":{"articles":[{"headline":"Game report","links":{"web":{"href":"https://example.test/report"}}}]}}"#.utf8)
        let detail = try SportsFeedMapping.detail(summary, expectedID: "401")
        precondition(detail.statistics.first?.home == "35")
        precondition(detail.players.first?.name == "A Player")
        precondition(detail.news.first?.title == "Game report")
        precondition(SportsFeedMapping.path(for: .soccer, competitionKey: "eng.1") == "soccer/eng.1")
        precondition(SportsFeedMapping.path(for: .soccer, competitionKey: "fictitious.1") == nil)
        precondition(SportsSoccerRegistry.verified.count > 40)
        let chile = try SportsFeedMapping.games(scoreboard, league: .soccer, competitionKey: "chi.1")
        let uruguay = try SportsFeedMapping.games(scoreboard, league: .soccer, competitionKey: "uru.1")
        precondition(chile[0].competitionKey == "chi.1" && chile[0].id != uruguay[0].id,
                     "identically named competitions must not share details or identity")
        let tennis = Data(#"{"events":[{"name":"Open","groupings":[{"grouping":{"slug":"mens-singles"},"competitions":[{"id":"m1","date":"2026-11-23T20:00Z","timeValid":true,"status":{"type":{"state":"in","shortDetail":"Set 2"}},"round":{"displayName":"Quarterfinal"},"competitors":[{"id":"101","homeAway":"away","athlete":{"displayName":"First Player"},"linescores":[{"value":6.0},{"value":3.0}]},{"id":"102","homeAway":"home","athlete":{"displayName":"Second Player"},"linescores":[{"value":4.0},{"value":2.0}]}]}]},{"grouping":{"slug":"womens-singles"},"competitions":[{"id":"w1","date":"2026-11-23T21:00Z","status":{"type":{"state":"pre"}},"competitors":[{"id":"201","athlete":{"displayName":"Woman One"}},{"id":"202","athlete":{"displayName":"Woman Two"}}]}]},{"grouping":{"slug":"mens-doubles"},"competitions":[{"id":"d1","date":"2026-11-23T21:00Z","competitors":[{"athlete":{"displayName":"Pair One"}},{"athlete":{"displayName":"Pair Two"}}]}]}]}]}"#.utf8)
        let atp = try SportsFeedMapping.games(tennis, league: .atp)
        let wta = try SportsFeedMapping.games(tennis, league: .wta)
        precondition(atp.map(\.id) == ["espn|ATP|default|m1"] && wta.map(\.id) == ["espn|WTA|default|w1"])
        precondition(atp[0].awayScore == "6 3" && atp[0].round == "Quarterfinal")
        precondition(atp[0].sets.count == 2 && atp[0].sets[0].away == "6" && atp[0].sets[0].home == "4")
        precondition(atp[0].withChannels([]).sets[1].away == "3",
                     "stream matching must not discard exact match set scores")
        precondition(wta[0].sets.isEmpty, "unreported set scores must stay unavailable")
        let tennisNews = Data(#"{"articles":[{"headline":"First Player wins","links":{"web":{"href":"https://example.test/a"}},"categories":[{"athleteId":101}]},{"headline":"Unrelated","links":{"web":{"href":"https://example.test/b"}},"categories":[{"athleteId":999}]}]}"#.utf8)
        let relatedTennisNews = try SportsFeedMapping.tennisNews(tennisNews, playerIDs: atp[0].playerIDs)
        precondition(relatedTennisNews.news.count == 1)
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
            SportsListing(channel: channel("event", "NBA: Boston Celtics vs Los Angeles Lakers"), programs: []),
            SportsListing(channel: channel("generic", "NBA Sports"), programs: [])
        ]
        let matched = SportsFeedMatcher.channels(for: games[0], listings: listings, now: now)
        precondition(matched.map(\.id) == ["event"], "generic broadcaster must not be inferred")
        let weaker = (0..<24).reversed().map { index in
            SportsListing(channel: channel(String(format: "infer-%02d", index),
                                           "Boston Celtics and Los Angeles Lakers"), programs: [])
        }
        let ranked = SportsFeedMatcher.channels(for: games[0], listings: weaker + listings, now: now)
        precondition(ranked.count == 24 && ranked.first?.id == "event",
                     "A stronger match late in the catalog must outrank early candidates")
        precondition(ranked.dropFirst().first?.id == "infer-00", "Tie order must be deterministic")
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

        precondition(SportsFeedMapping.supportsStandings(.nba))
        precondition(!SportsFeedMapping.supportsStandings(.atp))
        let standingsJSON = Data(#"""
        {"name":"National Basketball Association","children":[
          {"id":"east","name":"Eastern Conference","standings":{"entries":[
            {"team":{"id":"1","displayName":"Boston Celtics","abbreviation":"BOS"},
             "stats":[{"name":"wins","displayValue":"20"},{"name":"losses","displayValue":"5"},
                      {"name":"winPercent","displayValue":".800"},{"name":"gamesBehind","displayValue":"-"},
                      {"name":"streak","displayValue":"W4"},{"name":"playoffSeed","displayValue":"1"}]},
            {"team":{"id":"2","displayName":"Milwaukee Bucks","abbreviation":"MIL"},
             "stats":[{"name":"wins","displayValue":"5"},{"name":"losses","displayValue":"29"},
                      {"name":"winPercent","displayValue":".147"},{"name":"gamesBehind","displayValue":"20.5"},
                      {"name":"streak","displayValue":"L11"},{"name":"playoffSeed","displayValue":"15"}]}
          ]}},
          {"id":"west","name":"Western Conference","standings":{"entries":[
            {"team":{"id":"3","displayName":"Oklahoma City Thunder","abbreviation":"OKC"},
             "stats":[{"name":"wins","displayValue":"25"},{"name":"losses","displayValue":"3"},
                      {"name":"winPercent","displayValue":".893"},{"name":"gamesBehind","displayValue":"-"},
                      {"name":"streak","displayValue":"W8"},{"name":"playoffSeed","displayValue":"1"}]}
          ]}}
        ]}
        """#.utf8)
        let table = try SportsFeedMapping.standings(standingsJSON, league: .nba)
        precondition(table.groups.map(\.name) == ["Eastern Conference", "Western Conference"])
        precondition(table.groups[0].teams.count == 2)
        precondition(table.groups[0].teams[0].name == "Boston Celtics")
        precondition(table.groups[0].teams[0].wins == "20" && table.groups[0].teams[0].seed == "1")
        precondition(table.groups[1].teams[0].name == "Oklahoma City Thunder")
        let soccerStandings = Data(#"""
        {"name":"English Premier League","children":[
          {"id":"eng.1","name":"English Premier League","standings":{"entries":[
            {"team":{"id":"359","displayName":"Arsenal"},
             "stats":[{"name":"wins","displayValue":"12"},{"name":"ties","displayValue":"5"},
                      {"name":"losses","displayValue":"1"},{"name":"points","displayValue":"41"},
                      {"name":"pointDifferential","displayValue":"+15"},{"name":"gamesPlayed","displayValue":"18"}]}
          ]}}
        ]}
        """#.utf8)
        let epl = try SportsFeedMapping.standings(soccerStandings, league: .soccer)
        precondition(epl.groups.count == 1 && epl.groups[0].teams[0].points == "41")
        precondition(epl.groups[0].teams[0].ties == "5")

        print("SportsNetworkFeedTests passed")
    }
}
// host-test-extra: CubbieStreamPlayerLab/Sports/SportsHubCatalog.swift
// host-test-extra: CubbieStreamPlayerLab/Sports/SportsNetworkFeed.swift
// host-test-extra: CubbieStreamPlayerLab/Sports/SportsSoccerRegistry.swift
