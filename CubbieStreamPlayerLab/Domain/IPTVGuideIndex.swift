import Foundation

// Kyro X per-provider guide index (Build 4 "IPTV EPG repair"). Original Kyro X code.
// Replaces the service's single `programsByChannelID` dictionary, which was keyed by the raw XMLTV id
// (so "News.US" and "news.us" never met) and shared between providers. Built off the main actor.

struct IPTVProviderGuide: Sendable {
    var programs: [EPGProgram] = []
    var aliases: [String: String] = [:]
    var fetchedAt: Date = .distantPast
    /// Latest programme end: whether the guide still reaches into the future.
    var coverageEnd: Date?
    private var programsByKey: [String: [EPGProgram]] = [:]
    private var idsByNameKey: [String: [String]] = [:]

    static let empty = IPTVProviderGuide()

    init() {}

    /// - Parameter programs: already tagged with the provider's id prefix.
    init(programs: [EPGProgram], aliases: [String: String], fetchedAt: Date) {
        self.programs = programs
        self.aliases = aliases
        self.fetchedAt = fetchedAt
        var byKey: [String: [EPGProgram]] = [:]
        var latest: Date?
        for program in programs {
            byKey[IPTVGuideMatching.key(program.channelID) ?? program.channelID, default: []].append(program)
            if latest.map({ program.endDate > $0 }) ?? true { latest = program.endDate }
        }
        programsByKey = byKey
        coverageEnd = latest
        var names: [String: [String]] = [:]
        for (id, name) in aliases {
            guard let key = IPTVGuideMatching.key(id), byKey[key] != nil else { continue }
            for nameKey in IPTVGuideMatching.nameKeys(for: name) { names[nameKey, default: []].append(key) }
        }
        idsByNameKey = names
    }

    var isEmpty: Bool { programs.isEmpty }

    /// Programmes for a channel: its guide id first, then its name (plain, then without country marker
    /// and quality tags). When several guide channels share a name, the one with the most programmes wins.
    func programs(for channel: IPTVChannel) -> [EPGProgram] {
        if let key = IPTVGuideMatching.key(channel.guideID), let exact = programsByKey[key], !exact.isEmpty {
            return exact
        }
        for nameKey in IPTVGuideMatching.nameKeys(for: channel.name) {
            let candidates = (idsByNameKey[nameKey] ?? []).compactMap { programsByKey[$0] }
            if let best = candidates.max(by: { $0.count < $1.count }), !best.isEmpty { return best }
        }
        return []
    }

    /// Search only already-imported listings in the next 24 hours. Keep one
    /// hit per exact channel; lookup uses the same mapping as the guide.
    func searchChannels(_ channels: [IPTVChannel], providerID: UUID, query: String,
                        now: Date, limit: Int) -> [LiveTVProgramMatch] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard needle.count >= 2, limit > 0, !isEmpty else { return [] }
        let end = now.addingTimeInterval(24 * 3600)
        var titleMatches: [String: Bool] = [:]
        var rows: [LiveTVProgramMatch] = []
        for (offset, channel) in channels.enumerated() where channel.providerID == providerID {
            if offset.isMultiple(of: 128), Task.isCancelled { return [] }
            var best: EPGProgram?
            for program in programs(for: channel) where program.endDate > now && program.startDate < end {
                if let best, best.startDate <= program.startDate { continue }
                let match: Bool
                if let cached = titleMatches[program.title] {
                    match = cached
                } else {
                    match = program.title.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                    if titleMatches.count < 8192 { titleMatches[program.title] = match }
                }
                if match { best = program }
            }
            if let best { rows.append(.init(channel: channel, program: best)) }
            if rows.count >= limit { break }
        }
        return rows
    }

    /// True when some programme is airing or about to air at `date` and the guide reaches `horizon` past it.
    func covers(_ date: Date, horizon: TimeInterval) -> Bool {
        guard let coverageEnd else { return false }
        return coverageEnd > date.addingTimeInterval(horizon)
    }

    /// Drops programmes that ended before `cutoff` (a stale cache is mostly the past).
    func pruned(endingBefore cutoff: Date) -> IPTVProviderGuide {
        let kept = programs.filter { $0.endDate > cutoff }
        guard kept.count != programs.count else { return self }
        return IPTVProviderGuide(programs: kept, aliases: aliases, fetchedAt: fetchedAt)
    }
}
