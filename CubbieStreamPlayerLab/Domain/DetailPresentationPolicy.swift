import Foundation

enum DetailFetchPhase: Equatable {
    case pending
    case failed
    case ready
}

enum DetailLookup<Value: Equatable>: Equatable {
    case pending
    case failed
    case ready(Value)
}

enum DetailPrimaryAvailability: Equatable {
    case checking
    case lookupFailed
    case premiereMissing
    case missingPlaybackSource
    case none
    case sessionChanged
}

enum DetailSeriesPrimary: Equatable {
    case play(MediaItem)
    case unavailable(DetailPrimaryAvailability)
}

enum DetailPresentationPolicy {
    static func verifiedNextEpisode(_ candidate: MediaItem?, for seriesID: String) -> MediaItem? {
        verifiedSeriesEpisode(candidate, seriesID: seriesID)
    }

    /// Next Up must belong to this series and identify a real episode. A resume
    /// position is not required; callers use `hasResumeProgress` for the label.
    static func verifiedSeriesEpisode(_ candidate: MediaItem?, seriesID: String) -> MediaItem? {
        guard let candidate, candidate.kind == .episode, !candidate.id.isEmpty,
              !seriesID.isEmpty, candidate.seriesID == seriesID,
              let season = candidate.seasonNumber, season >= 0,
              let episode = candidate.episodeNumber, episode > 0 else { return nil }
        return candidate
    }

    /// Detail-screen primary episode. A verified Next Up row wins, including an
    /// in-progress resume. With no valid Next Up, the only start fallback is
    /// season 1 episode 1 from the verified listing. A later episode never
    /// fills a hole.
    static func seriesPrimaryAction(seriesID: String, sessionMatches: Bool,
                                    nextUp: DetailLookup<MediaItem?>,
                                    seasons: DetailLookup<[MediaItem]>,
                                    premiereEpisodes: DetailLookup<[MediaItem]>) -> DetailSeriesPrimary {
        guard sessionMatches, !seriesID.isEmpty else { return .unavailable(.sessionChanged) }
        if case .ready(let candidate) = nextUp,
           let verified = verifiedSeriesEpisode(candidate, seriesID: seriesID) {
            return .play(verified)
        }
        if nextUp == .pending || seasons == .pending || premiereEpisodes == .pending {
            return .unavailable(.checking)
        }
        guard case .ready(let seasonItems) = seasons else { return .unavailable(.lookupFailed) }
        if seasonItems.isEmpty { return .unavailable(.none) }
        guard seasonItems.contains(where: { $0.seasonNumber == 1 }) else {
            return .unavailable(.premiereMissing)
        }
        guard case .ready(let episodes) = premiereEpisodes else { return .unavailable(.lookupFailed) }
        return openingSelection(episodes, seriesID: seriesID)
    }

    static func playableItem(for item: MediaItem, verifiedNextEpisode: MediaItem?) -> MediaItem? {
        switch item.kind {
        case .movie: item
        case .series: Self.verifiedNextEpisode(verifiedNextEpisode, for: item.id)
        case .episode: item
        default: nil
        }
    }

    static func playbackActionTitle(for episode: MediaItem, continuing: Bool) -> String {
        let verb = continuing ? "Continue" : "Play"
        guard let season = episode.seasonNumber, season >= 0,
              let number = episode.episodeNumber, number > 0 else { return verb }
        return "\(verb) S\(season) E\(number)"
    }

    static func episodeActionTitle(_ episode: MediaItem) -> String? {
        let title = episode.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? nil : title
    }

    static func availabilityMessage(_ availability: DetailPrimaryAvailability) -> String {
        switch availability {
        case .checking: "Checking available episodes…"
        case .lookupFailed: "Episode availability could not be verified."
        case .premiereMissing: "The first episode could not be verified."
        case .missingPlaybackSource: "No playable source is available for this episode."
        case .none: "No playable episode is available."
        case .sessionChanged: "Library session changed. Reopen this title to continue."
        }
    }

    static func hasResumeProgress(_ item: MediaItem) -> Bool {
        resumeSeconds(item) != nil
    }

    static func progressFraction(_ item: MediaItem) -> Double? {
        guard let seconds = resumeSeconds(item), let runtime = item.runtimeMinutes, runtime > 0 else { return nil }
        let fraction = seconds / (Double(runtime) * 60)
        guard fraction.isFinite, fraction > 0 else { return nil }
        return min(fraction, 1)
    }

    private static func resumeSeconds(_ item: MediaItem) -> Double? {
        PlaybackResumePolicy.seconds(ticks: item.resumePositionTicks,
                                     runtimeMinutes: item.runtimeMinutes,
                                     isPlayed: item.isPlayed)
    }

    static func episodeNumber(_ item: MediaItem) -> String? {
        guard let season = item.seasonNumber, season >= 0,
              let episode = item.episodeNumber, episode > 0 else { return nil }
        return String(format: "S%02d · E%02d", season, episode)
    }

    static func year(_ value: Int) -> String { String(value) }

    private static func openingSelection(_ episodes: [MediaItem], seriesID: String) -> DetailSeriesPrimary {
        let belongs: (MediaItem) -> Bool = { episode in
            (episode.seriesID == nil || episode.seriesID == seriesID) &&
            (episode.seasonNumber == nil || episode.seasonNumber == 1)
        }
        let numberedOne = episodes.filter { $0.episodeNumber == 1 && belongs($0) }
        if let playable = numberedOne.first(where: { verifiedPremiere($0, seriesID: seriesID) }) {
            return .play(playable)
        }
        if numberedOne.contains(where: { $0.id.isEmpty || $0.kind != .episode }) {
            return .unavailable(.missingPlaybackSource)
        }
        let hasLaterEpisode = episodes.contains { belongs($0) && ($0.episodeNumber ?? 0) > 1 }
        if hasLaterEpisode || !numberedOne.isEmpty { return .unavailable(.premiereMissing) }
        return .unavailable(.none)
    }

    private static func verifiedPremiere(_ episode: MediaItem, seriesID: String) -> Bool {
        episode.kind == .episode && !episode.id.isEmpty && episode.episodeNumber == 1 &&
        (episode.seriesID == nil || episode.seriesID == seriesID) &&
        (episode.seasonNumber == nil || episode.seasonNumber == 1)
    }
}
