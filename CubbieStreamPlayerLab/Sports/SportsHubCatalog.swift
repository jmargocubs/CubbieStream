import Foundation

// Adapted from the Kyro-original Sports Hub's event/stream-matching concepts.
// Source: jmargocubs/Kyro, kyro/branding-asset-prep, ae62d49f8ecb7d4cd4f8ba7a76d98e15b46bf0ca,
// iosApp/iosApp/Kyro/Sports. This implementation uses only Kyro X's IPTV catalog and guide.

enum SportsLeague: String, CaseIterable, Identifiable, Sendable {
    case nfl = "NFL", nba = "NBA", nhl = "NHL", mlb = "MLB"
    case collegeFootball = "College Football", collegeBasketball = "College Basketball"
    case collegeBasketballWomen = "Women's College Basketball"
    case soccer = "Soccer", atp = "ATP", wta = "WTA", other = "Other Sports"

    var id: String { rawValue }
}

struct SportsListing {
    let channel: IPTVChannel
    let programs: [EPGProgram]
}

struct SportsEvent: Identifiable, Sendable {
    let id: String
    let league: SportsLeague
    let title: String
    let away: String
    let home: String
    let start: Date
    let end: Date
    let channels: [IPTVChannel]

    func isLive(at date: Date) -> Bool { start <= date && date < end }
}

/// A sports selection is only a request to the existing Live TV session. Keeping
/// this plan pure makes it impossible for the Hub to acquire a second player.
struct SportsWatchPlan {
    let channel: IPTVChannel
    let channels: [IPTVChannel]
    let inline = true

    init?(channel: IPTVChannel, event: SportsEvent, now: Date = .now) {
        guard event.isLive(at: now), channel.streamURL != nil,
              event.channels.contains(where: { $0.id == channel.id && $0.providerID == channel.providerID }) else { return nil }
        self.channel = channel
        channels = event.channels.filter { $0.streamURL != nil }
    }
}

/// Conservative, guide-backed event discovery. A channel name or a generic sports
/// category alone never invents a game. Duplicate guide listings become stream choices.
enum SportsHubCatalog {
    static let maximumChannels = 20_000
    static let maximumPrograms = 40_000
    static let maximumEvents = 500

    static func events(from listings: [SportsListing], now: Date = .now) -> [SportsEvent] {
        let lower = now.addingTimeInterval(-6 * 3_600)
        let upper = now.addingTimeInterval(7 * 86_400)
        var grouped: [String: SportsEvent] = [:]
        var inspected = 0
        for listing in listings.prefix(maximumChannels) {
            if Task.isCancelled { break }
            for program in listing.programs {
                inspected += 1
                if inspected > maximumPrograms { break }
                guard program.endDate > lower, program.startDate < upper,
                      let parsed = parse(program.title, channel: listing.channel) else { continue }
                // Namespaced with the actual IPTV provider; similarly named events in
                // different accounts must never share an identity or playback choices.
                let key = "\(listing.channel.providerID.uuidString)|\(parsed.league.rawValue)|\(parsed.away.lowercased())|\(parsed.home.lowercased())|\(Int(program.startDate.timeIntervalSince1970 / 1_800))"
                if let existing = grouped[key] {
                    if !existing.channels.contains(where: { $0.id == listing.channel.id }) {
                        grouped[key] = SportsEvent(id: existing.id, league: existing.league,
                            title: existing.title, away: existing.away, home: existing.home,
                            start: existing.start, end: existing.end,
                            channels: existing.channels + [listing.channel])
                    }
                } else if grouped.count < maximumEvents {
                    grouped[key] = SportsEvent(id: key, league: parsed.league,
                        title: "\(parsed.away) vs \(parsed.home)", away: parsed.away,
                        home: parsed.home, start: program.startDate, end: program.endDate,
                        channels: [listing.channel])
                }
            }
            if inspected > maximumPrograms { break }
        }
        // Some IPTV event channels have no guide row of their own. Add them as
        // alternate streams only when a guide event is already live and the
        // channel name itself spells out the same two competitors and league.
        // A generic broadcaster name is never evidence for this event.
        let liveByMatch = Dictionary(grouping: grouped.values.filter { $0.isLive(at: now) }) {
            matchKey(providerID: $0.channels[0].providerID, league: $0.league,
                     away: $0.away, home: $0.home)
        }
        for listing in listings.prefix(maximumChannels) where listing.channel.streamURL != nil {
            guard let parsed = parse(listing.channel.name, channel: listing.channel),
                  let matches = liveByMatch[matchKey(providerID: listing.channel.providerID,
                                                     league: parsed.league, away: parsed.away,
                                                     home: parsed.home)],
                  matches.count == 1, let event = matches.first,
                  let existing = grouped[event.id],
                  !existing.channels.contains(where: { $0.id == listing.channel.id }) else { continue }
            grouped[event.id] = SportsEvent(id: existing.id, league: existing.league,
                title: existing.title, away: existing.away, home: existing.home,
                start: existing.start, end: existing.end,
                channels: existing.channels + [listing.channel])
        }
        return grouped.values.sorted {
            if $0.start != $1.start { return $0.start < $1.start }
            return $0.id < $1.id
        }
    }

