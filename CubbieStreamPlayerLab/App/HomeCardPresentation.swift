import Foundation

// Adapted from Silo (AGPL-3.0-or-later), Copyright (C) 2026 Silo Media L.L.C. and contributors.
// Provenance: adapts the VoiceOver/episode-context rules of the Silo Apple client's Home cards
// (AGPL-3.0-or-later, jmargocubs/Kyro @ ae62d49f8ecb7d4cd4f8ba7a76d98e15b46bf0ca):
//   iosApp/iosApp/Components/EpisodeCardCaption.swift (accessibilityLabel)
//   iosApp/iosApp/Screens/Home/Feed/HomeFeedKit.swift  (HomeWatchedCheck, card accessibility)
// Rewritten over Kyro X's provider-neutral `MediaItem`. See docs/silo-agpl-compliance.md.
// Foundation-only so it compiles in the host test harness.

enum HomeCardPresentation {
    /// Whether a card carries the small watched check: only finished items that are not mid-resume.
    static func showsWatchedCheck(_ item: MediaItem) -> Bool {
        item.isPlayed && item.resumePositionTicks == 0
    }

    /// One spoken label per card. Episode cards are drawn with the series name, so the season and
    /// episode context is spoken even though posters never show it.
    static func accessibilityLabel(for item: MediaItem, includesResume: Bool) -> String {
        var parts: [String] = []
        if item.kind == .episode {
            parts.append(HomeFeedMeta.cardTitle(for: item))
            if let season = item.seasonNumber, let episode = item.episodeNumber {
                parts.append("\(season == 0 ? "Specials" : "Season \(season)"), Episode \(episode)")
            }
            let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty, title.caseInsensitiveCompare(item.seriesName ?? "") != .orderedSame { parts.append(title) }
        } else {
            parts.append(item.title)
            if !item.subtitle.isEmpty { parts.append(item.subtitle) }
        }
        if includesResume, let caption = HomeFeedMeta.resumeCaption(for: item) { parts.append(caption) }
        if showsWatchedCheck(item) { parts.append("watched") }
        return parts.joined(separator: ", ")
    }
}
