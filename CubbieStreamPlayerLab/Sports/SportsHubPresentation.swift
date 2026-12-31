import Foundation

/// Pure Sports Hub presentation helpers. Behavior-only; no donor layout or copy.
enum SportsHubPresentation {
    enum BoxScoreTeam: String, CaseIterable, Identifiable {
        case all = "All"
        case away = "Away"
        case home = "Home"
        var id: String { rawValue }
    }

    /// Compact Live Now match line for score cards (nil when unmatched / not live).
    static func liveNowMatchLine(for game: SportsFeedGame) -> String? {
        guard game.isLive else { return nil }
        if game.channels.isEmpty { return "No verified event stream in your guide" }
        if let best = game.bestStreamConfidence {
            let count = game.channels.count
            let streams = count == 1 ? "1 stream" : "\(count) streams"
            return "\(best.label) · \(streams)"
        }
        let count = game.channels.count
        return count == 1 ? "1 matching stream" : "\(count) matching streams"
    }

    static func confidenceCaption(for candidate: SportsStreamCandidate) -> String {
        "\(candidate.confidence.label) — \(candidate.evidence)"
    }

    // MARK: - Live Now diagnostics board

    /// Focus filters for the Sports Live Now evidence board.
    enum LiveNowFilter: String, CaseIterable, Identifiable, Sendable {
        case all = "All"
        case matched = "Matched"
        case unmatched = "Unmatched"
        case myTeams = "My Teams"
        case myLeagues = "My Leagues"

        var id: String { rawValue }
    }

    /// Scores & Schedule focus chips (All / My teams / My leagues).
    enum ScheduleFocusFilter: String, CaseIterable, Identifiable, Sendable {
        case all = "All"
        case myTeams = "My teams"
        case myLeagues = "My leagues"

        var id: String { rawValue }
    }

    /// Scores & Schedule status skim (All / Live / Upcoming / Final).
    /// Postponed games skim with Upcoming — they have not started or finished.
    enum ScheduleStatusFilter: String, CaseIterable, Identifiable, Sendable {
        case all = "All"
        case live = "Live"
        case upcoming = "Upcoming"
        case final = "Final"

        var id: String { rawValue }
    }

    /// Living-room status bucket for a scoreboard game.
    static func scheduleStatusBucket(for game: SportsFeedGame) -> ScheduleStatusFilter {
        switch game.state {
        case .live: return .live
        case .final: return .final
        case .scheduled, .postponed: return .upcoming
        }
    }

    /// Scores & Schedule list after an optional Live / Upcoming / Final skim.
    static func filteredScheduleGames(
        _ games: [SportsFeedGame],
        status: ScheduleStatusFilter
    ) -> [SportsFeedGame] {
        guard status != .all else { return games }
        return games.filter { scheduleStatusBucket(for: $0) == status }
    }

    /// Live / Upcoming / Final counts inside a day/league/focus-scoped schedule list.
    static func scheduleStatusCounts(
        in games: [SportsFeedGame]
    ) -> (live: Int, upcoming: Int, final: Int) {
        var live = 0
        var upcoming = 0
        var final = 0
        for game in games {
            switch scheduleStatusBucket(for: game) {
            case .live: live += 1
            case .upcoming: upcoming += 1
            case .final: final += 1
            case .all: break
            }
        }
        return (live, upcoming, final)
    }

    /// Compact status skim badge (nil when All or empty).
    static func scheduleStatusBadgeTitle(
        status: ScheduleStatusFilter,
        count: Int
    ) -> String? {
        guard status != .all, count > 0 else { return nil }
        switch status {
        case .live:
            return count == 1 ? "1 LIVE" : "\(count) LIVE"
        case .upcoming:
            return count == 1 ? "1 UPCOMING" : "\(count) UPCOMING"
        case .final:
            return count == 1 ? "1 FINAL" : "\(count) FINAL"
        case .all:
            return nil
        }
    }

    /// One live scoreboard row with ranked IPTV evidence (or an explicit unmatched state).
    struct LiveNowBoardRow: Identifiable, Sendable {
        let game: SportsFeedGame

        var id: String { game.id }

        var candidates: [SportsStreamCandidate] {
            if !game.streamCandidates.isEmpty { return game.streamCandidates }
            return game.channels.map {
                SportsStreamCandidate(
                    channel: $0,
                    confidence: .low,
                    evidence: "Channel attached without ranked evidence"
                )
            }
        }

        var isMatched: Bool { !candidates.isEmpty }
        var bestConfidence: SportsStreamConfidence? { candidates.map(\.confidence).max() }
    }

    struct LiveNowBoardSummary: Equatable, Sendable {
        let liveCount: Int
        let matchedCount: Int
        let unmatchedCount: Int
        let highMatchCount: Int

        var headline: String {
            if liveCount == 0 { return "No live scoreboard games" }
            let matchWord = matchedCount == 1 ? "match" : "matches"
            return "\(liveCount) live · \(matchedCount) \(matchWord) · \(unmatchedCount) unmatched"
        }

        var detail: String {
            if liveCount == 0 {
                return "Live games from ESPN/Sleeper appear here with ranked IPTV evidence."
            }
            if highMatchCount > 0 {
                let word = highMatchCount == 1 ? "high-confidence stream" : "high-confidence streams"
                return "\(highMatchCount) \(word). Evidence never proves rights — only title match strength."
            }
            if matchedCount > 0 {
                return "Matched streams are ranked by guide/channel evidence. Startup failures try the next stream."
            }
            return "No IPTV titles currently name both opponents. Open a matchup to pick a channel manually."
        }
    }

    /// Live scoreboard games only, strongest evidence first.
    static func liveNowRows(
        from games: [SportsFeedGame],
        filter: LiveNowFilter = .all,
        isFavoriteTeam: (String, SportsLeague) -> Bool = { _, _ in false },
        isFavoriteLeague: (SportsLeague) -> Bool = { _ in false }
    ) -> [LiveNowBoardRow] {
        let live = games.filter(\.isLive).sorted(by: liveNowSort)
        let rows = live.map(LiveNowBoardRow.init)
        switch filter {
        case .all:
            return rows
        case .matched:
            return rows.filter(\.isMatched)
        case .unmatched:
            return rows.filter { !$0.isMatched }
        case .myTeams:
            return rows.filter {
                isFavoriteTeam($0.game.away, $0.game.league)
                    || isFavoriteTeam($0.game.home, $0.game.league)
            }
        case .myLeagues:
            return rows.filter { isFavoriteLeague($0.game.league) }
        }
    }

