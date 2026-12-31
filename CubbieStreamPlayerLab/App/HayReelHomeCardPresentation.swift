import Foundation

// HayReel Home card VoiceOver and watched-check rules over MediaItem.

enum HomeCardPresentation {
    /// Finished titles that are not mid-resume show a watched check.
    static func showsWatchedCheck(_ item: MediaItem) -> Bool {
        item.isPlayed && item.resumePositionTicks == 0
    }

    /// Spoken label: episodes include series context that posters omit visually.
    static func accessibilityLabel(for item: MediaItem, includesResume: Bool) -> String {
        var parts: [String] = []
        if item.kind == .episode {
            parts.append(HomeFeedMeta.cardTitle(for: item))
            if let season = item.seasonNumber, let episode = item.episodeNumber {
                parts.append("\(season == 0 ? "Specials" : "Season \(season)"), Episode \(episode)")
            }
            let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty, title.caseInsensitiveCompare(item.seriesName ?? "") != .orderedSame {
                parts.append(title)
            }
        } else {
            parts.append(item.title)
            if !item.subtitle.isEmpty { parts.append(item.subtitle) }
        }
        if includesResume, let caption = HomeFeedMeta.resumeCaption(for: item) { parts.append(caption) }
        if showsWatchedCheck(item) { parts.append("watched") }
        return parts.joined(separator: ", ")
    }
}
