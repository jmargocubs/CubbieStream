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

    static func episodeLabel(for episode: MediaItem) -> String {
        if let number = episode.episodeNumber {
            return "\(number). \(episode.title)"
        }
        return episode.title
    }
}
