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

    /// Compact Live Now diagnostics lines for the Watch tab (match rank, active stream, refresh age).
    static func liveNowDiagnostics(
        game: SportsFeedGame,
        candidates: [SportsStreamCandidate],
        currentChannel: IPTVChannel?,
        failoverNote: String?,
        feedUpdatedAt: Date?,
        now: Date = .now
    ) -> [String] {
        var lines: [String] = []
        if let matchLine = liveNowMatchLine(for: game) {
            lines.append(matchLine)
        }
        if let currentChannel {
            if let index = candidates.firstIndex(where: {
                $0.channel.id == currentChannel.id && $0.channel.providerID == currentChannel.providerID
            }) {
                let candidate = candidates[index]
                lines.append("Playing \(currentChannel.name) · \(index + 1) of \(candidates.count)")
                lines.append(confidenceCaption(for: candidate))
            } else {
                lines.append("Playing \(currentChannel.name)")
            }
        } else if !candidates.isEmpty {
            lines.append("\(candidates.count) ranked streams ready")
        }
        if let note = failoverNote?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            lines.append(note)
        }
        if let feedUpdatedAt {
            lines.append(scoreRefreshCaption(since: feedUpdatedAt, now: now))
        }
        return lines
    }

    static func scoreRefreshCaption(since updatedAt: Date, now: Date = .now) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(updatedAt)))
        if seconds < 5 { return "Scores just updated" }
        if seconds < 60 { return "Scores updated \(seconds)s ago" }
        let minutes = seconds / 60
        return minutes == 1 ? "Scores updated 1 min ago" : "Scores updated \(minutes) min ago"
    }

    /// Poll interval while a live game is open on Watch (faster pinned-score refresh).
    static let liveWatchFeedRefreshSeconds: UInt64 = 30
    /// Background scoreboard poll when nothing is being watched.
    static let idleFeedRefreshSeconds: UInt64 = 120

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

    /// Compact tennis set line for score cards (e.g. "6-4 · 3-6 · 7-5").
    static func tennisSetsLine(for game: SportsFeedGame) -> String? {
        guard !game.sets.isEmpty else { return nil }
        let parts = game.sets.map { set in
            "\(set.away ?? "—")-\(set.home ?? "—")"
        }
        return parts.joined(separator: " · ")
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

    private static func teamMatches(_ team: String, expected: String) -> Bool {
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
}
