import Foundation

/// A small, independent adaptation of the Kyro donor's ESPN scoreboard/detail
/// and Sleeper NFL fallback. Neither source supplies a stream or proves rights.
struct SportsFeedGame: Identifiable, Sendable {
    struct TennisSet: Sendable {
        let number: Int
        let away: String?
        let home: String?
    }
    let id: String
    let league: SportsLeague
    let away: String
    let home: String
    let start: Date
    let state: State
    let awayScore: String?
    let homeScore: String?
    let status: String?
    let venue: String?
    let broadcast: String?
    let source: String
    let competition: String?
    let competitionKey: String?
    let round: String?
    let playerIDs: [String]
    let sets: [TennisSet]
    /// Playable IPTV channels ranked by match confidence (best first).
    let channels: [IPTVChannel]
    /// Evidence rows paired with `channels`. Empty when channels were attached without ranking.
    let streamCandidates: [SportsStreamCandidate]

    enum State: Sendable { case scheduled, live, final, postponed }
    var title: String { "\(away) vs \(home)" }
    var isLive: Bool { state == .live }

    var bestStreamConfidence: SportsStreamConfidence? {
        streamCandidates.map(\.confidence).max()
    }

    init(
        id: String, league: SportsLeague, away: String, home: String, start: Date, state: State,
        awayScore: String?, homeScore: String?, status: String?, venue: String?, broadcast: String?,
        source: String, competition: String?, competitionKey: String?, round: String?,
        playerIDs: [String], sets: [TennisSet], channels: [IPTVChannel],
        streamCandidates: [SportsStreamCandidate] = []
    ) {
        self.id = id
        self.league = league
        self.away = away
        self.home = home
        self.start = start
        self.state = state
        self.awayScore = awayScore
        self.homeScore = homeScore
        self.status = status
        self.venue = venue
        self.broadcast = broadcast
        self.source = source
        self.competition = competition
        self.competitionKey = competitionKey
        self.round = round
        self.playerIDs = playerIDs
        self.sets = sets
        self.channels = channels
        self.streamCandidates = streamCandidates
    }

    func withChannels(_ channels: [IPTVChannel]) -> Self {
        Self(id: id, league: league, away: away, home: home, start: start,
             state: state, awayScore: awayScore, homeScore: homeScore,
             status: status, venue: venue, broadcast: broadcast, source: source,
             competition: competition, competitionKey: competitionKey, round: round,
             playerIDs: playerIDs, sets: sets, channels: channels, streamCandidates: [])
    }

    func withStreamCandidates(_ candidates: [SportsStreamCandidate]) -> Self {
        Self(id: id, league: league, away: away, home: home, start: start,
             state: state, awayScore: awayScore, homeScore: homeScore,
             status: status, venue: venue, broadcast: broadcast, source: source,
             competition: competition, competitionKey: competitionKey, round: round,
             playerIDs: playerIDs, sets: sets, channels: candidates.map(\.channel),
             streamCandidates: candidates)
    }

    /// Only a source-reported live game is eligible for the shared watch plan.
    func watchEvent(now: Date = .now) -> SportsEvent? {
        guard isLive, !channels.isEmpty else { return nil }
        return SportsEvent(id: id, league: league, title: title, away: away, home: home,
                           start: now.addingTimeInterval(-60), end: now.addingTimeInterval(4 * 3600),
                           channels: channels)
    }
}

/// How strongly an IPTV listing names this live game. Never invents a match from a
/// broadcaster brand alone — both opponents must appear in a title.
enum SportsStreamConfidence: String, Sendable, Comparable {
    case low, medium, high

    var rank: Int {
        switch self {
        case .low: 0
        case .medium: 1
        case .high: 2
        }
    }

    var label: String {
        switch self {
        case .high: "High match"
        case .medium: "Medium match"
        case .low: "Low match"
        }
    }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rank < rhs.rank }
}

struct SportsStreamCandidate: Identifiable, Sendable {
    let channel: IPTVChannel
    let confidence: SportsStreamConfidence
    /// Short human-readable reason; never a claim of rights or content proof.
    let evidence: String

    var id: String { "\(channel.providerID.uuidString)|\(channel.id)" }
}

struct SportsFeedDetail: Sendable {
    struct Statistic: Sendable { let name: String; let away: String; let home: String }
    /// One labelled box-score cell (e.g. label "PTS", value "28").
    struct Column: Sendable, Equatable {
        let label: String
        let value: String
    }
    struct Player: Sendable {
        let name: String
        let team: String
        /// Compact joined line kept for leaders / accessibility.
        let line: String
        /// Structured columns when ESPN publishes section names + per-athlete stats.
        let columns: [Column]

        init(name: String, team: String, line: String, columns: [Column] = []) {
            self.name = name
            self.team = team
            self.line = line
            self.columns = columns
        }
    }
    struct Article: Sendable {
        let title: String
        let url: URL?
        let summary: String?
        let publishedAt: Date?
        let byline: String?

