import Foundation

// Kyro-original donor: jmargocubs/Kyro @ ae62d49f, LiveTV/Home/LiveTVHomeLayout.swift and
// LiveTV/Home/LiveTVUpNext.swift. Re-expressed over Kyro X IPTVChannel/EPGProgram, not copied.
// Home only inspects bounded recent/favorite previews; IPTVService remains the sole catalog/EPG owner.

enum IPTVHomeContentState: Equatable {
    case setup
    case loading
    case failed(String)
    case noChannels
    case ready

    /// Home does not depend on Guide's filtered row count: a saved empty search/category must
    /// never hide the Home rails or its setup/error state.
    static func resolve(hasProviders: Bool, isLoading: Bool, errorMessage: String?,
                        channelCount: Int) -> Self {
        guard hasProviders else { return .setup }
        guard channelCount > 0 else {
            if isLoading { return .loading }
            if let errorMessage { return .failed(errorMessage) }
            return .noChannels
        }
        return .ready
    }
}

struct IPTVHomeCard: Identifiable {
    let channel: IPTVChannel
    let current: EPGProgram?
    let next: EPGProgram?
    var id: String { channel.id }
}

struct IPTVHomeUpNext: Identifiable {
    let channel: IPTVChannel
    let program: EPGProgram
    var id: String { "\(channel.id)|\(program.id)" }
}

struct IPTVHomeSections {
    static let recentLimit = 10
    static let favoriteLimit = 12
    static let continueLimit = 3
    static let upNextLimit = 8

    let continueWatching: [IPTVHomeCard]
    let recentlyWatched: [IPTVHomeCard]
    let favorites: [IPTVHomeCard]
    let upNext: [IPTVHomeUpNext]

    /// Inputs are already provider-scoped by IPTVService, but check again so a provider switch
    /// cannot briefly show the previous provider's Home while its catalog is rebuilding.
    static func build(providerID: UUID?, recents: [IPTVChannel], favorites: [IPTVChannel],
                      now: Date, programs: (IPTVChannel) -> [EPGProgram]) -> Self {
        guard let providerID else {
            return Self(continueWatching: [], recentlyWatched: [], favorites: [], upNext: [])
        }
        func preview(_ source: [IPTVChannel], limit: Int) -> [IPTVChannel] {
            var seen = Set<String>()
            var result: [IPTVChannel] = []
            for channel in source {
                if result.count == limit { break }
                guard channel.providerID == providerID, seen.insert(channel.id).inserted else { continue }
                result.append(channel)
            }
            return result
        }

        let recentChannels = preview(recents, limit: recentLimit)
        let favoriteChannels = preview(favorites, limit: favoriteLimit)
        var cards: [String: IPTVHomeCard] = [:]
        for channel in recentChannels + favoriteChannels where cards[channel.id] == nil {
            let schedule = programs(channel)
            let current = schedule.first { $0.isCurrent(at: now)
                && !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            let next = schedule.filter { $0.startDate > now && $0.endDate > $0.startDate
                && !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .min { $0.startDate < $1.startDate }
            cards[channel.id] = IPTVHomeCard(channel: channel, current: current, next: next)
        }
        let recentCards = recentChannels.compactMap { cards[$0.id] }
        let favoriteCards = favoriteChannels.compactMap { cards[$0.id] }
        var seenPrograms = Set<String>()
        let upNext = favoriteCards.compactMap { card -> IPTVHomeUpNext? in
            guard let next = card.next else { return nil }
            let guideID = next.channelID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let identity = "\(guideID.isEmpty ? card.channel.id : guideID)|\(next.startDate.timeIntervalSince1970)"
            guard seenPrograms.insert(identity).inserted else { return nil }
            return IPTVHomeUpNext(channel: card.channel, program: next)
        }
        .sorted {
            if $0.program.startDate != $1.program.startDate { return $0.program.startDate < $1.program.startDate }
            return $0.channel.id < $1.channel.id
        }
        return Self(continueWatching: Array(recentCards.prefix(continueLimit)),
                    recentlyWatched: Array(recentCards.dropFirst(continueLimit)),
                    favorites: favoriteCards, upNext: Array(upNext.prefix(upNextLimit)))
    }
}
