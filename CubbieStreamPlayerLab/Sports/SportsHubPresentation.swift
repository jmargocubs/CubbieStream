import Foundation

/// Pure Sports Hub presentation helpers. Behavior-only; no donor layout or copy.
enum SportsHubPresentation {
    enum BoxScoreTeam: String, CaseIterable, Identifiable {
        case all = "All"
        case away = "Away"
        case home = "Home"
        var id: String { rawValue }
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