        init(
            title: String,
            url: URL? = nil,
            summary: String? = nil,
            publishedAt: Date? = nil,
            byline: String? = nil
        ) {
            self.title = title
            self.url = url
            self.summary = summary
            self.publishedAt = publishedAt
            self.byline = byline
        }
    }
    let statistics: [Statistic]
    let players: [Player]
    let news: [Article]
}

/// League table row from ESPN standings. Missing stats stay nil — never invented.
struct SportsStandingTeam: Identifiable, Sendable, Equatable {
    let id: String
    let name: String
    let abbreviation: String?
    let seed: String?
    let wins: String?
    let losses: String?
    let ties: String?
    let winPercent: String?
    let gamesBehind: String?
    let streak: String?
    let points: String?
    let gamesPlayed: String?
    let goalDifference: String?
}

struct SportsStandingGroup: Identifiable, Sendable, Equatable {
    let id: String
    let name: String
    let teams: [SportsStandingTeam]
}

struct SportsStandings: Sendable, Equatable {
    let league: SportsLeague
    let groups: [SportsStandingGroup]
}

protocol SportsHTTPTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct SportsURLSessionTransport: SportsHTTPTransport {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw SportsFeedError.invalidResponse }
        return (data, response)
    }
}

enum SportsFeedError: Error, Sendable { case invalidResponse, unavailable }

/// Bounded memory cache, per-key request coalescing, and a global request floor.
/// Failed refreshes may use an earlier payload, explicitly marked as stale.
actor SportsResponseCache {
    struct Payload: Sendable { let data: Data; let stale: Bool }
    private struct Entry { let data: Data; let etag: String?; let date: Date }
    private var entries: [String: Entry] = [:]
    private var inFlight: [String: Task<Payload, Error>] = [:]
    private var lastRequest = Date.distantPast
    private let transport: any SportsHTTPTransport
    private let now: @Sendable () -> Date
    private let minimumInterval: TimeInterval

    init(transport: any SportsHTTPTransport = SportsURLSessionTransport(),
         now: @escaping @Sendable () -> Date = { .now }, minimumInterval: TimeInterval = 0.5) {
        self.transport = transport
        self.now = now
        self.minimumInterval = minimumInterval
    }

    func load(_ url: URL, ttl: TimeInterval, staleGrace: TimeInterval = 3600) async throws -> Payload {
        guard url.scheme == "https", ["site.api.espn.com", "api.sleeper.app"].contains(url.host) else {
            throw SportsFeedError.invalidResponse
        }
        let key = url.absoluteString
        let saved = entries[key]
        if let saved, now().timeIntervalSince(saved.date) < ttl { return Payload(data: saved.data, stale: false) }
        if let task = inFlight[key] { return try await task.value }
        let task = Task<Payload, Error> {
            // Reserve a slot before suspension so concurrent keys cannot all
            // wake and send at once after observing the same last-request time.
            let slot = max(now(), lastRequest.addingTimeInterval(minimumInterval))
            let delay = slot.timeIntervalSince(now())
            lastRequest = slot
            if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            if let etag = saved?.etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
            do {
                let (data, response) = try await transport.data(for: request)
                if response.statusCode == 304, let saved {
                    entries[key] = Entry(data: saved.data, etag: saved.etag, date: now())
                    return Payload(data: saved.data, stale: false)
                }
                guard (200...299).contains(response.statusCode), data.count <= 8 * 1024 * 1024 else {
                    throw SportsFeedError.invalidResponse
                }
                entries[key] = Entry(data: data, etag: response.value(forHTTPHeaderField: "ETag"), date: now())
                while entries.count > 48 || entries.values.reduce(0, { $0 + $1.data.count }) > 24 * 1024 * 1024 {
                    guard let oldest = entries.min(by: { $0.value.date < $1.value.date })?.key else { break }
                    entries.removeValue(forKey: oldest)
                }
                return Payload(data: data, stale: false)
            } catch {
                if let saved, now().timeIntervalSince(saved.date) < staleGrace {
                    return Payload(data: saved.data, stale: true)
                }
                throw error
            }
        }
        inFlight[key] = task
        defer { inFlight[key] = nil }
        return try await task.value
    }
}

enum SportsFeedMapping {
    static let paths: [(SportsLeague, String)] = [
        (.nfl, "football/nfl"), (.nba, "basketball/nba"), (.nhl, "hockey/nhl"),
        (.mlb, "baseball/mlb"), (.collegeFootball, "football/college-football"),
        (.collegeBasketball, "basketball/mens-college-basketball"),
        (.collegeBasketballWomen, "basketball/womens-college-basketball"),
        (.atp, "tennis/atp"), (.wta, "tennis/wta")
    ]

    static func path(for league: SportsLeague, competitionKey: String? = nil) -> String? {
        if league == .soccer {
            guard let competitionKey,
                  SportsSoccerRegistry.verified.contains(where: { $0.key == competitionKey }) else { return nil }
            return "soccer/\(competitionKey)"
        }
        return paths.first { $0.0 == league }?.1
    }

