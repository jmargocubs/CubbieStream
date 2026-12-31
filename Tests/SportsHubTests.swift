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
        let plan = SportsWatchPlan(channel: events[0].channels[0], event: events[0], now: now)
        precondition(plan?.inline == true && plan?.channels.map(\.id) == ["one", "two"],
                     "event watch must enter the shared inline session with all playable choices")
        precondition(SportsWatchPlan(channel: channel("unrelated"), event: events[0], now: now) == nil)
        precondition(SportsWatchPlan(channel: events[0].channels[0], event: events[0],
                                    now: now.addingTimeInterval(8_000)) == nil,
                     "a finished guide listing is not live playback evidence")

        let annotated = SportsHubCatalog.events(from: listings + [
            SportsListing(channel: channel("three"), programs: [program("NBA: Boston Celtics at Los Angeles Lakers (Live)")])
        ], now: now)
        precondition(annotated.count == 1 && annotated[0].channels.count == 3,
                     "broadcast annotations should not split one matchup")
        let eventChannel = channel("event", name: "NBA: Boston Celtics at Los Angeles Lakers")
        let genericChannel = channel("generic", name: "NBA Sports")
        let matched = SportsHubCatalog.events(from: listings + [
            SportsListing(channel: eventChannel, programs: []),
            SportsListing(channel: genericChannel, programs: [])
        ], now: now)
        precondition(matched.count == 1 && matched[0].channels.map(\.id) == ["one", "two", "event"],
                     "an exact event channel joins; a generic broadcaster does not")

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
        precondition(SportsHubCatalog.parse("ATP: Sinner vs Alcaraz", channel: channel("atp", name: "Tennis HD"))?.league == .atp)
        precondition(SportsHubCatalog.parse("WTA: Swiatek vs Gauff", channel: channel("wta", name: "Tennis HD"))?.league == .wta)
        precondition(SportsHubCatalog.parse("Tennis: Sinner vs Alcaraz", channel: channel("generic", name: "Tennis HD")) == nil,
                     "generic tennis cannot be assigned to an ATP or WTA league")

        let store = SportsHubStore()
        store.update(providerID: firstProvider, listings: listings, now: now)
        precondition(store.events.count == 1 && !store.isShowingCachedGuide)
        store.update(providerID: firstProvider,
                     listings: [SportsListing(channel: channel("one"), programs: [])], now: now)
        precondition(store.events.count == 1 && store.isShowingCachedGuide,
                     "transient empty guide should retain an explicitly labelled snapshot")
        store.update(providerID: firstProvider,
                     listings: [SportsListing(channel: channel("one"), programs: [])],
                     now: now.addingTimeInterval(3_601))
        precondition(store.events.isEmpty && !store.isShowingCachedGuide,
                     "stale guide fallback must expire")
        store.update(providerID: firstProvider, listings: listings, now: now)
        store.selectedLeague = .nfl
        precondition(store.visibleEvents.isEmpty)
        store.update(providerID: secondProvider,
                     listings: [SportsListing(channel: channel("three", provider: secondProvider), programs: [])],
                     now: now)
        precondition(store.events.isEmpty && !store.isShowingCachedGuide,
                     "cached guide must not cross accounts")
        let suite = "SportsHubTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = SportsHubStore(defaults: defaults)
        preferences.toggleTeam("Boston Celtics", league: .nba)
        preferences.toggleLeague(.nba)
        let restored = SportsHubStore(defaults: defaults)
        precondition(restored.favoriteTeams == preferences.favoriteTeams)
        precondition(restored.favoriteLeagues == [SportsLeague.nba.rawValue])
        precondition(!restored.favoriteTeams.contains(SportsHubStore.teamKey("Boston Celtics", league: .collegeBasketball)))
        let scheduled = SportsFeedGame(id: "fixture.nba", league: .nba, away: "Boston Celtics", home: "Los Angeles Lakers",
            start: now.addingTimeInterval(60), state: .scheduled, awayScore: nil, homeScore: nil,
            status: nil, venue: nil, broadcast: nil, source: "fixture", competition: nil,
            competitionKey: nil, round: nil, playerIDs: [], sets: [], channels: [])
        let snapshot = SportsHubStore.homeSnapshot(games: [scheduled], teams: restored.favoriteTeams,
            leagues: restored.favoriteLeagues, now: now)
        precondition(snapshot.today.count == 1 && snapshot.teams.count == 1 && snapshot.leagues.count == 1 && snapshot.upcoming.count == 1)
        precondition(snapshot.today[0].isLive == false)
        let empty = SportsHubStore.homeSnapshot(games: [], teams: restored.favoriteTeams, leagues: restored.favoriteLeagues, now: now)
        precondition(empty.rows.values.allSatisfy(\.isEmpty), "No provider or games must not invent Home rows")
        let live = SportsFeedGame(id: "fixture.live", league: .nba, away: scheduled.away, home: scheduled.home,
            start: now, state: .live, awayScore: "98", homeScore: "101", status: "Q4 2:14", venue: nil,
            broadcast: nil, source: "fixture", competition: nil, competitionKey: nil, round: nil,
            playerIDs: [], sets: [], channels: [])
        let liveSnap = SportsHubStore.homeSnapshot(games: [live], teams: restored.favoriteTeams,
            leagues: restored.favoriteLeagues, now: now)
        precondition(liveSnap.today.first?.isLive == true)
        precondition(liveSnap.today.first?.awayScore == "98" && liveSnap.today.first?.status == "Q4 2:14")
        let focusStore = SportsHubStore(defaults: defaults)
        // Simulate Home having loaded this live game, then a shelf tap.
        focusStore.openFromHome(gameID: live.id)
        precondition(focusStore.pendingFocusGameID == live.id)
        // Without homeGames populated, league stays cleared for a broad feed load.
        precondition(focusStore.selectedLeague == nil)
        precondition(focusStore.consumePendingFocus() == live.id)
        precondition(focusStore.pendingFocusGameID == nil)
        let crossProvider = listings + [SportsListing(channel: channel("one", provider: secondProvider), programs: [game])]
        let matches = SportsFeedMatcher.channels(for: live, listings: crossProvider, now: now)
        precondition(Set(matches.map(\.providerID)) == [firstProvider, secondProvider])

        // Live Now confidence: guide parse > channel-name parse > weak substring.
        let guideExact = SportsListing(
            channel: channel("guide-high", name: "NBA League Pass"),
            programs: [program("NBA: Boston Celtics at Los Angeles Lakers")])
        let channelExact = SportsListing(
            channel: channel("channel-med", name: "NBA: Boston Celtics at Los Angeles Lakers"),
            programs: [])
        let weakName = SportsListing(
            channel: channel("weak-low", name: "Boston Celtics Los Angeles Lakers Extra"),
            programs: [])
        let replay = SportsListing(
            channel: channel("replay", name: "NBA: Boston Celtics at Los Angeles Lakers Replay"),
            programs: [])
        let ranked = SportsFeedMatcher.candidates(
            for: live, listings: [weakName, channelExact, guideExact, replay], now: now)
        precondition(ranked.map(\.channel.id) == ["guide-high", "channel-med", "weak-low"],
                     "confidence order must be high then medium then low; replays excluded")
        precondition(ranked[0].confidence == .high && ranked[1].confidence == .medium
                        && ranked[2].confidence == .low)
        precondition(SportsHubPresentation.liveNowMatchLine(
            for: live.withStreamCandidates(ranked))?.contains("High match") == true)
        let failoverOrder = [ranked[0].channel] + ranked.dropFirst().map(\.channel)
        precondition(failoverOrder.map(\.id) == ["guide-high", "channel-med", "weak-low"],
                     "Watch failover walks confidence order")

        precondition(SportsHubPresentation.countdown(until: now.addingTimeInterval(90), now: now) == "Starts in 1 min")
        precondition(SportsHubPresentation.countdown(until: now.addingTimeInterval(3_700), now: now) == "Starts in 1 hr 1 min")
        precondition(SportsHubPresentation.countdown(until: now.addingTimeInterval(-10), now: now) == nil)
        let players: [SportsFeedDetail.Player] = [
            .init(name: "A", team: "Boston Celtics", line: "20 PTS"),
            .init(name: "B", team: "Los Angeles Lakers", line: "18 PTS"),
            .init(name: "C", team: "BOS", line: "4 AST")
        ]
        let awayOnly = SportsHubPresentation.filteredPlayers(
            players, filter: .away, away: "Boston Celtics", home: "Los Angeles Lakers")
        precondition(awayOnly.map(\.name) == ["A", "C"], "away filter matches full or abbreviated team")
        let shares = SportsHubPresentation.comparisonShares(away: "60", home: "40")
        precondition(shares?.away == 0.6 && shares?.home == 0.4)
        let facts = SportsHubPresentation.pregameFacts(for: scheduled, now: now)
        precondition(facts.contains(where: { $0.hasPrefix("Starts") }), "pregame includes countdown")
        precondition(
            SportsHubPresentation.detailUnavailableMessage(for: scheduled).contains("ESPN"),
            "default detail failure names ESPN"
        )
        let sleeper = SportsFeedGame(
            id: "sleeper", league: .nfl, away: "A", home: "B", start: now,
            state: .final, awayScore: "10", homeScore: "7", status: "Final",
            venue: nil, broadcast: nil, source: "Sleeper", competition: nil,
            competitionKey: nil, round: nil, playerIDs: [], sets: [], channels: []
        )
        precondition(
            SportsHubPresentation.detailUnavailableMessage(for: sleeper).contains("Sleeper"),
            "Sleeper detail failure is explicit"
        )
        let tennis = SportsFeedGame(
            id: "atp", league: .atp, away: "A", home: "B", start: now,
            state: .final, awayScore: "2", homeScore: "0", status: "Final",
            venue: nil, broadcast: nil, source: "ESPN", competition: nil,
            competitionKey: nil, round: nil, playerIDs: [], sets: [], channels: []
        )
        precondition(
            SportsHubPresentation.detailUnavailableMessage(for: tennis).contains("tennis"),
            "tennis detail failure points at set scores"
        )

        let standingTeam = SportsStandingTeam(
            id: "bos", name: "Boston Celtics", abbreviation: "BOS", seed: "1",
            wins: "20", losses: "5", ties: nil, winPercent: ".800", gamesBehind: "-",
            streak: "W4", points: nil, gamesPlayed: nil, goalDifference: nil)
        precondition(SportsHubPresentation.recordText(for: standingTeam, league: .nba) == "20-5")
        let soccerTeam = SportsStandingTeam(
            id: "ars", name: "Arsenal", abbreviation: "ARS", seed: nil,
            wins: "12", losses: "1", ties: "5", winPercent: nil, gamesBehind: nil,
            streak: nil, points: "41", gamesPlayed: "18", goalDifference: "+15")
        precondition(SportsHubPresentation.recordText(for: soccerTeam, league: .soccer) == "12-5-1")
        precondition(SportsHubPresentation.secondaryStandingText(for: soccerTeam, league: .soccer).contains("41 pts"))
        let table = SportsStandings(league: .nba, groups: [
            .init(id: "east", name: "Eastern Conference", teams: [standingTeam])
        ])
        let matchup = SportsHubPresentation.matchupStandingRows(
            in: table, away: "Boston Celtics", home: "Los Angeles Lakers")
        precondition(matchup.map(\.team.name) == ["Boston Celtics"])

        precondition(
            SportsHubPresentation.showsInPlayerGameChrome(
                hasSportsPlaybackRoute: true,
                hasLiveProgramSportsParse: false,
                hasPinnedSportsWatch: false
            )
        )
        precondition(
            SportsHubPresentation.showsInPlayerGameChrome(
                hasSportsPlaybackRoute: false,
                hasLiveProgramSportsParse: true,
                hasPinnedSportsWatch: false
            )
        )
        precondition(
            !SportsHubPresentation.showsInPlayerGameChrome(
                hasSportsPlaybackRoute: false,
                hasLiveProgramSportsParse: false,
                hasPinnedSportsWatch: false
            )
        )
        let otherLive = SportsFeedGame(
            id: "fixture.other", league: .nba, away: "Miami Heat", home: "Chicago Bulls",
            start: now, state: .live, awayScore: "88", homeScore: "90", status: "Q3",
            venue: nil, broadcast: nil, source: "fixture", competition: nil,
            competitionKey: nil, round: nil, playerIDs: [], sets: [], channels: []
        )
        let resolved = SportsHubPresentation.resolveActiveFeedGame(
            eventID: nil,
            league: .nba,
            away: "Boston Celtics",
            home: "Los Angeles Lakers",
            feedGames: [live, otherLive, scheduled]
        )
        precondition(resolved?.id == live.id, "matchup resolve prefers live scoreboard row")
        let byID = SportsHubPresentation.resolveActiveFeedGame(
            eventID: scheduled.id,
            league: .nba,
            away: "Boston Celtics",
            home: "Los Angeles Lakers",
            feedGames: [live, otherLive, scheduled]
        )
        precondition(byID?.id == scheduled.id, "exact feed id wins over matchup")
        let alsoLive = SportsHubPresentation.sameLeagueLiveGames(
            from: [live, otherLive, scheduled],
            league: .nba,
            excludingID: live.id
        )
        precondition(alsoLive.map(\.id) == [otherLive.id], "same-league live excludes active game")

        precondition(SportsHubPresentation.allowsManualChannelPick(isLive: true, feedStale: false))
        precondition(!SportsHubPresentation.allowsManualChannelPick(isLive: true, feedStale: true),
                     "stale scoreboard must not unlock manual Watch")
        precondition(!SportsHubPresentation.allowsManualChannelPick(isLive: false, feedStale: false),
                     "scheduled games do not offer manual Watch")
        let alt = channel("alt-espn", name: "ESPN Deportes")
        let news = channel("news", name: "CNN HD")
        let noURL = IPTVChannel(
            id: "dead", providerID: firstProvider, guideID: nil, name: "Dead Feed",
            streamURL: nil, logoURL: nil, category: "Sports", number: "9")
        let manualRows = SportsHubPresentation.manualChannelCandidates(
            from: [ranked[0].channel, alt, news, noURL],
            query: "espn",
            excludingIDs: [ranked[0].channel.id],
            limit: 100
        )
        precondition(manualRows.map(\.id) == ["alt-espn"],
                     "manual search filters by name and skips matched / non-playable rows")
        let manualEvent = SportsHubPresentation.manualWatchEvent(
            for: live, channel: alt, now: now)
        precondition(manualEvent.channels.map(\.id) == ["alt-espn"])
        precondition(manualEvent.id == live.id && manualEvent.isLive(at: now))
        precondition(SportsHubPresentation.liveScoreRefreshInterval == 120)

        // Live Now diagnostics board: matched / unmatched filters and confidence sort.
        let unmatchedLive = SportsFeedGame(
            id: "fixture.unmatched", league: .nba, away: "Miami Heat", home: "Orlando Magic",
            start: now, state: .live, awayScore: "70", homeScore: "68", status: "Q3",
            venue: nil, broadcast: nil, source: "fixture", competition: nil,
            competitionKey: nil, round: nil, playerIDs: [], sets: [], channels: []
        )
        let boardGames = [
            live.withStreamCandidates(ranked),
            unmatchedLive,
            otherLive,
            scheduled
        ]
        let summary = SportsHubPresentation.liveNowSummary(from: boardGames)
        precondition(summary.liveCount == 3, "scheduled games stay off Live Now")
        precondition(summary.matchedCount == 1 && summary.unmatchedCount == 2)
        precondition(summary.highMatchCount == 1)
        precondition(summary.headline.contains("3 live"))
        let allRows = SportsHubPresentation.liveNowRows(from: boardGames)
        precondition(allRows.first?.id == live.id,
                     "matched high-confidence rows sort ahead of unmatched")
        precondition(Set(allRows.map(\.id)) == [live.id, unmatchedLive.id, otherLive.id])
        let matchedOnly = SportsHubPresentation.liveNowRows(from: boardGames, filter: .matched)
        precondition(matchedOnly.map(\.id) == [live.id])
        let unmatchedOnly = SportsHubPresentation.liveNowRows(from: boardGames, filter: .unmatched)
        precondition(Set(unmatchedOnly.map(\.id)) == [unmatchedLive.id, otherLive.id])
        let myTeamsRows = SportsHubPresentation.liveNowRows(
            from: boardGames,
            filter: .myTeams
        ) { name, league in
            league == .nba && SportsHubPresentation.teamMatches(name, expected: "Boston Celtics")
        }
        precondition(myTeamsRows.map(\.id) == [live.id], "My Teams filter uses favorite callback")
        precondition(SportsHubPresentation.LiveNowFilter.allCases.contains(.myLeagues))
        let myLeaguesRows = SportsHubPresentation.liveNowRows(
            from: boardGames,
            filter: .myLeagues,
            isFavoriteLeague: { $0 == .nba }
        )
        precondition(
            Set(myLeaguesRows.map(\.id)) == [live.id, unmatchedLive.id, otherLive.id],
            "My Leagues keeps live NBA rows only")
        let nflOnlyLive = SportsHubPresentation.liveNowRows(
            from: boardGames,
            filter: .myLeagues,
            isFavoriteLeague: { $0 == .nfl }
        )
        precondition(nflOnlyLive.isEmpty, "non-followed leagues drop every live row")
        let emptyLeagueRows = SportsHubPresentation.liveNowRows(
            from: boardGames,
            filter: .myLeagues,
            isFavoriteLeague: { _ in false }
        )
        precondition(emptyLeagueRows.isEmpty)
        precondition(
            SportsHubPresentation.liveNowScoreLine(for: live).contains("98–101"),
            "Live Now score line includes published scores"
        )
        precondition(
            SportsHubPresentation.liveNowScoreLine(for: live).contains("Q4 2:14")
        )
        let tennisLive = SportsFeedGame(
            id: "fixture.tennis", league: .atp, away: "Player A", home: "Player B",
            start: now, state: .live, awayScore: "1", homeScore: "1", status: "Set 3",
            venue: nil, broadcast: nil, source: "fixture", competition: nil,
            competitionKey: nil, round: nil, playerIDs: [],
            sets: [
                .init(number: 1, away: "6", home: "4"),
                .init(number: 2, away: "3", home: "6"),
                .init(number: 3, away: "5", home: "4")
            ],
            channels: []
        )
        precondition(
            SportsHubPresentation.tennisSetLine(for: tennisLive) == "6-4, 3-6, 5-4"
        )
        precondition(
            SportsHubPresentation.liveNowScoreLine(for: tennisLive).contains("6-4, 3-6, 5-4")
        )
        precondition(SportsHubPresentation.liveNowCandidatePreviewLimit == 4)

        let chips = SportsHubPresentation.scheduleDayChips(selectedDay: now, now: now)
        precondition(chips.map(\.id) == ["yesterday", "today", "tomorrow"])
        precondition(chips.first(where: { $0.id == "today" })?.isSelected == true)
        precondition(chips.filter(\.isSelected).count == 1)
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now)!
        let tomorrowChips = SportsHubPresentation.scheduleDayChips(selectedDay: tomorrow, now: now)
        precondition(tomorrowChips.first(where: { $0.id == "tomorrow" })?.isSelected == true)
        precondition(SportsHubPresentation.showsJumpToLive(selectedDay: tomorrow, now: now))
        precondition(!SportsHubPresentation.showsJumpToLive(selectedDay: now, now: now))
        precondition(SportsHubPresentation.isSameScheduleDay(now, SportsHubPresentation.startOfScheduleDay(now)))

        let columnPlayers: [SportsFeedDetail.Player] = [
            .init(name: "Tatum", team: "Boston Celtics", line: "28 PTS · 8 REB", columns: [
                .init(label: "MIN", value: "36"),
                .init(label: "PTS", value: "28"),
                .init(label: "REB", value: "8"),
                .init(label: "AST", value: "5")
            ]),
            .init(name: "Brown", team: "Boston Celtics", line: "22 PTS · 4 REB", columns: [
                .init(label: "MIN", value: "34"),
                .init(label: "PTS", value: "22"),
                .init(label: "REB", value: "4"),
                .init(label: "AST", value: "3"),
                .init(label: "STL", value: "1")
            ])
        ]
        precondition(
            SportsHubPresentation.boxScoreColumnLabels(from: columnPlayers, limit: 4)
                == ["MIN", "PTS", "REB", "AST"])
        precondition(
            SportsHubPresentation.boxScoreColumnLabels(from: columnPlayers, limit: 6)
                == ["MIN", "PTS", "REB", "AST", "STL"])
        precondition(SportsHubPresentation.boxScoreValue(for: columnPlayers[0], label: "PTS") == "28")
        precondition(SportsHubPresentation.boxScoreValue(for: columnPlayers[0], label: "STL") == "—")

        let summaryJSON = Data(#"""
        {
          "header": { "id": "fixture.detail" },
          "boxscore": {
            "players": [{
              "team": { "displayName": "Boston Celtics" },
              "statistics": [{
                "names": ["MIN", "PTS", "REB"],
                "athletes": [{
                  "athlete": { "displayName": "Jayson Tatum" },
                  "stats": ["36", "28", "8"]
                }]
              }]
            }]
          },
          "news": {
            "articles": [{
              "headline": "Celtics win",
              "description": "Boston closes it out.",
              "published": "2026-12-30T20:15:00Z",
              "byline": "ESPN",
              "links": { "web": { "href": "https://www.espn.com/example" } }
            }]
          }
        }
        """#.utf8)
        do {
            let mapped = try SportsFeedMapping.detail(summaryJSON, expectedID: "fixture.detail")
            precondition(mapped.players.count == 1)
            precondition(mapped.players[0].columns.map(\.label) == ["MIN", "PTS", "REB"])
            precondition(mapped.players[0].columns.map(\.value) == ["36", "28", "8"])
            precondition(mapped.players[0].line.contains("28 PTS"))
            precondition(mapped.news.count == 1)
            precondition(mapped.news[0].summary == "Boston closes it out.")
            precondition(mapped.news[0].byline == "ESPN")
            precondition(mapped.news[0].publishedAt != nil)
            precondition(mapped.news[0].url?.host == "www.espn.com")
            let published = mapped.news[0].publishedAt!
            let meta = SportsHubPresentation.newsMetaLine(
                for: mapped.news[0],
                now: published.addingTimeInterval(3_600))
            precondition(meta == "ESPN · 1 hr ago")
            let newsLabel = SportsHubPresentation.newsAccessibilityLabel(
                for: mapped.news[0],
                now: published.addingTimeInterval(3_600))
            precondition(newsLabel.contains("Celtics win"))
            precondition(newsLabel.contains("Opens article"))
        } catch {
            precondition(false, "SportsFeedMapping.detail failed: \(error)")
        }
        precondition(
            SportsHubPresentation.relativePublished(
                now.addingTimeInterval(-90), now: now) == "1 min ago")

        let eastA = SportsStandingTeam(
            id: "bos", name: "Boston", abbreviation: "BOS", seed: "1",
            wins: "20", losses: "5", ties: nil, winPercent: ".800", gamesBehind: "0",
            streak: "W3", points: nil, gamesPlayed: nil, goalDifference: nil)
        let eastB = SportsStandingTeam(
            id: "phi", name: "Philadelphia", abbreviation: "PHI", seed: "4",
            wins: "15", losses: "10", ties: nil, winPercent: ".600", gamesBehind: "5",
            streak: "L1", points: nil, gamesPlayed: nil, goalDifference: nil)
        let eastC = SportsStandingTeam(
            id: "nyk", name: "New York", abbreviation: "NYK", seed: "5",
            wins: "14", losses: "11", ties: nil, winPercent: ".560", gamesBehind: "6",
            streak: "W1", points: nil, gamesPlayed: nil, goalDifference: nil)
        let eastD = SportsStandingTeam(
            id: "mia", name: "Miami", abbreviation: "MIA", seed: "8",
            wins: "12", losses: "13", ties: nil, winPercent: ".480", gamesBehind: "8",
            streak: "W2", points: nil, gamesPlayed: nil, goalDifference: nil)
        let westA = SportsStandingTeam(
            id: "den", name: "Denver", abbreviation: "DEN", seed: "2",
            wins: "18", losses: "7", ties: nil, winPercent: ".720", gamesBehind: "0",
            streak: "W1", points: nil, gamesPlayed: nil, goalDifference: nil)
        let standingsFixture = SportsStandings(league: .nba, groups: [
            .init(id: "east", name: "Eastern Conference", teams: [eastA, eastB, eastC, eastD]),
            .init(id: "west", name: "Western Conference", teams: [westA]),
        ])
        let miamiKey = SportsHubStore.teamKey("Miami", league: .nba)
        let expanded = SportsHubPresentation.initiallyExpandedStandingGroupIDs(
            in: standingsFixture,
            favoriteTeamKeys: [miamiKey],
            teamKey: SportsHubStore.teamKey)
        precondition(expanded == ["east"])
        let defaultExpanded = SportsHubPresentation.initiallyExpandedStandingGroupIDs(
            in: standingsFixture,
            favoriteTeamKeys: [],
            teamKey: SportsHubStore.teamKey)
        precondition(defaultExpanded == Set(["east", "west"]))
        let preview = SportsHubPresentation.collapsedStandingPreview(
            group: standingsFixture.groups[0],
            league: .nba,
            favoriteTeamKeys: [miamiKey],
            teamKey: SportsHubStore.teamKey,
            top: 2)
        precondition(preview.map(\.team.id) == ["bos", "phi", "mia"])
        precondition(preview.map(\.rank) == [1, 2, 4])

        precondition(
            SportsHubPresentation.standingTeamIsFavorite(
                eastD, league: .nba, favoriteTeamKeys: [miamiKey],
                teamKey: SportsHubStore.teamKey))
        precondition(
            !SportsHubPresentation.standingTeamIsFavorite(
                eastA, league: .nba, favoriteTeamKeys: [miamiKey],
                teamKey: SportsHubStore.teamKey))
        precondition(
            SportsHubPresentation.standingFavoriteTeamCount(
                in: standingsFixture, favoriteTeamKeys: [miamiKey],
                teamKey: SportsHubStore.teamKey) == 1)
        let myTeamsOnly = SportsHubPresentation.filteredStandingGroups(
            standingsFixture,
            favoriteTeamKeys: [miamiKey],
            teamKey: SportsHubStore.teamKey,
            favoritesOnly: true)
        precondition(myTeamsOnly.map(\.id) == ["east"])
        precondition(myTeamsOnly[0].teams.map(\.id) == ["mia"])
        let allGroups = SportsHubPresentation.filteredStandingGroups(
            standingsFixture,
            favoriteTeamKeys: [miamiKey],
            teamKey: SportsHubStore.teamKey,
            favoritesOnly: false)
        precondition(allGroups.count == 2)
        let emptyFavorites = SportsHubPresentation.filteredStandingGroups(
            standingsFixture,
            favoriteTeamKeys: [],
            teamKey: SportsHubStore.teamKey,
            favoritesOnly: true)
        precondition(emptyFavorites.isEmpty)
        precondition(SportsHubPresentation.standingFavoriteBadgeTitle(matchCount: 0) == nil)
        precondition(
            SportsHubPresentation.standingFavoriteBadgeTitle(matchCount: 1) == "1 MY TEAM")
        precondition(
            SportsHubPresentation.standingFavoriteBadgeTitle(matchCount: 3) == "3 MY TEAMS")

        precondition(SportsHubPresentation.leagueNewsShelfTitle(for: .nba) == "NBA NEWS")
        precondition(SportsFeedMapping.supportsLeagueNews(.nba))
        precondition(SportsFeedMapping.supportsLeagueNews(.soccer))
        precondition(!SportsFeedMapping.supportsLeagueNews(.other))
        let leagueNewsJSON = Data("""
        {"articles":[
          {"headline":"Trade deadline watch","description":"Teams circle options.",
           "published":"2026-12-31T12:00:00Z","byline":"ESPN Staff",
           "links":{"web":{"href":"https://www.espn.com/nba/story/_/id/1"}}},
          {"headline":"","description":"skip empty"},
          {"headline":"Injury report","description":"Stars day-to-day.",
           "published":"2026-12-31T11:00:00Z","byline":"Wire",
           "links":{"web":{"href":"http://insecure.example/story"}}}
        ]}
        """.utf8)
        do {
            let articles = try SportsFeedMapping.leagueNews(leagueNewsJSON, limit: 8)
            precondition(articles.count == 1, "empty titles and non-https links are dropped")
            precondition(articles[0].title == "Trade deadline watch")
            precondition(articles[0].summary == "Teams circle options.")
            precondition(articles[0].byline == "ESPN Staff")
            precondition(articles[0].url?.host == "www.espn.com")
        } catch {
            preconditionFailure("league news mapping failed: \(error)")
        }

        let favoriteNames = SportsHubPresentation.favoriteTeamNames(
            from: [
                SportsHubStore.teamKey("Miami Heat", league: .nba),
                SportsHubStore.teamKey("Boston Celtics", league: .nba),
                SportsHubStore.teamKey("Bruins", league: .nhl),
                "NBA|",
            ],
            league: .nba)
        precondition(favoriteNames == ["Boston Celtics", "Miami Heat"])
        let heatStory = SportsFeedDetail.Article(
            title: "Miami Heat extend win streak",
            summary: "East race tightens.",
            byline: "Wire")
        let genericStory = SportsFeedDetail.Article(
            title: "Trade deadline watch",
            summary: "Teams circle options.")
        let celticsStory = SportsFeedDetail.Article(
            title: "Celtics rest stars",
            summary: "Boston Celtics manage minutes.")
        precondition(
            SportsHubPresentation.articleMentionsFavorite(
                heatStory, teamNames: favoriteNames))
        precondition(
            !SportsHubPresentation.articleMentionsFavorite(
                genericStory, teamNames: favoriteNames))
        let prioritized = SportsHubPresentation.prioritizedLeagueNews(
            [genericStory, heatStory, celticsStory],
            favoriteTeamNames: favoriteNames,
            favoritesOnly: false,
            limit: 6)
        precondition(prioritized.map(\.title) == [
            "Miami Heat extend win streak",
            "Celtics rest stars",
            "Trade deadline watch",
        ])
        let favoritesOnly = SportsHubPresentation.prioritizedLeagueNews(
            [genericStory, heatStory, celticsStory],
            favoriteTeamNames: favoriteNames,
            favoritesOnly: true,
            limit: 6)
        precondition(favoritesOnly.map(\.title) == [
            "Miami Heat extend win streak",
            "Celtics rest stars",
        ])
        precondition(
            SportsHubPresentation.prioritizedLeagueNews(
                [genericStory], favoriteTeamNames: favoriteNames,
                favoritesOnly: true, limit: 6).isEmpty)
        precondition(SportsHubPresentation.leagueNewsFavoriteBadgeTitle(matchCount: 0) == nil)
        precondition(
            SportsHubPresentation.leagueNewsFavoriteBadgeTitle(matchCount: 1)
                == "1 FOR YOUR TEAMS")
        precondition(
            SportsHubPresentation.leagueNewsFavoriteBadgeTitle(matchCount: 3)
                == "3 FOR YOUR TEAMS")

        let heatGame = SportsFeedGame(
            id: "heat", league: .nba, away: "Miami Heat", home: "Chicago Bulls",
            start: now, state: .scheduled, awayScore: nil, homeScore: nil,
            status: nil, venue: nil, broadcast: nil, source: "fixture", competition: nil,
            competitionKey: nil, round: nil, playerIDs: [], sets: [], channels: [])
        let otherGame = SportsFeedGame(
            id: "other", league: .nba, away: "Dallas Mavericks", home: "Phoenix Suns",
            start: now.addingTimeInterval(3_600), state: .scheduled, awayScore: nil, homeScore: nil,
            status: nil, venue: nil, broadcast: nil, source: "fixture", competition: nil,
            competitionKey: nil, round: nil, playerIDs: [], sets: [], channels: [])
        let favoriteKeys: Set<String> = [
            SportsHubStore.teamKey("Miami Heat", league: .nba),
            SportsHubStore.teamKey("Boston Celtics", league: .nba),
        ]
        precondition(
            SportsHubPresentation.gameInvolvesFavorite(
                heatGame, favoriteTeamKeys: favoriteKeys, teamKey: SportsHubStore.teamKey))
        precondition(
            !SportsHubPresentation.gameInvolvesFavorite(
                otherGame, favoriteTeamKeys: favoriteKeys, teamKey: SportsHubStore.teamKey))
        let scheduleAll = SportsHubPresentation.filteredScheduleGames(
            [otherGame, heatGame],
            favoriteTeamKeys: favoriteKeys,
            teamKey: SportsHubStore.teamKey,
            favoritesOnly: false)
        precondition(scheduleAll.map(\.id) == ["other", "heat"])
        let scheduleMine = SportsHubPresentation.filteredScheduleGames(
            [otherGame, heatGame],
            favoriteTeamKeys: favoriteKeys,
            teamKey: SportsHubStore.teamKey,
            favoritesOnly: true)
        precondition(scheduleMine.map(\.id) == ["heat"])
        precondition(
            SportsHubPresentation.filteredScheduleGames(
                [otherGame], favoriteTeamKeys: favoriteKeys,
                teamKey: SportsHubStore.teamKey, favoritesOnly: true).isEmpty)
        precondition(
            SportsHubPresentation.filteredScheduleGames(
                [heatGame], favoriteTeamKeys: [],
                teamKey: SportsHubStore.teamKey, favoritesOnly: true).isEmpty)
        precondition(
            SportsHubPresentation.scheduleFavoriteMatchCount(
                in: [otherGame, heatGame],
                favoriteTeamKeys: favoriteKeys,
                teamKey: SportsHubStore.teamKey) == 1)
        precondition(SportsHubPresentation.scheduleFavoriteBadgeTitle(matchCount: 0) == nil)
        precondition(
            SportsHubPresentation.scheduleFavoriteBadgeTitle(matchCount: 1)
                == "1 MY TEAM GAME")
        precondition(
            SportsHubPresentation.scheduleFavoriteBadgeTitle(matchCount: 4)
                == "4 MY TEAM GAMES")

        precondition(
            SportsHubPresentation.ScheduleFocusFilter.allCases
                == [.all, .myTeams, .myLeagues])
        let nflGame = SportsFeedGame(
            id: "nfl", league: .nfl, away: "Chiefs", home: "Bills",
            start: now, state: .scheduled, awayScore: nil, homeScore: nil,
            status: nil, venue: nil, broadcast: nil, source: "fixture", competition: nil,
            competitionKey: nil, round: nil, playerIDs: [], sets: [], channels: [])
        let favoriteLeagueIDs: Set<String> = [SportsLeague.nba.rawValue]
        precondition(
            SportsHubPresentation.gameInvolvesFavoriteLeague(
                heatGame, favoriteLeagueIDs: favoriteLeagueIDs))
        precondition(
            !SportsHubPresentation.gameInvolvesFavoriteLeague(
                nflGame, favoriteLeagueIDs: favoriteLeagueIDs))
        let scheduleByFocus = SportsHubPresentation.filteredScheduleGames(
            [otherGame, heatGame, nflGame],
            focus: .myLeagues,
            favoriteTeamKeys: favoriteKeys,
            favoriteLeagueIDs: favoriteLeagueIDs,
            teamKey: SportsHubStore.teamKey)
        precondition(scheduleByFocus.map(\.id) == ["other", "heat"])
        let scheduleTeamsFocus = SportsHubPresentation.filteredScheduleGames(
            [otherGame, heatGame, nflGame],
            focus: .myTeams,
            favoriteTeamKeys: favoriteKeys,
            favoriteLeagueIDs: favoriteLeagueIDs,
            teamKey: SportsHubStore.teamKey)
        precondition(scheduleTeamsFocus.map(\.id) == ["heat"])
        let scheduleAllFocus = SportsHubPresentation.filteredScheduleGames(
            [otherGame, heatGame, nflGame],
            focus: .all,
            favoriteTeamKeys: favoriteKeys,
            favoriteLeagueIDs: favoriteLeagueIDs,
            teamKey: SportsHubStore.teamKey)
        precondition(scheduleAllFocus.map(\.id) == ["other", "heat", "nfl"])
        precondition(
            SportsHubPresentation.filteredScheduleGames(
                [nflGame],
                focus: .myLeagues,
                favoriteTeamKeys: favoriteKeys,
                favoriteLeagueIDs: [],
                teamKey: SportsHubStore.teamKey).isEmpty)
        precondition(
            SportsHubPresentation.scheduleLeagueMatchCount(
                in: [otherGame, heatGame, nflGame],
                favoriteLeagueIDs: favoriteLeagueIDs) == 2)
        precondition(SportsHubPresentation.scheduleLeagueBadgeTitle(matchCount: 0) == nil)
        precondition(
            SportsHubPresentation.scheduleLeagueBadgeTitle(matchCount: 1)
                == "1 MY LEAGUE GAME")
        precondition(
            SportsHubPresentation.scheduleLeagueBadgeTitle(matchCount: 3)
                == "3 MY LEAGUE GAMES")

        let tipOffSoon = SportsFeedGame(
            id: "tip-soon", league: .nba, away: "Nets", home: "Knicks",
            start: now.addingTimeInterval(45 * 60), state: .scheduled,
            awayScore: nil, homeScore: nil, status: nil, venue: "MSG",
            broadcast: "ESPN", source: "fixture", competition: nil,
            competitionKey: nil, round: nil, playerIDs: [], sets: [], channels: [])
        let tipOffDetail = SportsHubPresentation.scheduleCardDetail(for: tipOffSoon, now: now)
        precondition(tipOffDetail.hasPrefix("Starts in"), tipOffDetail)
        precondition(tipOffDetail.contains("ESPN"), tipOffDetail)
        precondition(
            SportsHubPresentation.scheduleTipOffBadge(for: tipOffSoon, now: now) == "SOON")
        let tipOffLater = SportsFeedGame(
            id: "tip-later", league: .nba, away: "Nets", home: "Knicks",
            start: now.addingTimeInterval(5 * 3_600), state: .scheduled,
            awayScore: nil, homeScore: nil, status: "Pregame", venue: nil,
            broadcast: nil, source: "fixture", competition: nil,
            competitionKey: nil, round: nil, playerIDs: [], sets: [], channels: [])
        precondition(
            SportsHubPresentation.scheduleCardDetail(for: tipOffLater, now: now)
                .contains("Pregame"))
        precondition(
            SportsHubPresentation.scheduleTipOffBadge(for: tipOffLater, now: now) == "TODAY")
        let liveScored = SportsFeedGame(
            id: "live-scored", league: .nba, away: "Heat", home: "Bulls",
            start: now.addingTimeInterval(-1_800), state: .live,
            awayScore: "98", homeScore: "101", status: "Q4 2:14", venue: nil,
            broadcast: nil, source: "fixture", competition: nil,
            competitionKey: nil, round: nil, playerIDs: [], sets: [], channels: [])
        let liveDetail = SportsHubPresentation.scheduleCardDetail(for: liveScored, now: now)
        precondition(
            liveDetail == SportsHubPresentation.liveNowScoreLine(for: liveScored),
            liveDetail)
        precondition(SportsHubPresentation.scheduleTipOffBadge(for: liveScored, now: now) == nil)
        precondition(SportsHubPresentation.scheduleTipOffBadge(for: heatGame, now: now) == nil)

        let factsLine = SportsHubPresentation.scheduleCardFactsLine(for: tipOffSoon, now: now)
        precondition(factsLine?.contains("MSG") == true, factsLine ?? "nil")
        precondition(factsLine?.contains("Listed: ESPN") == true, factsLine ?? "nil")
        precondition(factsLine?.hasPrefix("Starts") != true, "facts omit countdown")
        let competitionGame = SportsFeedGame(
            id: "comp", league: .soccer, away: "Arsenal", home: "Chelsea",
            start: now.addingTimeInterval(2 * 3_600), state: .scheduled,
            awayScore: nil, homeScore: nil, status: nil, venue: "Emirates",
            broadcast: "Peacock", source: "fixture", competition: "Premier League",
            competitionKey: "eng.1", round: "Matchweek 18", playerIDs: [], sets: [],
            channels: [])
        let competitionFacts = SportsHubPresentation.scheduleCardFactsLine(
            for: competitionGame, now: now)
        precondition(competitionFacts?.contains("Premier League") == true, competitionFacts ?? "nil")
        precondition(competitionFacts?.contains("Matchweek 18") == true, competitionFacts ?? "nil")
        precondition(
            SportsHubPresentation.scheduleCardMatchLine(for: tipOffSoon, now: now)
                == factsLine)
        precondition(
            SportsHubPresentation.scheduleCardMatchLine(for: liveScored, now: now)
                == SportsHubPresentation.liveNowMatchLine(for: liveScored))
        precondition(
            SportsHubPresentation.scheduleCardFactsLine(for: liveScored, now: now) == nil)

        let postponed = SportsFeedGame(
            id: "ppd", league: .nba, away: "Spurs", home: "Mavs",
            start: now.addingTimeInterval(3_600), state: .postponed,
            awayScore: nil, homeScore: nil, status: "Postponed", venue: nil,
            broadcast: nil, source: "fixture", competition: nil,
            competitionKey: nil, round: nil, playerIDs: [], sets: [], channels: [])
        let finalGame = SportsFeedGame(
            id: "final", league: .nba, away: "Lakers", home: "Suns",
            start: now.addingTimeInterval(-8_000), state: .final,
            awayScore: "110", homeScore: "104", status: "Final", venue: nil,
            broadcast: nil, source: "fixture", competition: nil,
            competitionKey: nil, round: nil, playerIDs: [], sets: [], channels: [])
        precondition(
            SportsHubPresentation.scheduleStatusBucket(for: liveScored) == .live)
        precondition(
            SportsHubPresentation.scheduleStatusBucket(for: tipOffSoon) == .upcoming)
        precondition(
            SportsHubPresentation.scheduleStatusBucket(for: postponed) == .upcoming,
            "postponed skims with upcoming")
        precondition(
            SportsHubPresentation.scheduleStatusBucket(for: finalGame) == .final)
        let statusCatalog = [liveScored, tipOffSoon, postponed, finalGame]
        let statusCounts = SportsHubPresentation.scheduleStatusCounts(in: statusCatalog)
        precondition(statusCounts.live == 1)
        precondition(statusCounts.upcoming == 2)
        precondition(statusCounts.final == 1)
        precondition(
            SportsHubPresentation.filteredScheduleGames(statusCatalog, status: .all)
                .map(\.id) == statusCatalog.map(\.id))
        precondition(
            SportsHubPresentation.filteredScheduleGames(statusCatalog, status: .live)
                .map(\.id) == ["live-scored"])
        precondition(
            SportsHubPresentation.filteredScheduleGames(statusCatalog, status: .upcoming)
                .map(\.id) == ["tip-soon", "ppd"])
        precondition(
            SportsHubPresentation.filteredScheduleGames(statusCatalog, status: .final)
                .map(\.id) == ["final"])
        precondition(SportsHubPresentation.scheduleStatusBadgeTitle(status: .all, count: 4) == nil)
        precondition(
            SportsHubPresentation.scheduleStatusBadgeTitle(status: .live, count: 1) == "1 LIVE")
        precondition(
            SportsHubPresentation.scheduleStatusBadgeTitle(status: .upcoming, count: 2)
                == "2 UPCOMING")
        precondition(
            SportsHubPresentation.scheduleStatusBadgeTitle(status: .final, count: 0) == nil)

        precondition(SportsHubPresentation.canRemindTipOff(for: tipOffSoon, now: now))
        precondition(!SportsHubPresentation.canRemindTipOff(for: liveScored, now: now))
        precondition(!SportsHubPresentation.canRemindTipOff(for: finalGame, now: now))
        precondition(
            SportsHubPresentation.canRemindTipOff(
                eventStart: now.addingTimeInterval(1_800), isLive: false, now: now))
        precondition(
            !SportsHubPresentation.canRemindTipOff(
                eventStart: now.addingTimeInterval(1_800), isLive: true, now: now))
        precondition(
            SportsHubPresentation.tipOffReminderSourceKey(gameID: "tip-soon")
                == "sports-remind|tip-soon")
        precondition(SportsHubPresentation.tipOffRemindButtonTitle == "Remind Me")
        precondition(SportsHubPresentation.tipOffRemindedButtonTitle == "Reminder Set")
        precondition(
            SportsHubPresentation.tipOffClearReminderButtonTitle == "Clear Reminder")
        let remindTitle = SportsHubPresentation.tipOffReminderTitle(
            league: tipOffSoon.league, title: tipOffSoon.title)
        precondition(remindTitle.contains("tip-off reminder"))
        precondition(remindTitle.contains(tipOffSoon.league.rawValue))
        let remindBody = SportsHubPresentation.tipOffReminderBody(for: tipOffSoon, now: now)
        precondition(remindBody.contains(tipOffSoon.title))
        precondition(remindBody.contains("Starts in") || remindBody.contains("ESPN"))

        precondition(
            SportsHubPresentation.parseTipOffReminderSourceKey("sports-remind|tip-soon")
                == "tip-soon")
        precondition(
            SportsHubPresentation.parseTipOffReminderSourceKey("other|tip-soon") == nil)
        precondition(SportsHubPresentation.startingSoonShelfTitle == "Starting Soon")
        precondition(
            SportsHubPresentation.tipOffReminderDueState(
                start: now.addingTimeInterval(7_200),
                isLive: false,
                isFinal: false,
                now: now) == .upcoming)
        precondition(
            SportsHubPresentation.tipOffReminderDueState(
                start: now.addingTimeInterval(1_800),
                isLive: false,
                isFinal: false,
                now: now) == .startingSoon)
        precondition(
            SportsHubPresentation.tipOffReminderDueState(
                start: now.addingTimeInterval(-60),
                isLive: true,
                isFinal: false,
                now: now) == .due)
        precondition(
            SportsHubPresentation.tipOffReminderDueState(
                start: now.addingTimeInterval(-3_600),
                isLive: false,
                isFinal: true,
                now: now) == .expired)
        precondition(SportsHubPresentation.tipOffReminderBadge(for: .startingSoon) == "SOON")
        precondition(SportsHubPresentation.tipOffReminderBadge(for: .due) == "LIVE")
        let tipCard = SportsHubPresentation.tipOffReminderCard(
            sourceKey: "sports-remind|tip-soon",
            game: tipOffSoon,
            now: now)
        precondition(tipCard.gameID == tipOffSoon.id)
        precondition(tipCard.dueState == .startingSoon)
        precondition(tipCard.badge == "SOON")
        precondition(tipCard.statusLine.contains("Starts in") || tipCard.statusLine.contains("ESPN"))
        let liveTipCard = SportsHubPresentation.tipOffReminderCard(
            sourceKey: "sports-remind|live-scored",
            game: liveScored,
            now: now)
        precondition(liveTipCard.dueState == .due)
        precondition(liveTipCard.badge == "LIVE")
        let sortedTips = SportsHubPresentation.sortedTipOffReminderCards([tipCard, liveTipCard])
        precondition(sortedTips.map(\.gameID) == [liveScored.id, tipOffSoon.id])
        precondition(
            SportsHubPresentation.startingSoonShelfSubtitle(count: 1) == "1 tip-off reminder")

        let expiredTipCard = SportsHubPresentation.tipOffReminderCard(
            sourceKey: "sports-remind|final",
            game: finalGame,
            now: now)
        precondition(expiredTipCard.dueState == .expired)
        let livingRoomTips = SportsHubPresentation.livingRoomTipOffReminderCards(
            [tipCard, liveTipCard, expiredTipCard], limit: 8)
        precondition(livingRoomTips.map(\.gameID) == [liveScored.id, tipOffSoon.id])
        precondition(
            SportsHubPresentation.topShelfTipOffReminderBadge(for: .due) == "LIVE")
        precondition(
            SportsHubPresentation.topShelfTipOffReminderBadge(for: .startingSoon) == "SOON")
        precondition(
            SportsHubPresentation.topShelfTipOffReminderBadge(for: .upcoming) == "REMIND")
        precondition(
            SportsHubPresentation.topShelfTipOffReminderBadge(for: .expired) == nil)

        // Tonight skim (Scores & Schedule evening tip-offs).
        var eveningComponents = Calendar.current.dateComponents(
            [.year, .month, .day], from: now)
        eveningComponents.hour = 19
        eveningComponents.minute = 30
        let eveningStart = Calendar.current.date(from: eveningComponents) ?? now
        var afternoonComponents = eveningComponents
        afternoonComponents.hour = 14
        afternoonComponents.minute = 0
        let afternoonStart = Calendar.current.date(from: afternoonComponents) ?? now
        let eveningGame = SportsFeedGame(
            id: "fixture.tonight", league: .nba, away: "Miami Heat", home: "Chicago Bulls",
            start: eveningStart, state: .scheduled, awayScore: nil, homeScore: nil,
            status: nil, venue: nil, broadcast: "ESPN", source: "fixture", competition: nil,
            competitionKey: nil, round: nil, playerIDs: [], sets: [], channels: [])
        let afternoonGame = SportsFeedGame(
            id: "fixture.afternoon", league: .nba, away: "Boston Celtics",
            home: "Los Angeles Lakers",
            start: afternoonStart, state: .scheduled, awayScore: nil, homeScore: nil,
            status: nil, venue: nil, broadcast: nil, source: "fixture", competition: nil,
            competitionKey: nil, round: nil, playerIDs: [], sets: [], channels: [])
        precondition(
            SportsHubPresentation.isTonightGame(eveningGame, on: now))
        precondition(
            !SportsHubPresentation.isTonightGame(afternoonGame, on: now))
        let tonightCatalog = [afternoonGame, eveningGame, liveScored]
        precondition(
            SportsHubPresentation.scheduleTonightCount(in: tonightCatalog, day: now) == 1)
        let tonightOnly = SportsHubPresentation.filteredScheduleGames(
            tonightCatalog, tonightOnly: true, day: now)
        precondition(tonightOnly.map(\.id) == [eveningGame.id])
        precondition(
            SportsHubPresentation.filteredScheduleGames(
                tonightCatalog, tonightOnly: false, day: now
            ).count == 3)
        precondition(
            SportsHubPresentation.scheduleTonightBadgeTitle(count: 2, enabled: true)
                == "2 TONIGHT")
        precondition(
            SportsHubPresentation.scheduleTonightBadgeTitle(count: 2, enabled: false) == nil)
        precondition(
            SportsHubPresentation.scheduleTonightEmptyMessage(dayLabel: "Today")
                == "No evening tip-offs on Today.")
        precondition(
            SportsHubPresentation.scheduleTonightChipTitle == "Tonight")

        // Recently Watched matchup rail.
        precondition(
            SportsHubPresentation.recentlyWatchedShelfTitle == "Recently Watched")
        precondition(
            SportsHubPresentation.recentlyWatchedShelfSubtitle(count: 1)
                == "1 recent matchup")
        precondition(
            SportsHubPresentation.recentlyWatchedShelfSubtitle(count: 3)
                == "3 recent matchups")
        let feedKey = SportsHubPresentation.recentlyWatchedFeedKey(gameID: liveScored.id)
        let guideKey = SportsHubPresentation.recentlyWatchedGuideKey(eventID: "guide.1")
        precondition(feedKey == "feed|\(liveScored.id)")
        precondition(guideKey == "guide|guide.1")
        precondition(
            SportsHubPresentation.parseRecentlyWatchedKey(feedKey)
                == .feed(gameID: liveScored.id))
        precondition(
            SportsHubPresentation.parseRecentlyWatchedKey(guideKey)
                == .guide(eventID: "guide.1"))
        precondition(SportsHubPresentation.parseRecentlyWatchedKey("bogus") == nil)
        let remembered = SportsHubPresentation.rememberingRecentlyWatchedKey(
            feedKey, in: [guideKey, feedKey, "feed|old"])
        precondition(remembered.first == feedKey)
        precondition(remembered.filter { $0 == feedKey }.count == 1)
        precondition(remembered.count <= SportsHubPresentation.recentlyWatchedMaxCount)
        let guideEvent = SportsEvent(
            id: "guide.1",
            league: .nba,
            title: "Heat vs Bulls",
            away: "Miami Heat",
            home: "Chicago Bulls",
            start: now.addingTimeInterval(3_600),
            end: now.addingTimeInterval(6_000),
            channels: [channel("recent-guide", name: "ESPN")])
        let recentCards = SportsHubPresentation.recentlyWatchedCards(
            keys: [feedKey, guideKey, "feed|missing", "guide|missing"],
            feedGames: [liveScored, eveningGame],
            guideEvents: [guideEvent],
            now: now)
        precondition(recentCards.map(\.id) == [feedKey, guideKey])
        precondition(recentCards[0].badge == "LIVE")
        precondition(recentCards[0].title == liveScored.title)
        precondition(recentCards[1].league == .nba)
        precondition(recentCards[1].title == "Heat vs Bulls")
        let feedCard = SportsHubPresentation.recentlyWatchedCard(for: eveningGame, now: now)
        precondition(feedCard.id == SportsHubPresentation.recentlyWatchedFeedKey(
            gameID: eveningGame.id))
        precondition(feedCard.badge != "LIVE")

        // In-player score bug.
        precondition(SportsHubPresentation.scoreBugEyebrow == "SCORE")
        precondition(
            SportsHubPresentation.shortTeamLabel("Boston Celtics", maxLength: 8)
                == "Boston …")
        precondition(
            SportsHubPresentation.shortTeamLabel("Heat", maxLength: 14) == "Heat")
        precondition(SportsHubPresentation.scoreBug(for: nil) == nil)
        precondition(SportsHubPresentation.scoreBug(for: eveningGame) == nil)
        let liveBug = SportsHubPresentation.scoreBug(for: liveScored)
        precondition(liveBug != nil)
        precondition(liveBug?.id == liveScored.id)
        precondition(liveBug?.isLive == true)
        precondition(liveBug?.awayScore == "98")
        precondition(liveBug?.homeScore == "101")
        precondition(liveBug?.scoreLine == "98–101")
        precondition(liveBug?.statusLine == "Q4 2:14")
        precondition(liveBug?.accessibilityLabel.contains("Heat") == true)
        let finalBug = SportsHubPresentation.scoreBug(for: finalGame)
        precondition(finalBug?.isLive == false)
        precondition(finalBug?.statusLine == "Final" || finalBug?.statusLine == "Final")
        precondition(finalBug?.hasScores == true)
        precondition(
            SportsHubPresentation.showsPersistentScoreBug(
                hasSportsWatchChrome: true, bug: liveBug))
        precondition(
            !SportsHubPresentation.showsPersistentScoreBug(
                hasSportsWatchChrome: true, bug: nil))
        precondition(
            !SportsHubPresentation.showsPersistentScoreBug(
                hasSportsWatchChrome: false, bug: liveBug))
        let tennisBug = SportsHubPresentation.scoreBug(for: tennisLive)
        precondition(tennisBug?.statusLine.contains("Set") == true
            || tennisBug?.statusLine.contains("6") == true)

        // Score bug → Game tab (living-room focus control).
        precondition(
            SportsHubPresentation.scoreBugOpenGameHint
                .localizedCaseInsensitiveContains("game"))
        precondition(
            SportsHubPresentation.scoreBugOpensGameTab(
                hasSportsWatchChrome: true, bug: liveBug))
        precondition(
            !SportsHubPresentation.scoreBugOpensGameTab(
                hasSportsWatchChrome: false, bug: liveBug))
        precondition(
            !SportsHubPresentation.scoreBugOpensGameTab(
                hasSportsWatchChrome: true, bug: nil))
        if let liveBug {
            let interactive = SportsHubPresentation
                .scoreBugInteractiveAccessibilityLabel(for: liveBug)
            precondition(interactive.contains(liveBug.accessibilityLabel))
            precondition(
                interactive.contains(SportsHubPresentation.scoreBugOpenGameHint))
        }

        // Schedule Follow team (living-room My Teams).
        precondition(SportsHubPresentation.followTeamButtonTitle == "Follow")
        precondition(SportsHubPresentation.unfollowTeamButtonTitle == "Unfollow")
        precondition(
            SportsHubPresentation.followTeamButtonTitle(isFavorite: false) == "Follow")
        precondition(
            SportsHubPresentation.followTeamButtonTitle(isFavorite: true) == "Unfollow")
        precondition(
            SportsHubPresentation.followTeamSystemImage(isFavorite: false) == "star")
        precondition(
            SportsHubPresentation.followTeamSystemImage(isFavorite: true) == "star.slash")
        precondition(
            SportsHubPresentation.followTeamAccessibilityLabel(
                teamName: "Heat", isFavorite: false)
                == "Follow Heat")
        precondition(
            SportsHubPresentation.followTeamAccessibilityLabel(
                teamName: "Heat", isFavorite: true)
                == "Unfollow Heat")
        precondition(
            SportsHubPresentation.followTeamAccessibilityLabel(
                teamName: "  ", isFavorite: false)
                == "Follow")
        precondition(SportsHubPresentation.canFollowScheduleTeam("Heat"))
        precondition(!SportsHubPresentation.canFollowScheduleTeam("   "))
        precondition(
            SportsHubPresentation.canFollowScheduleTeam(liveScored.away))
        precondition(
            SportsHubPresentation.canFollowScheduleTeam(liveScored.home))

        print("SportsHubTests passed")
    }
}
// host-test-extra: CubbieStreamPlayerLab/Sports/SportsHubCatalog.swift
// host-test-extra: CubbieStreamPlayerLab/Sports/SportsHubStore.swift
// host-test-extra: CubbieStreamPlayerLab/Sports/SportsNetworkFeed.swift
// host-test-extra: CubbieStreamPlayerLab/Sports/SportsSoccerRegistry.swift
// host-test-extra: CubbieStreamPlayerLab/Sports/SportsHubPresentation.swift
