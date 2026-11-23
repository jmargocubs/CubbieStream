import Foundation

/// Pure, dependency-free ordering and selection rules for the in-player episode
/// picker. Kept out of the SwiftUI layer so the behavior can be unit-tested
/// without a server or a simulator.
enum EpisodePlaybackLogic {
    /// The season to preselect when the picker opens: the season that owns the
    /// currently playing episode, otherwise the first season.
    static func defaultSeasonID(seasons: [MediaItem], currentSeasonNumber: Int?) -> String? {
        if let number = currentSeasonNumber,
           let match = seasons.first(where: { $0.seasonNumber == number }) {
            return match.id
        }
        return seasons.first?.id
    }

    static func isCurrent(episode: MediaItem, currentEpisodeID: String?) -> Bool {
        episode.id == currentEpisodeID
    }

    /// Episodes sorted by their episode number, guarding against a missing one.
    static func sortedEpisodes(_ episodes: [MediaItem]) -> [MediaItem] {
        episodes.sorted { ($0.episodeNumber ?? 0) < ($1.episodeNumber ?? 0) }
    }

    /// Selects only the immediately following episode number. A numbered gap is treated as
    /// unavailable; after a real season finale, the next non-empty season must begin at episode 1.
    static func sequentialNextEpisode(current: MediaItem, currentSeason: [MediaItem],
                                      nextNonemptySeason: [MediaItem]?) -> MediaItem? {
        guard current.kind == .episode, let number = current.episodeNumber,
              currentSeason.contains(where: { $0.id == current.id }) else { return nil }
        let sorted = currentSeason.sorted { ($0.episodeNumber ?? Int.max) < ($1.episodeNumber ?? Int.max) }
        if let next = sorted.first(where: { ($0.episodeNumber ?? Int.min) > number }) {
            return next.episodeNumber == number + 1 ? next : nil
        }
        guard let following = nextNonemptySeason, !following.isEmpty else { return nil }
        let first = following.sorted { ($0.episodeNumber ?? Int.max) < ($1.episodeNumber ?? Int.max) }.first
        return first?.episodeNumber == 1 ? first : nil
    }

    static func episodeLabel(for episode: MediaItem) -> String {
        if let number = episode.episodeNumber {
            return "\(number). \(episode.title)"
        }
        return episode.title
    }

    /// The next in-player episode, or why one cannot be verified yet.
    /// `cachedNextUp` is accepted so callers can prove a Home Next Up row is
    /// never the selection. A gap, another series, or a missing number stops
    /// the search instead of skipping ahead.
    enum SuccessorStep: Equatable {
        case play(MediaItem)
        case endOfSeason
        case unavailable
    }

    static func successorStep(after current: MediaItem, in seasonEpisodes: [MediaItem],
                              ignoring cachedNextUp: MediaItem? = nil) -> SuccessorStep {
        _ = cachedNextUp
        guard let seriesID = current.seriesID, !seriesID.isEmpty,
              let currentNumber = current.episodeNumber,
              isPlayableEpisode(current, seriesID: seriesID) else { return .unavailable }
        let playable = seasonEpisodes.filter { isPlayableEpisode($0, seriesID: seriesID) }
        if let next = playable.first(where: { $0.episodeNumber == currentNumber + 1 }) {
            return .play(next)
        }
        if playable.contains(where: { ($0.episodeNumber ?? -1) > currentNumber }) {
            return .unavailable
        }
        return .endOfSeason
    }

    /// Episode 1 of the immediate next season. A later episode does not stand
    /// in when the premiere is missing.
    static func openingEpisode(in episodes: [MediaItem], seriesID: String) -> MediaItem? {
        guard !seriesID.isEmpty else { return nil }
        return episodes.first { isPlayableEpisode($0, seriesID: seriesID) && $0.episodeNumber == 1 }
    }

    /// Resolves one verified successor from listings the server already returned.
    /// `nextSeason` must be exactly the following season number. `cachedNextUp`
    /// cannot fill a hole or replace the sequential episode.
    static func nextPlayableEpisode(after current: MediaItem, currentSeasonEpisodes: [MediaItem],
                                    nextSeason: MediaItem?, nextSeasonEpisodes: [MediaItem],
                                    cachedNextUp: MediaItem? = nil) -> MediaItem? {
        switch successorStep(after: current, in: currentSeasonEpisodes, ignoring: cachedNextUp) {
        case .play(let episode):
            return episode
        case .unavailable:
            return nil
        case .endOfSeason:
            guard let seriesID = current.seriesID,
                  let seasonNumber = current.seasonNumber,
                  nextSeason?.seasonNumber == seasonNumber + 1 else { return nil }
            return openingEpisode(in: nextSeasonEpisodes, seriesID: seriesID)
        }
    }

    static func isPlayableEpisode(_ item: MediaItem, seriesID: String) -> Bool {
        item.kind == .episode && item.seriesID == seriesID && !item.id.isEmpty && item.episodeNumber != nil
    }
}