    /// Tennis uses rankings endpoints, not this standings table shape.
    static func supportsStandings(_ league: SportsLeague) -> Bool {
        switch league {
        case .atp, .wta, .other: return false
        default: return true
        }
    }

    static func games(_ data: Data, league: SportsLeague, competitionKey: String? = nil) throws -> [SportsFeedGame] {
        let wire = try JSONDecoder().decode(Scoreboard.self, from: data)
        if league == .atp || league == .wta { return tennisGames(wire.events, league: league) }
        let competitionName = SportsSoccerRegistry.verified.first(where: { $0.key == competitionKey })?.name
        return wire.events.prefix(300).compactMap { event in
            guard let id = event.id, !id.isEmpty, let competition = event.competitions?.first,
                  let home = competition.competitors?.first(where: { $0.homeAway == "home" }),
                  let away = competition.competitors?.first(where: { $0.homeAway == "away" }),
                  let homeName = home.team?.displayName ?? home.team?.name,
                  let awayName = away.team?.displayName ?? away.team?.name,
                  !homeName.isEmpty, !awayName.isEmpty,
                  let rawDate = competition.date ?? event.date,
                  let date = parseDate(rawDate) else { return nil }
            let status = competition.status ?? event.status
            let state = state(from: status)
            let scored = state == .live || state == .final
            return SportsFeedGame(id: "espn|\(league.rawValue)|\(competitionKey ?? "default")|\(id)", league: league,
                away: awayName, home: homeName, start: date, state: state,
                awayScore: scored ? away.score?.value : nil, homeScore: scored ? home.score?.value : nil,
                status: status?.type?.shortDetail, venue: competition.venue?.fullName,
                broadcast: competition.broadcasts?.flatMap { $0.names ?? [] }.first,
                source: "ESPN", competition: competitionName, competitionKey: competitionKey, round: nil,
                playerIDs: [], sets: [], channels: [])
        }
    }

    private static func tennisGames(_ events: [Event], league: SportsLeague) -> [SportsFeedGame] {
        var games: [SportsFeedGame] = []
        var seen = Set<String>()
        for event in events.prefix(100) {
            for grouping in event.groupings ?? [] {
                let draw = grouping.grouping?.slug?.lowercased() ?? ""
                // Grand Slams carry both tours and doubles on each endpoint.
                guard draw == (league == .atp ? "mens-singles" : "womens-singles") else { continue }
                for match in (grouping.competitions ?? []).prefix(200) {
                    guard let id = match.id, seen.insert(id).inserted,
                          let opponents = match.competitors, opponents.count == 2,
                          let first = opponents[0].athlete?.displayName ?? opponents[0].player?.displayName,
                          let second = opponents[1].athlete?.displayName ?? opponents[1].player?.displayName,
                          !first.isEmpty, !second.isEmpty,
                          first.uppercased() != "TBD", second.uppercased() != "TBD",
                          let rawDate = match.date, let start = parseDate(rawDate) else { continue }
                    let status = match.status
                    let state = state(from: status)
                    let scored = state == .live || state == .final
                    let away = opponents.first { $0.homeAway == "away" } ?? opponents[0]
                    let home = opponents.first { $0.homeAway == "home" } ?? opponents[1]
                    let awayName = away.athlete?.displayName ?? away.player?.displayName ?? first
                    let homeName = home.athlete?.displayName ?? home.player?.displayName ?? second
                    let date = match.timeValid == false ? scheduledDayAnchor(start) : start
                    let awaySets = away.linescores ?? []
                    let homeSets = home.linescores ?? []
                    let sets: [SportsFeedGame.TennisSet] = (0..<max(awaySets.count, homeSets.count)).map { index in
                        .init(number: index + 1,
                              away: index < awaySets.count ? awaySets[index].value?.value : nil,
                              home: index < homeSets.count ? homeSets[index].value?.value : nil)
                    }
                    games.append(.init(id: "espn|\(league.rawValue)|default|\(id)", league: league,
                        away: awayName, home: homeName, start: date, state: state,
                        awayScore: scored ? setLine(away) : nil, homeScore: scored ? setLine(home) : nil,
                        status: match.timeValid == false && state == .scheduled ? "Time TBD" : status?.type?.shortDetail,
                        venue: match.venue?.fullName, broadcast: match.broadcasts?.flatMap { $0.names ?? [] }.first,
                        source: "ESPN", competition: event.name, competitionKey: nil, round: match.round?.displayName,
                        playerIDs: opponents.compactMap(\.id).filter { !$0.isEmpty && $0.allSatisfy(\.isNumber) },
                        sets: sets, channels: []))
                }
            }
        }
        return games
    }

    private static func setLine(_ competitor: Competitor) -> String? {
        let values = competitor.linescores?.compactMap { $0.value?.value } ?? []
        return values.isEmpty ? nil : values.joined(separator: " ")
    }

