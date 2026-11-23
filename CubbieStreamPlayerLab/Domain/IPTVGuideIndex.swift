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