    static func liveNowSummary(from games: [SportsFeedGame]) -> LiveNowBoardSummary {
        let rows = liveNowRows(from: games)
        let matched = rows.filter(\.isMatched)
        return LiveNowBoardSummary(
            liveCount: rows.count,
            matchedCount: matched.count,
            unmatchedCount: rows.count - matched.count,
            highMatchCount: matched.filter { $0.bestConfidence == .high }.count
        )
    }

    /// Stronger confidence first, then more streams, then earlier tip-off, then id.
    static func liveNowSort(_ lhs: SportsFeedGame, _ rhs: SportsFeedGame) -> Bool {
        let left = lhs.bestStreamConfidence?.rank ?? -1
        let right = rhs.bestStreamConfidence?.rank ?? -1
        if left != right { return left > right }
        if lhs.channels.count != rhs.channels.count {
            return lhs.channels.count > rhs.channels.count
        }
        if lhs.start != rhs.start { return lhs.start < rhs.start }
        return lhs.id < rhs.id
    }

    static func liveNowScoreLine(for game: SportsFeedGame) -> String {
        var parts: [String] = []
        if let away = game.awayScore, let home = game.homeScore {
            parts.append("\(away)–\(home)")
        }
        if let status = game.status, !status.isEmpty {
            parts.append(status)
        } else if game.state == .live {
            parts.append("In progress")
        }
        if let sets = tennisSetLine(for: game) {
            parts.append(sets)
        }
        if parts.isEmpty {
            parts.append(game.start.formatted(date: .omitted, time: .shortened))
        }
        return parts.joined(separator: " · ")
    }

    /// Compact tennis set string (e.g. "6-4, 3-6, 5-4"); nil when no sets.
    static func tennisSetLine(for game: SportsFeedGame) -> String? {
        guard !game.sets.isEmpty else { return nil }
        let parts = game.sets.map { set in
            "\(set.away ?? "—")-\(set.home ?? "—")"
        }
        return parts.joined(separator: ", ")
    }

    /// Max ranked candidates shown per Live Now row before "more" truncation.
    static let liveNowCandidatePreviewLimit = 4

    /// Manual IPTV picks are allowed only for a source-reported live game (or live guide event).
    /// Stale scoreboard data must not open an unverified stream as if it were current.
    static func allowsManualChannelPick(isLive: Bool, feedStale: Bool) -> Bool {
        isLive && !feedStale
    }

    static let manualSelectionNotice =
        "Manual selection — channel contents are not verified as this event."

