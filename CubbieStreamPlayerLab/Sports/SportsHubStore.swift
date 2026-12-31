import Foundation
import Observation

/// Presentation state only. IPTVService remains the sole catalog/guide cache and owner.
@MainActor
@Observable
final class SportsHubStore {
    private let defaults: UserDefaults
    var favoriteLeagues: Set<String> { didSet { defaults.set(Array(favoriteLeagues).sorted(), forKey: "kyrox.sports.leagues") } }
    var favoriteTeams: Set<String> { didSet { defaults.set(Array(favoriteTeams).sorted(), forKey: "kyrox.sports.teams") } }
    var selectedDay = Date.now
    /// Set by Home (or deep link); Sports hub selects this game after the feed loads.
    var pendingFocusGameID: String?
    private(set) var homeGames: [SportsFeedGame] = []
    private var homeLoadedAt: Date?
    private var homeLoading = false
    private(set) var homeUnavailable = false
    private var feedScope: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        favoriteLeagues = Set(defaults.stringArray(forKey: "kyrox.sports.leagues") ?? [])
        favoriteTeams = Set(defaults.stringArray(forKey: "kyrox.sports.teams") ?? [])
        selectedLeague = defaults.string(forKey: "kyrox.sports.selectedLeague").flatMap(SportsLeague.init(rawValue:))
        selectedSoccerKey = defaults.string(forKey: "kyrox.sports.soccer")
            .flatMap { key in SportsSoccerRegistry.verified.contains { $0.key == key } ? key : nil } ?? "eng.1"
    }

    static func teamKey(_ name: String, league: SportsLeague) -> String { "\(league.rawValue)|\(name)" }

    func toggleTeam(_ name: String, league: SportsLeague) {
        let key = Self.teamKey(name, league: league)
        if !favoriteTeams.insert(key).inserted { favoriteTeams.remove(key) }
    }

    func toggleLeague(_ league: SportsLeague) {
        if !favoriteLeagues.insert(league.rawValue).inserted { favoriteLeagues.remove(league.rawValue) }
    }

    /// Home shares this store and keyless cache, not a server's configured feed.
    /// Two local days, finite league routes, and no fan-out over the soccer registry.
    func loadHomeFeed(now: Date = .now) async {
        guard !homeLoading, homeLoadedAt.map({ now.timeIntervalSince($0) >= 120 }) ?? true else { return }
        homeLoading = true
        defer { homeLoading = false }
        var received: [SportsFeedGame] = []
        var failed = false
        for day in [now, Calendar.current.date(byAdding: .day, value: 1, to: now)!] {
            for league in SportsFeedMapping.paths.map(\.0) + [.soccer] {
                guard !Task.isCancelled else { return }
                do {
                    let result = try await feed.games(for: league, date: day,
                        competitionKey: league == .soccer ? selectedSoccerKey : nil)
                    received += result.games
                } catch { failed = true }
            }
        }
        // Never silently publish old scores as fresh Home data after an endpoint failure.
        var byID: [String: SportsFeedGame] = [:]
        for game in received { byID[game.id] = game }
        homeGames = byID.values.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        homeLoadedAt = failed ? nil : now
        homeUnavailable = failed
    }

    func homeSnapshot(now: Date = .now) -> UniversalHomeSportsSnapshot {
        Self.homeSnapshot(games: homeGames, teams: favoriteTeams, leagues: favoriteLeagues, now: now)
    }

    static func homeSnapshot(games: [SportsFeedGame], teams: Set<String>, leagues: Set<String>,
                             now: Date) -> UniversalHomeSportsSnapshot {
        let calendar = Calendar.current
        let relevant = games.filter { calendar.isDate($0.start, inSameDayAs: now) || $0.start > now }
        func entries(_ games: [SportsFeedGame]) -> [UniversalHomeSportsSnapshot.Entry] {
            games.prefix(40).map {
                .init(id: $0.id, title: $0.title,
                      subtitle: "\($0.league.rawValue) · \($0.status ?? $0.start.formatted(date: .abbreviated, time: .shortened))",
                      isLive: $0.isLive,
                      awayScore: $0.awayScore, homeScore: $0.homeScore, status: $0.status)
            }
        }
        return .init(today: entries(relevant.filter { calendar.isDate($0.start, inSameDayAs: now) }),
            teams: entries(relevant.filter { teams.contains(teamKey($0.away, league: $0.league)) || teams.contains(teamKey($0.home, league: $0.league)) }),
            leagues: entries(relevant.filter { leagues.contains($0.league.rawValue) }),
            upcoming: entries(relevant.filter { $0.state == .scheduled && $0.start > now }))
    }

    /// Home shelf tap: align league/day filters so the feed includes this game, then focus it.
    func openFromHome(gameID: String) {
        pendingFocusGameID = gameID
        if let game = homeGames.first(where: { $0.id == gameID }) {
            selectedLeague = game.league
            if game.league == .soccer, let key = game.competitionKey {
                selectedSoccerKey = key
            }
            selectedDay = Calendar.current.startOfDay(for: game.start)
        } else {
            selectedLeague = nil
        }
    }

    func consumePendingFocus() -> String? {
        let id = pendingFocusGameID
        pendingFocusGameID = nil
        return id
    }
    private let feed = SportsFeedClient()
    private(set) var feedGames: [SportsFeedGame] = []
    private(set) var feedLoading = false
    private(set) var feedStale = false
    private(set) var feedError: String?
    /// Wall-clock of the last successful feed merge (for Live Now “scores updated” chrome).
    private(set) var feedUpdatedAt: Date?
    private(set) var detail: SportsFeedDetail?
    private(set) var detailLoading = false
    private(set) var detailStale = false
    private(set) var detailError: String?
    private(set) var standings: SportsStandings?
    private(set) var standingsLoading = false
    private(set) var standingsStale = false
    private(set) var standingsError: String?
    private var standingsScope: String?
    private(set) var leagueNews: [SportsFeedDetail.Article] = []
    private(set) var leagueNewsLoading = false
    private(set) var leagueNewsStale = false
    private(set) var leagueNewsError: String?
    private var leagueNewsScope: String?
    private var feedGeneration = 0
    private var detailGeneration = 0
    private var standingsGeneration = 0
    private var leagueNewsGeneration = 0
    var selectedSoccerKey = "eng.1" {
        didSet { defaults.set(selectedSoccerKey, forKey: "kyrox.sports.soccer") }
    }
    private(set) var events: [SportsEvent] = []
    private(set) var isShowingCachedGuide = false
    private var providerID: UUID?
    private var lastFreshAt: Date?
    var selectedLeague: SportsLeague? {
        didSet { defaults.set(selectedLeague?.rawValue, forKey: "kyrox.sports.selectedLeague") }
    }

    var visibleEvents: [SportsEvent] {
        guard let selectedLeague else { return events }
        return events.filter { $0.league == selectedLeague }
    }

    var liveEvents: [SportsEvent] { visibleEvents.filter { $0.isLive(at: .now) } }

    var visibleFeedGames: [SportsFeedGame] {
        guard let selectedLeague else { return feedGames }
        return feedGames.filter { game in
            guard game.league == selectedLeague else { return false }
            if selectedLeague == .soccer {
                return game.competition == SportsSoccerRegistry.verified.first(where: { $0.key == selectedSoccerKey })?.name
            }
            return true
        }
    }

    func loadFeed(listings: [SportsListing], now: Date = .now) async {
        let scope = "\(selectedLeague?.rawValue ?? "all")|\(selectedSoccerKey)|\(Calendar.current.startOfDay(for: now))"
        if feedScope != scope { feedGames = []; feedStale = false; feedScope = scope }
        feedGeneration += 1
        let generation = feedGeneration
        feedLoading = true
        feedError = nil
        let leagues = selectedLeague.map { [$0] } ?? (SportsFeedMapping.paths.map { $0.0 } + [.soccer])
        var games: [SportsFeedGame] = []
        var stale = false
        var failures = 0
        // Serial requests respect the source-wide rate floor and bound work.
        for league in leagues {
            if Task.isCancelled || generation != feedGeneration { break }
            do {
                let result = try await feed.games(for: league, date: now,
                    competitionKey: league == .soccer ? selectedSoccerKey : nil)
                games += result.games.map {
                    $0.withStreamCandidates(SportsFeedMatcher.candidates(for: $0, listings: listings))
                }
                stale = stale || result.stale
            } catch { failures += 1 }
        }
        guard generation == feedGeneration, !Task.isCancelled else { return }
        if !games.isEmpty || failures == 0 {
            feedGames = games.sorted { $0.start < $1.start }
            feedStale = stale
            feedUpdatedAt = .now
        } else if !feedGames.isEmpty {
            feedStale = true
        }
        feedError = failures > 0 ? "Some sports feeds are unavailable; only received games are shown." : nil
        feedLoading = false
    }

    func loadDetail(for game: SportsFeedGame) async {
        detailGeneration += 1
        let generation = detailGeneration
        detail = nil
        detailError = nil
        detailLoading = true
        do {
            let result = try await feed.detail(for: game)
            guard generation == detailGeneration else { return }
            detail = result.0
            detailStale = result.1
        } catch {
            guard generation == detailGeneration else { return }
            detail = nil
            detailStale = false
            detailError = game.source == "Sleeper"
                ? "Sleeper does not provide this game's box score or news."
                : (game.league == .atp || game.league == .wta)
                    ? "ESPN does not publish a match summary for tennis. Set scores remain on the scoreboard."
                    : "Game details are unavailable from ESPN right now."
        }
        detailLoading = false
    }

    /// Soft detail refresh while watching — keeps the prior box score until the next payload arrives.
    func refreshDetail(for game: SportsFeedGame) async {
        detailGeneration += 1
        let generation = detailGeneration
        do {
            let result = try await feed.detail(for: game)
            guard generation == detailGeneration else { return }
            detail = result.0
            detailStale = result.1
            detailError = nil
        } catch {
            guard generation == detailGeneration else { return }
            if detail == nil {
                detailError = game.source == "Sleeper"
                    ? "Sleeper does not provide this game's box score or news."
                    : (game.league == .atp || game.league == .wta)
                        ? "ESPN does not publish a match summary for tennis. Set scores remain on the scoreboard."
                        : "Game details are unavailable from ESPN right now."
            } else {
                detailStale = true
            }
        }
    }

    func clearDetail() {
        detailGeneration += 1
        detail = nil
        detailError = nil
        detailLoading = false
    }

    func loadStandings() async {
        guard let league = selectedLeague else {
            clearStandings()
            return
        }
        guard SportsFeedMapping.supportsStandings(league) else {
            clearStandings()
            standingsError = "Standings are not available for \(league.rawValue)."
            return
        }
        let scope = "\(league.rawValue)|\(league == .soccer ? selectedSoccerKey : "default")"
        if standingsScope != scope {
            standings = nil
            standingsStale = false
            standingsScope = scope
        }
        standingsGeneration += 1
        let generation = standingsGeneration
        standingsLoading = true
        standingsError = nil
        do {
            let result = try await feed.standings(
                for: league,
                competitionKey: league == .soccer ? selectedSoccerKey : nil
            )
            guard generation == standingsGeneration else { return }
            standings = result.0
            standingsStale = result.1
        } catch {
            guard generation == standingsGeneration else { return }
            if standings == nil {
                standingsError = "Standings are unavailable from ESPN right now."
            } else {
                standingsStale = true
                standingsError = "Showing saved standings; refresh failed."
            }
        }
        standingsLoading = false
    }

    func clearStandings() {
        standingsGeneration += 1
        standings = nil
        standingsStale = false
        standingsError = nil
        standingsLoading = false
        standingsScope = nil
    }

    func loadLeagueNews() async {
        guard let league = selectedLeague else {
            clearLeagueNews()
            return
        }
        guard SportsFeedMapping.supportsLeagueNews(league) else {
            clearLeagueNews()
            leagueNewsError = "Headlines are not available for \(league.rawValue)."
            return
        }
        let scope = "\(league.rawValue)|\(league == .soccer ? selectedSoccerKey : "default")"
        if leagueNewsScope != scope {
            leagueNews = []
            leagueNewsStale = false
            leagueNewsScope = scope
        }
        leagueNewsGeneration += 1
        let generation = leagueNewsGeneration
        leagueNewsLoading = true
        leagueNewsError = nil
        do {
            let result = try await feed.leagueNews(
                for: league,
                competitionKey: league == .soccer ? selectedSoccerKey : nil)
            guard generation == leagueNewsGeneration else { return }
            leagueNews = result.0
            leagueNewsStale = result.1
        } catch {
            guard generation == leagueNewsGeneration else { return }
            if leagueNews.isEmpty {
                leagueNewsError = "League headlines are unavailable from ESPN right now."
            } else {
                leagueNewsStale = true
                leagueNewsError = "Showing saved headlines; refresh failed."
            }
        }
        leagueNewsLoading = false
    }

    func clearLeagueNews() {
        leagueNewsGeneration += 1
        leagueNews = []
        leagueNewsStale = false
        leagueNewsError = nil
        leagueNewsLoading = false
        leagueNewsScope = nil
    }

    func update(providerID: UUID?, listings: [SportsListing], now: Date = .now) {
        if self.providerID != providerID {
            self.providerID = providerID
            events = []
            isShowingCachedGuide = false
            lastFreshAt = nil
        }
        guard providerID != nil else { return }
        let latest = SportsHubCatalog.events(from: listings, now: now)
        if !latest.isEmpty {
            events = latest
            isShowingCachedGuide = false
            lastFreshAt = now
        } else if !events.isEmpty && !listings.isEmpty && listings.allSatisfy({ $0.programs.isEmpty }),
                  let lastFreshAt, now.timeIntervalSince(lastFreshAt) < 3_600 {
            // A transient guide refresh can briefly empty the in-memory schedule.
            // Keep the last guide snapshot, clearly labelled, for this provider only.
            isShowingCachedGuide = true
        } else {
            events = []
            isShowingCachedGuide = false
            lastFreshAt = nil
        }
    }
}