    private static func matchKey(providerID: UUID, league: SportsLeague,
                                 away: String, home: String) -> String {
        "\(providerID.uuidString)|\(league.rawValue)|\(away.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).lowercased())|\(home.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).lowercased())"
    }

    static func parse(_ title: String, channel: IPTVChannel) -> (league: SportsLeague, away: String, home: String)? {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let folded = clean.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).lowercased()
        guard !["replay", "highlights", "preview", "pregame", "postgame", "re-air"].contains(where: folded.contains) else {
            return nil
        }
        let separators = [" vs. ", " vs ", " v. ", " v ", " at ", " @ "]
        guard let separator = separators.first(where: folded.contains),
              let range = clean.range(of: separator, options: [.caseInsensitive, .diacriticInsensitive]) else { return nil }
        var away = String(clean[..<range.lowerBound])
        var home = String(clean[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        let titleLeague = league(for: clean.lowercased())
        let league = titleLeague == .other
            ? league(for: "\(channel.name) \(channel.category)".lowercased())
            : titleLeague
        // A generic listing has too little evidence to call the pairing a sport.
        guard league != .other else { return nil }
        if let colon = away.lastIndex(of: ":") { away = String(away[away.index(after: colon)...]) }
        away = away.trimmingCharacters(in: .whitespacesAndNewlines)
        // Broadcast annotations do not change the competitors or create another event.
        var removedAnnotation = true
        while removedAnnotation {
            removedAnnotation = false
            for suffix in [" (Live)", " (HD)", " - Live", " - HD"]
            where home.lowercased().hasSuffix(suffix.lowercased()) {
                home = String(home.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                removedAnnotation = true
                break
            }
        }
        guard away.count >= 2, home.count >= 2, away.count <= 80, home.count <= 80,
              away.lowercased() != home.lowercased() else { return nil }
        return (league, away, home)
    }

    private static func league(for text: String) -> SportsLeague {
        if text.contains("ncaaw") || text.contains("women's college basketball") || text.contains("womens-college-basketball") { return .collegeBasketballWomen }
        if text.contains("college football") || text.contains("ncaa football") { return .collegeFootball }
        if text.contains("college basketball") || text.contains("ncaa basketball") { return .collegeBasketball }
        if text.contains("nfl") { return .nfl }
        if text.contains("nba") { return .nba }
        if text.contains("nhl") { return .nhl }
        if text.contains("mlb") || text.contains("baseball") { return .mlb }
        if text.contains("soccer") || text.contains("premier league") || text.contains("champions league") { return .soccer }
        if text.contains("wta") { return .wta }
        if text.contains("atp") { return .atp }
        if text.contains("tennis") { return .other }
        return .other
    }
}