    /// Searchable IPTV lineup for an unverified Sports pick. Matched event streams can be
    /// excluded so the list focuses on alternate channels.
    static func manualChannelCandidates(
        from channels: [IPTVChannel],
        query: String,
        excludingIDs: Set<String> = [],
        limit: Int = 100
    ) -> [IPTVChannel] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var rows: [IPTVChannel] = []
        rows.reserveCapacity(min(limit, channels.count))
        for channel in channels where channel.streamURL != nil {
            let key = "\(channel.providerID.uuidString)|\(channel.id)"
            if excludingIDs.contains(channel.id) || excludingIDs.contains(key) { continue }
            if !needle.isEmpty {
                let haystack = [channel.name, channel.number, channel.category]
                    .compactMap { $0 }
                    .joined(separator: " ")
                guard haystack.range(
                    of: needle,
                    options: [.caseInsensitive, .diacriticInsensitive]
                ) != nil else { continue }
            }
            rows.append(channel)
            if rows.count >= limit { break }
        }
        return rows
    }

    /// Builds a one-channel Sports watch event for an explicit manual pick.
    /// Failover stays disabled because the user chose this channel alone.
    static func manualWatchEvent(
        for game: SportsFeedGame,
        channel: IPTVChannel,
        now: Date = .now
    ) -> SportsEvent {
        SportsEvent(
            id: game.id,
            league: game.league,
            title: game.title,
            away: game.away,
            home: game.home,
            start: now.addingTimeInterval(-60),
            end: now.addingTimeInterval(4 * 3600),
            channels: [channel]
        )
    }

    /// Minimum gap between in-player Sports scoreboard refreshes while a live game is open.
    static let liveScoreRefreshInterval: TimeInterval = 120

    /// Quick schedule day chip (Yesterday / Today / Tomorrow).
    struct ScheduleDayChip: Equatable, Identifiable, Sendable {
        let id: String
        let title: String
        let day: Date
        let isSelected: Bool
    }

    static func startOfScheduleDay(_ date: Date, calendar: Calendar = .current) -> Date {
        calendar.startOfDay(for: date)
    }

    static func isSameScheduleDay(_ lhs: Date, _ rhs: Date, calendar: Calendar = .current) -> Bool {
        calendar.isDate(lhs, inSameDayAs: rhs)
    }

    /// Three day chips centered on "today", with selection derived from `selectedDay`.
    static func scheduleDayChips(
        selectedDay: Date,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> [ScheduleDayChip] {
        let today = startOfScheduleDay(now, calendar: calendar)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today
        let selected = startOfScheduleDay(selectedDay, calendar: calendar)
        return [
            ScheduleDayChip(id: "yesterday", title: "Yesterday", day: yesterday,
                            isSelected: calendar.isDate(selected, inSameDayAs: yesterday)),
            ScheduleDayChip(id: "today", title: "Today", day: today,
                            isSelected: calendar.isDate(selected, inSameDayAs: today)),
            ScheduleDayChip(id: "tomorrow", title: "Tomorrow", day: tomorrow,
                            isSelected: calendar.isDate(selected, inSameDayAs: tomorrow)),
        ]
    }

    /// True when the scoreboard is not already on the live/today day.
    static func showsJumpToLive(selectedDay: Date, now: Date = .now, calendar: Calendar = .current) -> Bool {
        !isSameScheduleDay(selectedDay, now, calendar: calendar)
    }

    /// Relative start label for scheduled games (nil when already started or final).
    static func countdown(until start: Date, now: Date = .now) -> String? {
        let seconds = start.timeIntervalSince(now)
        guard seconds > 0 else { return nil }
        if seconds < 60 { return "Starts in under a minute" }
        if seconds < 3600 {
            let minutes = Int(seconds / 60)
            return "Starts in \(minutes) min"
        }
        if seconds < 86_400 {
            let hours = Int(seconds / 3600)
            let minutes = Int((seconds.truncatingRemainder(dividingBy: 3600)) / 60)
            if minutes == 0 { return "Starts in \(hours) hr" }
            return "Starts in \(hours) hr \(minutes) min"
        }
        let days = Int(seconds / 86_400)
        return days == 1 ? "Starts tomorrow" : "Starts in \(days) days"
    }

    /// Living-room Scores & Schedule card detail: live/final scores, or tip-off countdown.
    static func scheduleCardDetail(for game: SportsFeedGame, now: Date = .now) -> String {
        if game.isLive || game.state == .final || game.awayScore != nil || game.homeScore != nil {
            return liveNowScoreLine(for: game)
        }
        var parts: [String] = []
        if let countdown = countdown(until: game.start, now: now) {
            parts.append(countdown)
        } else {
            parts.append(game.start.formatted(date: .omitted, time: .shortened))
        }
        if let status = game.status?.trimmingCharacters(in: .whitespacesAndNewlines),
           !status.isEmpty {
            parts.append(status)
        } else if let broadcast = game.broadcast?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !broadcast.isEmpty {
            parts.append(broadcast)
        } else if let venue = game.venue?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !venue.isEmpty {
            parts.append(venue)
        }
        return parts.joined(separator: " · ")
    }

    /// Compact tip-off badge for upcoming scoreboard cards (nil when live/final/started).
    static func scheduleTipOffBadge(for game: SportsFeedGame, now: Date = .now) -> String? {
        guard !game.isLive, game.state != .final, game.awayScore == nil, game.homeScore == nil else {
            return nil
        }
        let seconds = game.start.timeIntervalSince(now)
        guard seconds > 0 else { return nil }
        if seconds < 3_600 { return "SOON" }
        if seconds < 86_400 { return "TODAY" }
        return nil
    }

    /// Secondary schedule-card facts under the tip-off detail (venue / listing / competition).
    /// Omits countdown — that already lives in `scheduleCardDetail`.
    static func scheduleCardFactsLine(for game: SportsFeedGame, now: Date = .now) -> String? {
        guard !game.isLive, game.state != .final else { return nil }
        let facts = pregameFacts(for: game, now: now).filter { line in
            !line.hasPrefix("Starts in") && line != "Starts tomorrow"
        }
        guard !facts.isEmpty else { return nil }
        return facts.joined(separator: " · ")
    }

    /// Living-room schedule shelf evidence line: live match confidence, else pregame facts.
    static func scheduleCardMatchLine(for game: SportsFeedGame, now: Date = .now) -> String? {
        if game.isLive || game.state == .final || game.awayScore != nil || game.homeScore != nil {
            return liveNowMatchLine(for: game)
        }
        return scheduleCardFactsLine(for: game, now: now)
    }

    static func filteredPlayers(
        _ players: [SportsFeedDetail.Player],
        filter: BoxScoreTeam,
        away: String,
        home: String
    ) -> [SportsFeedDetail.Player] {
        switch filter {
        case .all: return players
        case .away: return players.filter { teamMatches($0.team, expected: away) }
        case .home: return players.filter { teamMatches($0.team, expected: home) }
        }
    }

    /// Normalized away/home shares for a comparison bar. Nil when values are not numeric.
    static func comparisonShares(away: String, home: String) -> (away: Double, home: Double)? {
        guard let a = numericValue(away), let h = numericValue(home) else { return nil }
        let total = abs(a) + abs(h)
        guard total > 0 else { return (0.5, 0.5) }
        return (abs(a) / total, abs(h) / total)
    }

    static func pregameFacts(for game: SportsFeedGame, now: Date = .now) -> [String] {
        var lines: [String] = []
        if let countdown = countdown(until: game.start, now: now) {
            lines.append(countdown)
        } else if game.state == .scheduled {
            lines.append(game.start.formatted(date: .abbreviated, time: .shortened))
        }
        if let venue = game.venue, !venue.isEmpty { lines.append(venue) }
        if let broadcast = game.broadcast, !broadcast.isEmpty {
            lines.append("Listed: \(broadcast)")
        }
        if let competition = game.competition, !competition.isEmpty {
            let round = game.round.map { " · \($0)" } ?? ""
            lines.append(competition + round)
        }
        return lines
    }

    /// User-facing reason when a scoreboard detail fetch fails (never invents stats).
    static func detailUnavailableMessage(for game: SportsFeedGame) -> String {
        if game.source == "Sleeper" {
            return "Sleeper does not provide this game's box score or news."
        }
        if game.league == .atp || game.league == .wta {
            return "ESPN does not publish a match summary for tennis. Set scores remain on the scoreboard."
        }
        return "Game details are unavailable from ESPN right now."
    }

    /// W-L or W-D-L record for a standings row.
    static func recordText(for team: SportsStandingTeam, league: SportsLeague) -> String {
        let wins = team.wins ?? "—"
        let losses = team.losses ?? "—"
        if league == .soccer {
            return "\(wins)-\(team.ties ?? "0")-\(losses)"
        }
        if let ties = team.ties, ties != "0" {
            return "\(wins)-\(losses)-\(ties)"
        }
        return "\(wins)-\(losses)"
    }

    static func secondaryStandingText(for team: SportsStandingTeam, league: SportsLeague) -> String {
        var parts: [String] = []
        if league == .soccer {
            if let points = team.points { parts.append("\(points) pts") }
            if let gd = team.goalDifference { parts.append("GD \(gd)") }
        } else {
            if let pct = team.winPercent { parts.append(pct) }
            if let gb = team.gamesBehind { parts.append("GB \(gb)") }
            if let streak = team.streak { parts.append(streak) }
        }
        return parts.joined(separator: " · ")
    }

    /// Rows for the two clubs in a matchup, preserving table order within each group.
    static func matchupStandingRows(
        in standings: SportsStandings,
        away: String,
        home: String
    ) -> [(group: String, team: SportsStandingTeam)] {
        var rows: [(String, SportsStandingTeam)] = []
        for group in standings.groups {
            for team in group.teams where teamMatches(team.name, expected: away) || teamMatches(team.name, expected: home) {
                rows.append((group.name, team))
            }
        }
        return rows
    }

    /// Prefer one highlighted player per side for pregame / Game tab leaders.
    static func highlightedPlayers(
        from detail: SportsFeedDetail?,
        away: String,
        home: String,
        limitPerTeam: Int = 2
    ) -> [SportsFeedDetail.Player] {
        guard let detail, !detail.players.isEmpty else { return [] }
        let awayPlayers = filteredPlayers(detail.players, filter: .away, away: away, home: home)
        let homePlayers = filteredPlayers(detail.players, filter: .home, away: away, home: home)
        return Array(awayPlayers.prefix(limitPerTeam)) + Array(homePlayers.prefix(limitPerTeam))
    }

    /// Column labels for a compact box-score table, preserving ESPN section order.
    static func boxScoreColumnLabels(
        from players: [SportsFeedDetail.Player],
        limit: Int = 6
    ) -> [String] {
        guard limit > 0 else { return [] }
        var seen = Set<String>()
        var labels: [String] = []
        for player in players {
            for column in player.columns {
                let key = column.label.lowercased()
                guard !seen.contains(key) else { continue }
                seen.insert(key)
                labels.append(column.label)
                if labels.count >= limit { return labels }
            }
        }
        return labels
    }

    /// Cell value for a box-score column; "—" when that label was not published for the player.
    static func boxScoreValue(
        for player: SportsFeedDetail.Player,
        label: String
    ) -> String {
        let expected = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !expected.isEmpty else { return "—" }
        if let match = player.columns.first(where: {
            $0.label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == expected
        }) {
            return match.value
        }
        return "—"
    }

    /// Shelf eyebrow for league-wide headlines (e.g. "NBA NEWS").
    static func leagueNewsShelfTitle(for league: SportsLeague) -> String {
        "\(league.rawValue.uppercased()) NEWS"
    }

    /// Display names stored in `favoriteTeams` keys for one league (`league|Name`).
    static func favoriteTeamNames(from keys: Set<String>, league: SportsLeague) -> [String] {
        let prefix = "\(league.rawValue)|"
        return keys.compactMap { key -> String? in
            guard key.hasPrefix(prefix) else { return nil }
            let name = String(key.dropFirst(prefix.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? nil : name
        }
        .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// True when title / summary / byline mentions a favorite club (word-boundary-ish).
    static func articleMentionsFavorite(
        _ article: SportsFeedDetail.Article,
        teamNames: [String]
    ) -> Bool {
        guard !teamNames.isEmpty else { return false }
        let haystack = [article.title, article.summary, article.byline]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
            .lowercased()
        guard !haystack.isEmpty else { return false }
        for team in teamNames {
            let needle = team.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard needle.count >= 3, haystack.contains(needle) else { continue }
            return true
        }
        return false
    }

    /// Favorite-matching headlines first, then the rest; optional My Teams-only filter.
    static func prioritizedLeagueNews(
        _ articles: [SportsFeedDetail.Article],
        favoriteTeamNames: [String],
        favoritesOnly: Bool,
        limit: Int = 6
    ) -> [SportsFeedDetail.Article] {
        let capped = max(0, limit)
        guard capped > 0 else { return [] }
        guard !favoriteTeamNames.isEmpty else {
            return favoritesOnly ? [] : Array(articles.prefix(capped))
        }
        var favorites: [SportsFeedDetail.Article] = []
        var others: [SportsFeedDetail.Article] = []
        var seen = Set<String>()
        for article in articles {
            let key = article.title.lowercased()
            guard seen.insert(key).inserted else { continue }
            if articleMentionsFavorite(article, teamNames: favoriteTeamNames) {
                favorites.append(article)
            } else if !favoritesOnly {
                others.append(article)
            }
        }
        return Array((favorites + others).prefix(capped))
    }

    static func leagueNewsFavoriteBadgeTitle(matchCount: Int) -> String? {
        guard matchCount > 0 else { return nil }
        return matchCount == 1 ? "1 FOR YOUR TEAMS" : "\(matchCount) FOR YOUR TEAMS"
    }

    /// True when the scoreboard game involves a favorited club (away or home).
    static func gameInvolvesFavorite(
        _ game: SportsFeedGame,
        favoriteTeamKeys: Set<String>,
        teamKey: (String, SportsLeague) -> String
    ) -> Bool {
        guard !favoriteTeamKeys.isEmpty else { return false }
        return favoriteTeamKeys.contains(teamKey(game.away, game.league))
            || favoriteTeamKeys.contains(teamKey(game.home, game.league))
    }

    /// Scores & Schedule list: optional My Teams-only filter over an already day/league-scoped feed.
    static func filteredScheduleGames(
        _ games: [SportsFeedGame],
        favoriteTeamKeys: Set<String>,
        teamKey: (String, SportsLeague) -> String,
        favoritesOnly: Bool
    ) -> [SportsFeedGame] {
        guard favoritesOnly else { return games }
        guard !favoriteTeamKeys.isEmpty else { return [] }
        return games.filter {
            gameInvolvesFavorite($0, favoriteTeamKeys: favoriteTeamKeys, teamKey: teamKey)
        }
    }

    /// Count of favorited matchups inside a day/league-scoped schedule list.
    static func scheduleFavoriteMatchCount(
        in games: [SportsFeedGame],
        favoriteTeamKeys: Set<String>,
        teamKey: (String, SportsLeague) -> String
    ) -> Int {
        guard !favoriteTeamKeys.isEmpty else { return 0 }
        return games.reduce(into: 0) { count, game in
            if gameInvolvesFavorite(game, favoriteTeamKeys: favoriteTeamKeys, teamKey: teamKey) {
                count += 1
            }
        }
    }

    static func scheduleFavoriteBadgeTitle(matchCount: Int) -> String? {
        guard matchCount > 0 else { return nil }
        return matchCount == 1 ? "1 MY TEAM GAME" : "\(matchCount) MY TEAM GAMES"
    }

    /// True when the scoreboard game belongs to a followed league.
    static func gameInvolvesFavoriteLeague(
        _ game: SportsFeedGame,
        favoriteLeagueIDs: Set<String>
    ) -> Bool {
        guard !favoriteLeagueIDs.isEmpty else { return false }
        return favoriteLeagueIDs.contains(game.league.rawValue)
    }

    /// Scores & Schedule list: All / My teams / My leagues focus over a day/league-scoped feed.
    static func filteredScheduleGames(
        _ games: [SportsFeedGame],
        focus: ScheduleFocusFilter,
        favoriteTeamKeys: Set<String>,
        favoriteLeagueIDs: Set<String>,
        teamKey: (String, SportsLeague) -> String
    ) -> [SportsFeedGame] {
        switch focus {
        case .all:
            return games
        case .myTeams:
            return filteredScheduleGames(
                games,
                favoriteTeamKeys: favoriteTeamKeys,
                teamKey: teamKey,
                favoritesOnly: true)
        case .myLeagues:
            guard !favoriteLeagueIDs.isEmpty else { return [] }
            return games.filter {
                gameInvolvesFavoriteLeague($0, favoriteLeagueIDs: favoriteLeagueIDs)
            }
        }
    }

    /// Count of followed-league matchups inside a day/league-scoped schedule list.
    static func scheduleLeagueMatchCount(
        in games: [SportsFeedGame],
        favoriteLeagueIDs: Set<String>
    ) -> Int {
        guard !favoriteLeagueIDs.isEmpty else { return 0 }
        return games.reduce(into: 0) { count, game in
            if gameInvolvesFavoriteLeague(game, favoriteLeagueIDs: favoriteLeagueIDs) {
                count += 1
            }
        }
    }

    static func scheduleLeagueBadgeTitle(matchCount: Int) -> String? {
        guard matchCount > 0 else { return nil }
        return matchCount == 1 ? "1 MY LEAGUE GAME" : "\(matchCount) MY LEAGUE GAMES"
    }

    /// Byline · relative publish time for a news card (nil when neither is available).
    static func newsMetaLine(
        for article: SportsFeedDetail.Article,
        now: Date = .now
    ) -> String? {
        var parts: [String] = []
        if let byline = article.byline?.trimmingCharacters(in: .whitespacesAndNewlines), !byline.isEmpty {
            parts.append(byline)
        }
        if let published = article.publishedAt {
            parts.append(relativePublished(published, now: now))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// VoiceOver label for a headline card (includes open-article cue when linked).
    static func newsAccessibilityLabel(
        for article: SportsFeedDetail.Article,
        now: Date = .now
    ) -> String {
        var parts = [article.title]
        if let meta = newsMetaLine(for: article, now: now) {
            parts.append(meta)
        }
        if article.url != nil {
            parts.append("Opens article")
        }
        return parts.joined(separator: ". ")
    }

    /// Groups that should start expanded: those containing a favorite team, else the first two.
    static func initiallyExpandedStandingGroupIDs(
        in standings: SportsStandings,
        favoriteTeamKeys: Set<String>,
        teamKey: (String, SportsLeague) -> String
    ) -> Set<String> {
        let favoriteGroups = standings.groups.filter { group in
            group.teams.contains { favoriteTeamKeys.contains(teamKey($0.name, standings.league)) }
        }
        if !favoriteGroups.isEmpty {
            return Set(favoriteGroups.map(\.id))
        }
        return Set(standings.groups.prefix(2).map(\.id))
    }

    /// True when a standings club is in My Teams for this league.
    static func standingTeamIsFavorite(
        _ team: SportsStandingTeam,
        league: SportsLeague,
        favoriteTeamKeys: Set<String>,
        teamKey: (String, SportsLeague) -> String
    ) -> Bool {
        favoriteTeamKeys.contains(teamKey(team.name, league))
    }

    /// Count of favorited clubs across the full standings table.
    static func standingFavoriteTeamCount(
        in standings: SportsStandings,
        favoriteTeamKeys: Set<String>,
        teamKey: (String, SportsLeague) -> String
    ) -> Int {
        guard !favoriteTeamKeys.isEmpty else { return 0 }
        return standings.groups.reduce(into: 0) { count, group in
            count += group.teams.filter {
                standingTeamIsFavorite(
                    $0, league: standings.league,
                    favoriteTeamKeys: favoriteTeamKeys, teamKey: teamKey)
            }.count
        }
    }

    /// Optional My Teams-only skim: keeps groups that still have a favorited club.
    static func filteredStandingGroups(
        _ standings: SportsStandings,
        favoriteTeamKeys: Set<String>,
        teamKey: (String, SportsLeague) -> String,
        favoritesOnly: Bool
    ) -> [SportsStandingGroup] {
        guard favoritesOnly else { return standings.groups }
        guard !favoriteTeamKeys.isEmpty else { return [] }
        return standings.groups.compactMap { group in
            let teams = group.teams.filter {
                standingTeamIsFavorite(
                    $0, league: standings.league,
                    favoriteTeamKeys: favoriteTeamKeys, teamKey: teamKey)
            }
            guard !teams.isEmpty else { return nil }
            return SportsStandingGroup(id: group.id, name: group.name, teams: teams)
        }
    }

    static func standingFavoriteBadgeTitle(matchCount: Int) -> String? {
        guard matchCount > 0 else { return nil }
        return matchCount == 1 ? "1 MY TEAM" : "\(matchCount) MY TEAMS"
    }

    /// Collapsed-group preview: top rows plus any favorited clubs further down.
    static func collapsedStandingPreview(
        group: SportsStandingGroup,
        league: SportsLeague,
        favoriteTeamKeys: Set<String>,
        teamKey: (String, SportsLeague) -> String,
        top: Int = 3
    ) -> [(rank: Int, team: SportsStandingTeam)] {
        let ranked = Array(group.teams.enumerated()).map { (rank: $0.offset + 1, team: $0.element) }
        guard top > 0 else { return [] }
        var seen = Set<String>()
        var preview: [(Int, SportsStandingTeam)] = []
        for row in ranked.prefix(top) {
            seen.insert(row.team.id)
            preview.append(row)
        }
        for row in ranked.dropFirst(top) where favoriteTeamKeys.contains(teamKey(row.team.name, league)) {
            guard !seen.contains(row.team.id) else { continue }
            seen.insert(row.team.id)
            preview.append(row)
        }
        return preview
    }

    static func relativePublished(_ date: Date, now: Date = .now) -> String {
        let seconds = Int(now.timeIntervalSince(date))
        if seconds < 60 { return "Just now" }
        if seconds < 3_600 {
            let minutes = max(1, seconds / 60)
            return minutes == 1 ? "1 min ago" : "\(minutes) min ago"
        }
        if seconds < 86_400 {
            let hours = max(1, seconds / 3_600)
            return hours == 1 ? "1 hr ago" : "\(hours) hr ago"
        }
        if seconds < 86_400 * 7 {
            let days = max(1, seconds / 86_400)
            return days == 1 ? "Yesterday" : "\(days) days ago"
        }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    /// In-player Sports Game chrome appears for an explicit sports route, a guide
    /// parse of the live program, or a pinned sports watch context.
    static func showsInPlayerGameChrome(
        hasSportsPlaybackRoute: Bool,
        hasLiveProgramSportsParse: Bool,
        hasPinnedSportsWatch: Bool
    ) -> Bool {
        hasSportsPlaybackRoute || hasLiveProgramSportsParse || hasPinnedSportsWatch
    }

    /// Resolve the scoreboard game for in-player Game chrome.
    /// Prefers an exact feed id, then league + away/home matchup (either order).
    static func resolveActiveFeedGame(
        eventID: String?,
        league: SportsLeague?,
        away: String?,
        home: String?,
        feedGames: [SportsFeedGame]
    ) -> SportsFeedGame? {
        if let eventID, let exact = feedGames.first(where: { $0.id == eventID }) {
            return exact
        }
        guard let league, let away, let home else { return nil }
        if let direct = feedGames.first(where: {
            $0.league == league
                && teamMatches($0.away, expected: away)
                && teamMatches($0.home, expected: home)
        }) {
            return direct
        }
        return feedGames.first(where: {
            $0.league == league
                && teamMatches($0.away, expected: home)
                && teamMatches($0.home, expected: away)
        })
    }

    /// Other live scoreboard games in the same league, excluding the active id.
    static func sameLeagueLiveGames(
        from feedGames: [SportsFeedGame],
        league: SportsLeague,
        excludingID: String?
    ) -> [SportsFeedGame] {
        feedGames.filter { game in
            game.league == league && game.isLive && game.id != excludingID
        }
    }

    static func teamMatches(_ team: String, expected: String) -> Bool {
        let left = team.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let right = expected.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !left.isEmpty, !right.isEmpty else { return false }
        return left == right || left.contains(right) || right.contains(left)
    }

    private static func numericValue(_ raw: String) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let value = Double(trimmed) { return value }
        let filtered = trimmed.filter { $0.isNumber || $0 == "." || $0 == "-" }
        return filtered.isEmpty ? nil : Double(filtered)
    }

    // MARK: - Tip-off reminders (Alerts inbox)

    /// Manual Remind Me is for scheduled tip-offs that have not started.
    static func canRemindTipOff(for game: SportsFeedGame, now: Date = .now) -> Bool {
        guard game.state == .scheduled else { return false }
        return game.start.timeIntervalSince(now) > 0
    }

    /// Guide-backed Sports events use the same Remind Me chrome before tip-off.
    static func canRemindTipOff(eventStart: Date, isLive: Bool, now: Date = .now) -> Bool {
        guard !isLive else { return false }
        return eventStart.timeIntervalSince(now) > 0
    }

    static func tipOffReminderSourceKey(gameID: String) -> String {
        "sports-remind|\(gameID)"
    }

    static var tipOffRemindButtonTitle: String { "Remind Me" }

    static var tipOffRemindedButtonTitle: String { "Reminder Set" }

    /// Living-room clear action once a tip-off reminder is pinned in Alerts.
    static var tipOffClearReminderButtonTitle: String { "Clear Reminder" }

    static func tipOffReminderTitle(league: SportsLeague, title: String) -> String {
        "\(league.rawValue) tip-off reminder"
    }

    static func tipOffReminderBody(
        title: String,
        start: Date,
        broadcast: String?,
        now: Date = .now
    ) -> String {
        var parts = [title]
        if let countdown = countdown(until: start, now: now) {
            parts.append(countdown)
        } else {
            parts.append(start.formatted(date: .omitted, time: .shortened))
        }
        if let broadcast = broadcast?.trimmingCharacters(in: .whitespacesAndNewlines),
           !broadcast.isEmpty {
            parts.append(broadcast)
        }
        return parts.joined(separator: " · ")
    }

    static func tipOffReminderBody(for game: SportsFeedGame, now: Date = .now) -> String {
        tipOffReminderBody(
            title: game.title,
            start: game.start,
            broadcast: game.broadcast,
            now: now
        )
    }

    // MARK: - Starting Soon (Sports Hub reminder shelf)

    /// Living-room due buckets for pinned tip-off reminders.
    enum TipOffReminderDueState: String, Equatable, Sendable {
        case upcoming
        case startingSoon
        case due
        case expired
    }

    static var tipOffReminderSoonSeconds: TimeInterval { 3_600 }

    static var startingSoonShelfTitle: String { "Starting Soon" }

    static var startingSoonEmptySubtitle: String {
        "Remind Me on a tip-off to pin it here."
    }

    static func startingSoonShelfSubtitle(count: Int) -> String? {
        guard count > 0 else { return nil }
        return count == 1 ? "1 tip-off reminder" : "\(count) tip-off reminders"
    }

    static func tipOffReminderDueState(
        start: Date,
        isLive: Bool,
        isFinal: Bool,
        now: Date = .now,
        soonSeconds: TimeInterval = tipOffReminderSoonSeconds
    ) -> TipOffReminderDueState {
        if isFinal { return .expired }
        if isLive || start <= now { return .due }
        if start.timeIntervalSince(now) <= soonSeconds { return .startingSoon }
        return .upcoming
    }

    static func tipOffReminderBadge(for state: TipOffReminderDueState) -> String? {
        switch state {
        case .upcoming: return nil
        case .startingSoon: return "SOON"
        case .due: return "LIVE"
        case .expired: return "FINAL"
        }
    }

    static func tipOffReminderStatusLine(
        start: Date,
        broadcast: String?,
        state: TipOffReminderDueState,
        scoreLine: String?,
        now: Date = .now
    ) -> String {
        switch state {
        case .due:
            if let scoreLine, !scoreLine.isEmpty { return scoreLine }
            return "Tip-off · watch now"
        case .expired:
            if let scoreLine, !scoreLine.isEmpty { return scoreLine }
            return "Final"
        case .startingSoon, .upcoming:
            var parts: [String] = []
            if let countdown = countdown(until: start, now: now) {
                parts.append(countdown)
            } else {
                parts.append(start.formatted(date: .omitted, time: .shortened))
            }
            if let broadcast = broadcast?.trimmingCharacters(in: .whitespacesAndNewlines),
               !broadcast.isEmpty {
                parts.append(broadcast)
            }
            return parts.joined(separator: " · ")
        }
    }

    /// Parse `sports-remind|gameID` source keys from Alerts.
    static func parseTipOffReminderSourceKey(_ sourceKey: String) -> String? {
        let prefix = "sports-remind|"
        guard sourceKey.hasPrefix(prefix) else { return nil }
        let gameID = String(sourceKey.dropFirst(prefix.count))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return gameID.isEmpty ? nil : gameID
    }

    /// Focus card for a resolved Sports tip-off reminder.
    struct TipOffReminderCard: Equatable, Identifiable, Sendable {
        let id: String
        let gameID: String
        let league: SportsLeague
        let title: String
        let statusLine: String
        let badge: String?
        let dueState: TipOffReminderDueState
        let start: Date
        let broadcast: String?

        var accessibilityLabel: String {
            var parts = [league.rawValue, title, statusLine]
            if let badge { parts.insert(badge, at: 0) }
            return parts.joined(separator: ", ")
        }
    }

    static func tipOffReminderCard(
        sourceKey: String,
        game: SportsFeedGame,
        now: Date = .now
    ) -> TipOffReminderCard {
        let state = tipOffReminderDueState(
            start: game.start,
            isLive: game.isLive,
            isFinal: game.state == .final,
            now: now
        )
        let score: String? = {
            if game.isLive || game.state == .final || game.awayScore != nil || game.homeScore != nil {
                return liveNowScoreLine(for: game)
            }
            return nil
        }()
        return TipOffReminderCard(
            id: sourceKey,
            gameID: game.id,
            league: game.league,
            title: game.title,
            statusLine: tipOffReminderStatusLine(
                start: game.start,
                broadcast: game.broadcast,
                state: state,
                scoreLine: score,
                now: now
            ),
            badge: tipOffReminderBadge(for: state),
            dueState: state,
            start: game.start,
            broadcast: game.broadcast
        )
    }

    /// Guide-backed Sports event tip-off card (no live score line).
    static func tipOffReminderCard(
        sourceKey: String,
        event: SportsEvent,
        now: Date = .now
    ) -> TipOffReminderCard {
        let isLive = event.isLive(at: now)
        let isFinal = event.end <= now && !isLive
        let state = tipOffReminderDueState(
            start: event.start, isLive: isLive, isFinal: isFinal, now: now)
        return TipOffReminderCard(
            id: sourceKey,
            gameID: event.id,
            league: event.league,
            title: event.title,
            statusLine: tipOffReminderStatusLine(
                start: event.start,
                broadcast: nil,
                state: state,
                scoreLine: isLive ? "Live now" : (isFinal ? "Final" : nil),
                now: now
            ),
            badge: tipOffReminderBadge(for: state),
            dueState: state,
            start: event.start,
            broadcast: nil
        )
    }

    /// Sort: due → starting soon → upcoming → expired, then by tip-off time.
    static func sortedTipOffReminderCards(
        _ cards: [TipOffReminderCard]
    ) -> [TipOffReminderCard] {
        let rank: [TipOffReminderDueState: Int] = [
            .due: 0, .startingSoon: 1, .upcoming: 2, .expired: 3
        ]
        return cards.sorted { lhs, rhs in
            let l = rank[lhs.dueState] ?? 9
            let r = rank[rhs.dueState] ?? 9
            if l != r { return l < r }
            return lhs.start < rhs.start
        }
    }

    /// Universal Home / Top Shelf: keep tip-offs that still matter for the living room.
    static func livingRoomTipOffReminderCards(
        _ cards: [TipOffReminderCard],
        limit: Int = 12
    ) -> [TipOffReminderCard] {
        Array(
            sortedTipOffReminderCards(cards.filter { $0.dueState != .expired })
                .prefix(max(0, limit))
        )
    }

    /// Compact badge for Top Shelf tip-off tiles.
    static func topShelfTipOffReminderBadge(
        for state: TipOffReminderDueState
    ) -> String? {
        switch state {
        case .due: return "LIVE"
        case .startingSoon: return "SOON"
        case .upcoming: return "REMIND"
        case .expired: return nil
        }
    }

    // MARK: - Tonight skim (Scores & Schedule)

    /// Local hour when the living-room "Tonight" skim begins (5:00 PM).
    static var scheduleTonightHour: Int { 17 }

    static var scheduleTonightChipTitle: String { "Tonight" }

    /// True when the tip-off falls on `day` at or after the Tonight hour.
    /// Live games that already tip after the hour also match so evening scoreboards stay visible.
    static func isTonightGame(
        _ game: SportsFeedGame,
        on day: Date,
        calendar: Calendar = .current
    ) -> Bool {
        guard calendar.isDate(game.start, inSameDayAs: day) else { return false }
        return calendar.component(.hour, from: game.start) >= scheduleTonightHour
    }

    /// Scores & Schedule list after an optional Tonight skim.
    static func filteredScheduleGames(
        _ games: [SportsFeedGame],
        tonightOnly: Bool,
        day: Date,
        calendar: Calendar = .current
    ) -> [SportsFeedGame] {
        guard tonightOnly else { return games }
        return games.filter { isTonightGame($0, on: day, calendar: calendar) }
    }

    static func scheduleTonightCount(
        in games: [SportsFeedGame],
        day: Date,
        calendar: Calendar = .current
    ) -> Int {
        games.reduce(0) { partial, game in
            partial + (isTonightGame(game, on: day, calendar: calendar) ? 1 : 0)
        }
    }

    /// Compact Tonight skim badge (nil when off or empty).
    static func scheduleTonightBadgeTitle(count: Int, enabled: Bool) -> String? {
        guard enabled, count > 0 else { return nil }
        return count == 1 ? "1 TONIGHT" : "\(count) TONIGHT"
    }

    static func scheduleTonightEmptyMessage(dayLabel: String) -> String {
        "No evening tip-offs on \(dayLabel)."
    }

    // MARK: - Recently watched matchups

    static var recentlyWatchedShelfTitle: String { "Recently Watched" }

    static var recentlyWatchedEmptySubtitle: String {
        "Open a matchup or tune a game to build this rail."
    }

    static var recentlyWatchedMaxCount: Int { 12 }

    static func recentlyWatchedShelfSubtitle(count: Int) -> String? {
        guard count > 0 else { return nil }
        return count == 1 ? "1 recent matchup" : "\(count) recent matchups"
    }

    /// Stable key for a scoreboard game in the living-room recent rail.
    static func recentlyWatchedFeedKey(gameID: String) -> String {
        "feed|\(gameID)"
    }

    /// Stable key for a guide-backed sports event.
    static func recentlyWatchedGuideKey(eventID: String) -> String {
        "guide|\(eventID)"
    }

    enum RecentlyWatchedKind: Equatable, Sendable {
        case feed(gameID: String)
        case guide(eventID: String)
    }

    static func parseRecentlyWatchedKey(_ key: String) -> RecentlyWatchedKind? {
        if key.hasPrefix("feed|") {
            let id = String(key.dropFirst(5))
            guard !id.isEmpty else { return nil }
            return .feed(gameID: id)
        }
        if key.hasPrefix("guide|") {
            let id = String(key.dropFirst(6))
            guard !id.isEmpty else { return nil }
            return .guide(eventID: id)
        }
        return nil
    }

    /// Insert `key` at the front of the recent list (deduped, bounded).
    static func rememberingRecentlyWatchedKey(
        _ key: String,
        in existing: [String],
        limit: Int = recentlyWatchedMaxCount
    ) -> [String] {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, parseRecentlyWatchedKey(trimmed) != nil else {
            return Array(existing.prefix(limit))
        }
        var next = existing.filter { $0 != trimmed }
        next.insert(trimmed, at: 0)
        return Array(next.prefix(max(0, limit)))
    }

    struct RecentlyWatchedCard: Equatable, Identifiable, Sendable {
        let id: String
        let kind: RecentlyWatchedKind
        let league: SportsLeague
        let title: String
        let detail: String
        let badge: String?
        let start: Date

        var accessibilityLabel: String {
            var parts = [league.rawValue, title, detail]
            if let badge { parts.insert(badge, at: 0) }
            return parts.joined(separator: ". ")
        }
    }

    static func recentlyWatchedCard(
        for game: SportsFeedGame,
        now: Date = .now
    ) -> RecentlyWatchedCard {
        RecentlyWatchedCard(
            id: recentlyWatchedFeedKey(gameID: game.id),
            kind: .feed(gameID: game.id),
            league: game.league,
            title: game.title,
            detail: scheduleCardDetail(for: game, now: now),
            badge: game.isLive ? "LIVE" : (game.state == .final ? "FINAL" : scheduleTipOffBadge(for: game, now: now)),
            start: game.start
        )
    }

    static func recentlyWatchedCard(
        for event: SportsEvent,
        now: Date = .now
    ) -> RecentlyWatchedCard {
        let live = event.isLive(at: now)
        let detail: String
        if live {
            detail = "Live · \(event.start.formatted(date: .omitted, time: .shortened))"
        } else if event.start > now {
            detail = event.start.formatted(date: .abbreviated, time: .shortened)
        } else {
            detail = "Ended · \(event.start.formatted(date: .abbreviated, time: .shortened))"
        }
        return RecentlyWatchedCard(
            id: recentlyWatchedGuideKey(eventID: event.id),
            kind: .guide(eventID: event.id),
            league: event.league,
            title: event.title,
            detail: detail,
            badge: live ? "LIVE" : nil,
            start: event.start
        )
    }

    /// Resolve ordered recent keys against the current feed + guide catalogs.
    static func recentlyWatchedCards(
        keys: [String],
        feedGames: [SportsFeedGame],
        guideEvents: [SportsEvent],
        now: Date = .now,
        limit: Int = recentlyWatchedMaxCount
    ) -> [RecentlyWatchedCard] {
        let feedByID = Dictionary(uniqueKeysWithValues: feedGames.map { ($0.id, $0) })
        let guideByID = Dictionary(uniqueKeysWithValues: guideEvents.map { ($0.id, $0) })
        var cards: [RecentlyWatchedCard] = []
        cards.reserveCapacity(min(keys.count, limit))
        for key in keys {
            guard cards.count < limit else { break }
            guard let kind = parseRecentlyWatchedKey(key) else { continue }
            switch kind {
            case .feed(let gameID):
                guard let game = feedByID[gameID] else { continue }
                cards.append(recentlyWatchedCard(for: game, now: now))
            case .guide(let eventID):
                guard let event = guideByID[eventID] else { continue }
                cards.append(recentlyWatchedCard(for: event, now: now))
            }
        }
        return cards
    }

    // MARK: - In-player score bug

    /// Compact living-room score overlay while a sports stream is on the Player tab.
    struct ScoreBug: Equatable, Sendable, Identifiable {
        let id: String
        let leagueLabel: String
        let awayShort: String
        let homeShort: String
        let awayScore: String?
        let homeScore: String?
        let statusLine: String
        let isLive: Bool
        let accessibilityLabel: String

        var hasScores: Bool {
            let away = awayScore?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let home = homeScore?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return !away.isEmpty || !home.isEmpty
        }

        var scoreLine: String? {
            guard hasScores else { return nil }
            return "\(awayScore ?? "—")–\(homeScore ?? "—")"
        }
    }

    static var scoreBugEyebrow: String { "SCORE" }

    static var scoreBugShortNameLimit: Int { 14 }

    /// Truncate long team names for the bug without inventing abbreviations.
    static func shortTeamLabel(_ name: String, maxLength: Int = scoreBugShortNameLimit) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard maxLength > 0, !trimmed.isEmpty else { return trimmed }
        guard trimmed.count > maxLength else { return trimmed }
        let end = trimmed.index(trimmed.startIndex, offsetBy: max(1, maxLength - 1))
        return String(trimmed[..<end]) + "…"
    }

    /// Whether the Player-tab score bug should stay up even when chrome auto-hides.
    static func showsPersistentScoreBug(hasSportsWatchChrome: Bool, bug: ScoreBug?) -> Bool {
        hasSportsWatchChrome && bug != nil
    }

    // MARK: - Schedule Follow team (living-room My Teams)

    static var followTeamButtonTitle: String { "Follow" }

    static var unfollowTeamButtonTitle: String { "Unfollow" }

    static func followTeamButtonTitle(isFavorite: Bool) -> String {
        isFavorite ? unfollowTeamButtonTitle : followTeamButtonTitle
    }

    static func followTeamSystemImage(isFavorite: Bool) -> String {
        isFavorite ? "star.slash" : "star"
    }

    /// Menu / VoiceOver label: "Follow Heat" / "Unfollow Heat".
    static func followTeamAccessibilityLabel(
        teamName: String,
        isFavorite: Bool
    ) -> String {
        let name = teamName.trimmingCharacters(in: .whitespacesAndNewlines)
        let action = followTeamButtonTitle(isFavorite: isFavorite)
        if name.isEmpty { return action }
        return "\(action) \(name)"
    }

    /// True when a schedule card should offer Follow/Unfollow for a side.
    static func canFollowScheduleTeam(_ teamName: String) -> Bool {
        !teamName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Focus / select on the score bug opens the in-player Game chrome tab.
    static var scoreBugOpenGameHint: String {
        "Shows the Game panel with scores, box score, and news"
    }

    /// True when the living-room score bug should accept focus and open Game.
    static func scoreBugOpensGameTab(
        hasSportsWatchChrome: Bool,
        bug: ScoreBug?
    ) -> Bool {
        hasSportsWatchChrome && bug != nil
    }

    /// VoiceOver label when the bug is a control that jumps to Game.
    static func scoreBugInteractiveAccessibilityLabel(for bug: ScoreBug) -> String {
        [bug.accessibilityLabel, scoreBugOpenGameHint].joined(separator: ". ")
    }

    /// Project a score bug from the active feed game. Nil when there is nothing useful to show.
    static func scoreBug(for game: SportsFeedGame?) -> ScoreBug? {
        guard let game else { return nil }
        let hasScores = !(game.awayScore ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !(game.homeScore ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasStatus = !(game.status ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard game.isLive || game.state == .final || hasScores || hasStatus else { return nil }

        let awayShort = shortTeamLabel(game.away)
        let homeShort = shortTeamLabel(game.home)
        let statusLine: String = {
            if let tennis = tennisSetLine(for: game), !tennis.isEmpty {
                if let status = game.status?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !status.isEmpty {
                    return "\(status) · \(tennis)"
                }
                return tennis
            }
            if let status = game.status?.trimmingCharacters(in: .whitespacesAndNewlines),
               !status.isEmpty {
                return status
            }
            switch game.state {
            case .live: return "LIVE"
            case .final: return "Final"
            case .postponed: return "Postponed"
            case .scheduled: return "Scheduled"
            }
        }()

        var accessibilityParts = [game.league.rawValue, "\(game.away) versus \(game.home)"]
        if hasScores {
            accessibilityParts.append(
                "\(game.awayScore ?? "no score") to \(game.homeScore ?? "no score")"
            )
        }
        accessibilityParts.append(statusLine)

        return ScoreBug(
            id: game.id,
            leagueLabel: game.league.rawValue,
            awayShort: awayShort,
            homeShort: homeShort,
            awayScore: game.awayScore,
            homeScore: game.homeScore,
            statusLine: statusLine,
            isLive: game.isLive,
            accessibilityLabel: accessibilityParts.joined(separator: ". ")
        )
    }
}