    private static func scheduledDayAnchor(_ date: Date) -> Date {
        var eastern = Calendar(identifier: .gregorian)
        eastern.timeZone = TimeZone(identifier: "America/New_York")!
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        var parts = eastern.dateComponents([.year, .month, .day], from: date)
        parts.hour = 12
        return utc.date(from: parts) ?? date
    }

    private static func parseDate(_ raw: String) -> Date? {
        if let date = ISO8601DateFormatter().date(from: raw) { return date }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mmXXXXX"
        return formatter.date(from: raw)
    }

    private static func state(from status: Status?) -> SportsFeedGame.State {
        let name = status?.type?.name?.uppercased() ?? ""
        if name.contains("POSTPON") || name.contains("CANCEL") || name.contains("SUSPEND") { return .postponed }
        switch status?.type?.state?.lowercased() {
        case "in": return .live
        case "post": return .final
        case "pre": return .scheduled
        default: return .postponed
        }
    }

    /// ESPN `/apis/v2/.../standings` groups (conferences, divisions, or a single table).
    static func standings(_ data: Data, league: SportsLeague) throws -> SportsStandings {
        let wire = try JSONDecoder().decode(StandingsRoot.self, from: data)
        var groups: [SportsStandingGroup] = []
        func appendGroup(id: String?, name: String?, entries: [StandingEntry]?) {
            guard let entries, !entries.isEmpty else { return }
            let teams = entries.prefix(40).compactMap(mapStandingEntry)
            guard !teams.isEmpty else { return }
            let resolvedName = (name?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "Standings"
            let resolvedID = id ?? "\(league.rawValue)|\(resolvedName)|\(groups.count)"
            groups.append(SportsStandingGroup(id: resolvedID, name: resolvedName, teams: Array(teams)))
        }
        func walk(_ node: StandingsNode) {
            appendGroup(id: node.id ?? node.uid, name: node.name ?? node.abbreviation, entries: node.standings?.entries)
            for child in node.children ?? [] { walk(child) }
        }
        appendGroup(id: wire.id ?? wire.uid, name: wire.name ?? wire.abbreviation, entries: wire.standings?.entries)
        for child in wire.children ?? [] { walk(child) }
        // Prefer nested conference/division groups when the root also mirrored the same rows.
        if groups.count > 1, let rootName = wire.name, groups.first?.name == rootName {
            groups.removeFirst()
        }
        guard !groups.isEmpty else { throw SportsFeedError.invalidResponse }
        return SportsStandings(league: league, groups: Array(groups.prefix(24)))
    }

    private static func mapStandingEntry(_ entry: StandingEntry) -> SportsStandingTeam? {
        let team = entry.team
        guard let name = team?.displayName ?? team?.name, !name.isEmpty else { return nil }
        let stats = Dictionary(
            (entry.stats ?? []).compactMap { stat -> (String, StandingStat)? in
                guard let key = stat.name?.lowercased(), !key.isEmpty else { return nil }
                return (key, stat)
            },
            uniquingKeysWith: { first, _ in first }
        )
        func value(_ keys: String...) -> String? {
            for key in keys {
                if let display = stats[key]?.displayValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !display.isEmpty, display != "-" { return display }
            }
            return nil
        }
        let id = team?.id ?? team?.abbreviation ?? name
        return SportsStandingTeam(
            id: id,
            name: name,
            abbreviation: team?.abbreviation,
            seed: value("playoffseed"),
            wins: value("wins"),
            losses: value("losses"),
            ties: value("ties"),
            winPercent: value("winpercent"),
            gamesBehind: value("gamesbehind"),
            streak: value("streak"),
            points: value("points"),
            gamesPlayed: value("gamesplayed"),
            goalDifference: value("pointdifferential")
        )
    }

    /// Donor ESPN summary fields are optional; missing data is not fabricated.
    static func detail(_ data: Data, expectedID: String) throws -> SportsFeedDetail {
        let wire = try JSONDecoder().decode(Summary.self, from: data)
        guard wire.header?.id == expectedID else { throw SportsFeedError.invalidResponse }
        let teams = wire.boxscore?.teams ?? []
        let away = teams.first { $0.homeAway == "away" }?.statistics ?? []
        let home = teams.first { $0.homeAway == "home" }?.statistics ?? []
        let homeByName = Dictionary(home.compactMap { stat -> (String, String)? in
            guard let name = stat.name, let value = stat.displayValue else { return nil }
            return (name, value)
        }, uniquingKeysWith: { first, _ in first })
        let stats = away.compactMap { stat -> SportsFeedDetail.Statistic? in
            guard let key = stat.name, let label = stat.label, let value = stat.displayValue,
                  let home = homeByName[key] else { return nil }
            return .init(name: label, away: value, home: home)
        }
        let players = (wire.boxscore?.players ?? []).flatMap { group in
            (group.statistics ?? []).flatMap { section in
                let labels = section.labels ?? section.names ?? []
                return (section.athletes ?? []).compactMap { athlete -> SportsFeedDetail.Player? in
                    guard let name = athlete.athlete?.displayName else { return nil }
                    let values = athlete.stats ?? []
                    let columns: [SportsFeedDetail.Column] = zip(labels, values).compactMap { label, value in
                        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
                        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmedLabel.isEmpty, !trimmedValue.isEmpty else { return nil }
                        return .init(label: trimmedLabel, value: trimmedValue)
                    }
                    let line: String
                    if !columns.isEmpty {
                        line = columns.map { "\($0.value) \($0.label)" }.joined(separator: " · ")
                    } else {
                        line = values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                            .filter { !$0.isEmpty }
                            .joined(separator: " · ")
                    }
                    guard !line.isEmpty else { return nil }
                    return .init(
                        name: name,
                        team: group.team?.displayName ?? "",
                        line: line,
                        columns: columns)
                }
            }
        }
        let news = (wire.news?.articles ?? []).compactMap { article -> SportsFeedDetail.Article? in
            guard let title = article.headline, !title.isEmpty else { return nil }
            return .init(
                title: title,
                url: article.links?.web?.href.flatMap { URL(string: $0) },
                summary: Self.trimmedOptional(article.description),
                publishedAt: Self.parsePublished(article.published),
                byline: Self.trimmedOptional(article.byline))
        }
        return .init(statistics: Array(stats.prefix(20)), players: Array(players.prefix(30)), news: Array(news.prefix(10)))
    }

    static func tennisNews(_ data: Data, playerIDs: [String]) throws -> SportsFeedDetail {
        let wire = try JSONDecoder().decode(TennisNews.self, from: data)
        let selected = Set(playerIDs)
        let articles = (wire.articles ?? []).compactMap { article -> SportsFeedDetail.Article? in
            let tagged = Set((article.categories ?? []).compactMap { $0.athleteId?.value })
            guard !selected.isDisjoint(with: tagged), let title = article.headline, !title.isEmpty,
                  let rawURL = article.links?.web?.href, let url = URL(string: rawURL),
                  url.scheme == "https" else { return nil }
            return .init(
                title: title,
                url: url,
                summary: Self.trimmedOptional(article.description),
                publishedAt: Self.parsePublished(article.published),
                byline: Self.trimmedOptional(article.byline))
        }
        return .init(statistics: [], players: [], news: Array(articles.prefix(10)))
    }

    /// League-wide headlines from ESPN `/news` (not tied to one event summary).
    static func leagueNews(_ data: Data, limit: Int = 8) throws -> [SportsFeedDetail.Article] {
        let wire = try JSONDecoder().decode(TennisNews.self, from: data)
        let articles = (wire.articles ?? []).compactMap { article -> SportsFeedDetail.Article? in
            guard let title = article.headline, !title.isEmpty else { return nil }
            let url = article.links?.web?.href.flatMap { URL(string: $0) }
            if let url, url.scheme != "https" { return nil }
            return .init(
                title: title,
                url: url,
                summary: Self.trimmedOptional(article.description),
                publishedAt: Self.parsePublished(article.published),
                byline: Self.trimmedOptional(article.byline))
        }
        return Array(articles.prefix(max(0, limit)))
    }

    /// True when ESPN publishes a league `/news` feed for this selection.
    static func supportsLeagueNews(_ league: SportsLeague) -> Bool {
        switch league {
        case .other: return false
        default: return true
        }
    }

    private static func trimmedOptional(_ raw: String?) -> String? {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func parsePublished(_ raw: String?) -> Date? {
        guard let raw = trimmedOptional(raw) else { return nil }
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFractional.date(from: raw) { return date }
        let basic = ISO8601DateFormatter()
        basic.formatOptions = [.withInternetDateTime]
        return basic.date(from: raw)
    }

    private struct Scalar: Decodable { let value: String
        init(from decoder: Decoder) throws {
            let box = try decoder.singleValueContainer()
            if let text = try? box.decode(String.self) { value = text }
            else if let number = try? box.decode(Int.self) { value = String(number) }
            else if let number = try? box.decode(Double.self) {
                value = number.rounded() == number ? String(Int(number)) : String(number)
            }
            else { throw SportsFeedError.invalidResponse }
        }
    }
    private struct Scoreboard: Decodable { let events: [Event] }
    private struct Event: Decodable {
        let id: String?; let date: String?; let name: String?; let status: Status?
        let competitions: [Competition]?; let groupings: [Grouping]?
    }
    private struct Grouping: Decodable { let grouping: GroupingInfo?; let competitions: [Competition]? }
    private struct GroupingInfo: Decodable { let slug: String? }
    private struct Competition: Decodable {
        let id: String?; let date: String?; let status: Status?; let competitors: [Competitor]?
        let venue: Venue?; let broadcasts: [Broadcast]?
        let timeValid: Bool?; let round: Round?
    }
    private struct Round: Decodable { let displayName: String? }
    private struct Competitor: Decodable {
        let id: String?; let homeAway: String?; let score: Scalar?; let team: Team?
        let athlete: Athlete?; let player: Athlete?; let linescores: [LineScore]?
    }
    private struct LineScore: Decodable { let value: Scalar? }
    private struct Team: Decodable { let displayName: String?; let name: String? }
    private struct Status: Decodable { let type: StatusType? }
    private struct StatusType: Decodable { let state: String?; let name: String?; let shortDetail: String? }
    private struct Venue: Decodable { let fullName: String? }
    private struct Broadcast: Decodable { let names: [String]? }
    private struct StandingsRoot: Decodable {
        let uid: String?; let id: String?; let name: String?; let abbreviation: String?
        let children: [StandingsNode]?; let standings: StandingsBlock?
    }
    private struct StandingsNode: Decodable {
        let uid: String?; let id: String?; let name: String?; let abbreviation: String?
        let children: [StandingsNode]?; let standings: StandingsBlock?
    }
    private struct StandingsBlock: Decodable { let entries: [StandingEntry]? }
    private struct StandingEntry: Decodable { let team: StandingTeam?; let stats: [StandingStat]? }
    private struct StandingTeam: Decodable { let id: String?; let displayName: String?; let name: String?; let abbreviation: String? }
    private struct StandingStat: Decodable { let name: String?; let displayValue: String? }
    private struct Summary: Decodable { let header: Header?; let boxscore: Boxscore?; let news: News? }
    private struct Header: Decodable { let id: String? }
    private struct Boxscore: Decodable { let teams: [BoxTeam]?; let players: [PlayerGroup]? }
    private struct BoxTeam: Decodable { let homeAway: String?; let statistics: [Statistic]? }
    private struct Statistic: Decodable { let name: String?; let label: String?; let displayValue: String? }
    private struct PlayerGroup: Decodable { let team: Team?; let statistics: [PlayerSection]? }
    private struct PlayerSection: Decodable {
        let names: [String]?
        let labels: [String]?
        let athletes: [AthleteLine]?
    }
    private struct AthleteLine: Decodable { let athlete: Athlete?; let stats: [String]? }
    private struct Athlete: Decodable { let displayName: String? }
    private struct News: Decodable { let articles: [Article]? }
    private struct TennisNews: Decodable { let articles: [TennisArticle]? }
    private struct TennisArticle: Decodable {
        let headline: String?
        let description: String?
        let published: String?
        let byline: String?
        let links: Links?
        let categories: [Category]?
    }
    private struct Category: Decodable { let athleteId: Scalar? }
    private struct Article: Decodable {
        let headline: String?
        let description: String?
        let published: String?
        let byline: String?
        let links: Links?
    }
    private struct Links: Decodable { let web: Web? }
    private struct Web: Decodable { let href: String? }
}

/// Sleeper's keyless NFL state/scores/teams shape, used only if ESPN NFL fails.
/// Scores are restricted to the selected local day, never merged by guessed ID.
enum SportsSleeperMapping {
    struct State: Decodable { let week: Int?; let season: String? }
    struct Team: Decodable {
        let team: String?; let metadata: Metadata?
        struct Metadata: Decodable {
            let fullName: String?
            enum CodingKeys: String, CodingKey { case fullName = "full_name" }
        }
    }
    struct Score: Decodable {
        let gameID: String?; let startTime: Double?; let status: String?; let metadata: Metadata?
        enum CodingKeys: String, CodingKey {
            case gameID = "game_id", startTime = "start_time", status, metadata
        }
        struct Metadata: Decodable {
            let homeTeam: String?; let awayTeam: String?
            let homeScore: Int?; let awayScore: Int?
            let isInProgress: Bool?; let isOver: Bool?; let channel: String?
            let quarter: String?; let timeRemaining: String?
            enum CodingKeys: String, CodingKey {
                case homeTeam = "home_team", awayTeam = "away_team"
                case homeScore = "home_score", awayScore = "away_score"
                case isInProgress = "is_in_progress", isOver = "is_over"
                case channel, quarter, timeRemaining = "time_remaining"
            }
        }
    }

    static func games(_ data: Data, teams: Data, on date: Date) throws -> [SportsFeedGame] {
        let scores = try JSONDecoder().decode([Score].self, from: data)
        let pairs: [(String, String)] = try JSONDecoder().decode([Team].self, from: teams).compactMap {
            guard let key = $0.team, let name = $0.metadata?.fullName else { return nil }
            return (key, name)
        }
        let names = Dictionary(pairs, uniquingKeysWith: { first, _ in first })
        return scores.prefix(100).compactMap { score in
            guard let id = score.gameID, let millis = score.startTime,
                  let homeKey = score.metadata?.homeTeam, let awayKey = score.metadata?.awayTeam,
                  let home = names[homeKey], let away = names[awayKey] else { return nil }
            let start = Date(timeIntervalSince1970: millis / 1000)
            guard Calendar.current.isDate(start, inSameDayAs: date) else { return nil }
            let state: SportsFeedGame.State
            if score.metadata?.isOver == true || score.status == "complete" { state = .final }
            else if score.metadata?.isInProgress == true || score.status == "in_progress" { state = .live }
            else if score.status == "pre_game" { state = .scheduled }
            else { state = .postponed }
            let scored = state == .live || state == .final
            return SportsFeedGame(id: "sleeper|NFL|default|\(id)", league: .nfl, away: away, home: home,
                start: start, state: state,
                awayScore: scored ? score.metadata?.awayScore.map(String.init) : nil,
                homeScore: scored ? score.metadata?.homeScore.map(String.init) : nil,
                status: score.metadata?.quarter, venue: nil, broadcast: score.metadata?.channel,
                source: "Sleeper", competition: nil, competitionKey: nil,
                round: nil, playerIDs: [], sets: [], channels: [])
        }
    }
}

/// Strict event matching: only guide or channel titles naming both opponents.
/// Broadcaster metadata is display context, never proof of a playable event.
/// Candidates are ranked by evidence strength so Watch can prefer stronger matches
/// and fail over to weaker alternates when startup fails.
enum SportsFeedMatcher {
    static func channels(for game: SportsFeedGame, listings: [SportsListing], now: Date = .now) -> [IPTVChannel] {
        candidates(for: game, listings: listings, now: now).map(\.channel)
    }

    static func candidates(for game: SportsFeedGame, listings: [SportsListing],
                           now: Date = .now) -> [SportsStreamCandidate] {
        guard game.isLive else { return [] }
        let away = normalized(game.away), home = normalized(game.home)
        guard away.count >= 4, home.count >= 4 else { return [] }
        var bestByChannel: [String: SportsStreamCandidate] = [:]
        for listing in listings.prefix(SportsHubCatalog.maximumChannels) where listing.channel.streamURL != nil {
            let channelKey = "\(listing.channel.providerID.uuidString)|\(listing.channel.id)"
            let liveTitles = listing.programs.prefix(40)
                .filter { $0.startDate <= now && now < $0.endDate }
                .map(\.title)
            let scored = score(
                channel: listing.channel, liveGuideTitles: liveTitles,
                away: away, home: home, league: game.league)
            guard let scored else { continue }
            if let existing = bestByChannel[channelKey], existing.confidence >= scored.confidence {
                continue
            }
            bestByChannel[channelKey] = scored
        }
        return Array(bestByChannel.values.sorted(by: preferredOrder).prefix(24))
    }

    /// Stable Watch order: higher confidence first, then HD-like names, then channel name.
    static func preferredOrder(_ lhs: SportsStreamCandidate, _ rhs: SportsStreamCandidate) -> Bool {
        if lhs.confidence != rhs.confidence { return lhs.confidence > rhs.confidence }
        let leftHD = looksEnhanced(lhs.channel.name)
        let rightHD = looksEnhanced(rhs.channel.name)
        if leftHD != rightHD { return leftHD && !rightHD }
        let order = lhs.channel.name.localizedCaseInsensitiveCompare(rhs.channel.name)
        if order != .orderedSame { return order == .orderedAscending }
        if lhs.channel.providerID != rhs.channel.providerID {
            return lhs.channel.providerID.uuidString < rhs.channel.providerID.uuidString
        }
        return lhs.channel.id < rhs.channel.id
    }

    private static func score(
        channel: IPTVChannel, liveGuideTitles: [String],
        away: String, home: String, league: SportsLeague
    ) -> SportsStreamCandidate? {
        // Prefer currently airing guide titles; fall back to the channel name alone.
        if let guideHit = liveGuideTitles.compactMap({
            evaluate(title: $0, channel: channel, away: away, home: home, league: league, fromGuide: true)
        }).max(by: { $0.confidence < $1.confidence }) {
            return guideHit
        }
        return evaluate(title: channel.name, channel: channel, away: away, home: home,
                        league: league, fromGuide: false)
    }

    private static func evaluate(
        title: String, channel: IPTVChannel, away: String, home: String,
        league: SportsLeague, fromGuide: Bool
    ) -> SportsStreamCandidate? {
        let key = normalized(title)
        guard key.contains(away), key.contains(home),
              !["replay", "highlights", "preview", "pregame", "postgame", "reair"]
                .contains(where: { key.contains($0) }) else { return nil }

        if let parsed = SportsHubCatalog.parse(title, channel: channel) {
            guard parsed.league == league else { return nil }
            let parsedAway = normalized(parsed.away), parsedHome = normalized(parsed.home)
            let sidesMatch = (parsedAway == away && parsedHome == home)
                || (parsedAway == home && parsedHome == away)
            if sidesMatch {
                return SportsStreamCandidate(
                    channel: channel,
                    confidence: fromGuide ? .high : .medium,
                    evidence: fromGuide
                        ? "Guide title names both teams for \(league.rawValue)"
                        : "Channel name parses as this \(league.rawValue) matchup")
            }
        }

        // Substring evidence without a clean parse — still both opponents, but weaker.
        return SportsStreamCandidate(
            channel: channel,
            confidence: fromGuide ? .medium : .low,
            evidence: fromGuide
                ? "Live guide title mentions both teams"
                : "Channel name mentions both teams")
    }

    private static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased().filter { $0.isLetter || $0.isNumber }
    }

    private static func looksEnhanced(_ name: String) -> Bool {
        let key = normalized(name)
        return ["uhd", "4k", "hdr", "fhd", "1080", "720", "hd"].contains { key.contains($0) }
    }
}

actor SportsFeedClient {
    private let cache: SportsResponseCache
    init(cache: SportsResponseCache = SportsResponseCache()) { self.cache = cache }

    func games(for league: SportsLeague, date: Date = .now,
               competitionKey: String? = nil) async throws -> (games: [SportsFeedGame], stale: Bool) {
        guard let path = SportsFeedMapping.path(for: league, competitionKey: competitionKey) else {
            throw SportsFeedError.unavailable
        }
        let day = DateFormatter()
        day.dateFormat = "yyyyMMdd"
        day.timeZone = TimeZone(identifier: "America/New_York")
        let value = day.string(from: date)
        let url = URL(string: "https://site.api.espn.com/apis/site/v2/sports/\(path)/scoreboard?dates=\(value)")!
        do {
            let payload = try await cache.load(url, ttl: 60, staleGrace: 15 * 60)
            return (try SportsFeedMapping.games(payload.data, league: league, competitionKey: competitionKey), payload.stale)
        } catch {
            guard league == .nfl else { throw error }
            let stateURL = URL(string: "https://api.sleeper.app/v1/state/nfl")!
            let statePayload = try await cache.load(stateURL, ttl: 60, staleGrace: 600)
            let state = try JSONDecoder().decode(SportsSleeperMapping.State.self, from: statePayload.data)
            guard let season = state.season, let week = state.week, (1...22).contains(week),
                  season.allSatisfy(\.isNumber) else { throw SportsFeedError.unavailable }
            let scoresURL = URL(string: "https://api.sleeper.app/scores/nfl/regular/\(season)/\(week)")!
            let teamsURL = URL(string: "https://api.sleeper.app/teams/nfl")!
            let scores = try await cache.load(scoresURL, ttl: 60, staleGrace: 15 * 60)
            let teams = try await cache.load(teamsURL, ttl: 24 * 3600, staleGrace: 7 * 86400)
            return (try SportsSleeperMapping.games(scores.data, teams: teams.data, on: date),
                    statePayload.stale || scores.stale || teams.stale)
        }
    }

    func detail(for game: SportsFeedGame) async throws -> (SportsFeedDetail, Bool) {
        if game.league == .atp || game.league == .wta {
            guard !game.playerIDs.isEmpty,
                  let path = SportsFeedMapping.path(for: game.league) else { throw SportsFeedError.unavailable }
            let url = URL(string: "https://site.api.espn.com/apis/site/v2/sports/\(path)/news?limit=50")!
            let payload = try await cache.load(url, ttl: 15 * 60, staleGrace: 3600)
            return (try SportsFeedMapping.tennisNews(payload.data, playerIDs: game.playerIDs), payload.stale)
        }
        guard game.source == "ESPN",
              let path = SportsFeedMapping.path(for: game.league, competitionKey: game.competitionKey),
              let id = game.id.split(separator: "|").last else { throw SportsFeedError.unavailable }
        let url = URL(string: "https://site.api.espn.com/apis/site/v2/sports/\(path)/summary?event=\(id)")!
        let payload = try await cache.load(url, ttl: game.isLive ? 60 : 3600, staleGrace: 3600)
        return (try SportsFeedMapping.detail(payload.data, expectedID: String(id)), payload.stale)
    }

    func standings(for league: SportsLeague, competitionKey: String? = nil) async throws -> (SportsStandings, Bool) {
        guard SportsFeedMapping.supportsStandings(league),
              let path = SportsFeedMapping.path(for: league, competitionKey: competitionKey) else {
            throw SportsFeedError.unavailable
        }
        let url = URL(string: "https://site.api.espn.com/apis/v2/sports/\(path)/standings")!
        let payload = try await cache.load(url, ttl: 15 * 60, staleGrace: 2 * 3600)
        return (try SportsFeedMapping.standings(payload.data, league: league), payload.stale)
    }

    func leagueNews(
        for league: SportsLeague,
        competitionKey: String? = nil,
        limit: Int = 8
    ) async throws -> ([SportsFeedDetail.Article], Bool) {
        guard SportsFeedMapping.supportsLeagueNews(league),
              let path = SportsFeedMapping.path(for: league, competitionKey: competitionKey) else {
            throw SportsFeedError.unavailable
        }
        let capped = min(max(limit, 1), 20)
        let url = URL(string: "https://site.api.espn.com/apis/site/v2/sports/\(path)/news?limit=\(capped)")!
        let payload = try await cache.load(url, ttl: 10 * 60, staleGrace: 3600)
        return (try SportsFeedMapping.leagueNews(payload.data, limit: capped), payload.stale)
    }
}
