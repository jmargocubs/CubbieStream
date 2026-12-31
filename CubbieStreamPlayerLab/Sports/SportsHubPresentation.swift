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
}
