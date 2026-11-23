import Foundation

// Adapted from Silo (AGPL-3.0-or-later), Copyright (C) 2026 Silo Media L.L.C. and contributors.
// Provenance: Kyro X logic adapting the Series detail experience of the Silo Apple client
// (AGPL-3.0-or-later, jmargocubs/Kyro @ ae62d49f8ecb7d4cd4f8ba7a76d98e15b46bf0ca):
//   iosApp/iosApp/Components/EpisodeCardCaption.swift          (railTitle "S01E02 · Pilot", spoken label)
//   iosApp/iosApp/Screens/Detail/Phone/PhoneEpisodeFormatting.swift  (rail progress / accessibility)
//   iosApp/iosApp/Screens/Detail/SeriesEpisodeWindow.swift     (orderedSeasons: specials last, dedupe)
//   iosApp/iosApp/Screens/Detail/SeriesSeasonSelection.swift   (latest season choice wins)
//   iosApp/iosApp/Screens/Detail/Phone/PhoneSeasonChips.swift  (season label rule)
// The rules are re-expressed against Kyro X's provider-neutral `MediaItem`; no Silo model,
// networking or theme code is used. See docs/silo-agpl-compliance.md.
// Foundation-only so it compiles in the host test harness.

/// Season ordering and labels for the Series page.
enum SeriesSeasonPresentation {
    /// Seasons in reading order: numbered seasons ascending, Specials (season 0) last, and a
    /// season number never listed twice (the first one wins). Seasons without a number keep
    /// their incoming relative order after the numbered ones.
    static func ordered(_ seasons: [MediaItem]) -> [MediaItem] {
        var seen = Set<Int>()
        let unique = seasons.filter { season in
            guard let number = season.seasonNumber else { return true }
            return seen.insert(number).inserted
        }
        let numbered = unique.enumerated().filter { $0.element.seasonNumber != nil }
        let unnumbered = unique.filter { $0.seasonNumber == nil }
        let sorted = numbered.sorted { lhs, rhs in
            let l = lhs.element.seasonNumber ?? 0, r = rhs.element.seasonNumber ?? 0
            if (l == 0) != (r == 0) { return r == 0 }
            return l == r ? lhs.offset < rhs.offset : l < r
        }.map(\.element)
        return sorted + unnumbered
    }

    /// "Season 2", "Specials", or the provider's own non-empty name when it has no number.
    static func label(for season: MediaItem) -> String {
        if let number = season.seasonNumber { return number == 0 ? "Specials" : "Season \(number)" }
        let title = season.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? "Season" : title
    }

    /// "Season 2 Episodes" / "Specials" / "Episodes" before a season is chosen.
    static func episodesTitle(for season: MediaItem?) -> String {
        guard let season else { return "Episodes" }
        let label = label(for: season)
        return season.seasonNumber == 0 ? label : "\(label) Episodes"
    }

    /// "10 episodes", or nil when the count is unknown or zero.
    static func countText(_ count: Int?) -> String? {
        guard let count, count > 0 else { return nil }
        return "\(count) episode\(count == 1 ? "" : "s")"
    }

    /// "3 Seasons" for the hero facts line; specials are not counted. Nil until seasons load.
    static func seasonCountText(_ seasons: [MediaItem]) -> String? {
        let count = ordered(seasons).filter { ($0.seasonNumber ?? 0) > 0 }.count
        guard count > 0 else { return nil }
        return "\(count) Season\(count == 1 ? "" : "s")"
    }

    /// The season to open first: the one holding the viewer's next episode, else the first
    /// numbered season, else the first listed.
    static func initialSeason(in seasons: [MediaItem], preferredNumber: Int?) -> MediaItem? {
        let ordered = ordered(seasons)
        if let preferredNumber, let match = ordered.first(where: { $0.seasonNumber == preferredNumber }) {
            return match
        }
        return ordered.first
    }
}

/// Caption, progress and spoken-label rules for one episode card on the Series page.
enum SeriesEpisodeCaption {
    /// "S01E02", zero padded so codes line up across a rail.
    static func code(season: Int, episode: Int) -> String { String(format: "S%02dE%02d", season, episode) }

    /// "S01E02 · Pilot"; just the code when the title is empty or repeats the series name;
    /// just the title when no numbers are known.
    static func railTitle(for episode: MediaItem) -> String {
        let title = episodeTitle(for: episode)
        guard let season = episode.seasonNumber, let number = episode.episodeNumber else {
            return title ?? episode.title
        }
        let code = code(season: season, episode: number)
        return title.map { "\(code) · \($0)" } ?? code
    }

    /// "2019  ·  52m", or nil when neither is known. Provider episodes carry the premiere year
    /// and runtime; no calendar air date is assumed.
    static func railMetadata(for episode: MediaItem) -> String? {
        var parts: [String] = []
        if let year = episode.year, year > 0 { parts.append(String(year)) }
        if let minutes = episode.runtimeMinutes, minutes > 0 { parts.append(HomeFeedMeta.runtime(minutes: minutes)) }
        return parts.isEmpty ? nil : parts.joined(separator: "  ·  ")
    }

    /// 0...1 resume fraction for the card's progress rail; nil for watched, unstarted or unknown.
    static func progress(for episode: MediaItem) -> Double? {
        guard !episode.isPlayed else { return nil }
        return DetailPresentationPolicy.progressFraction(episode)
    }

    /// "Season 1, Episode 2, Pilot, 52m, watched" for VoiceOver.
    static func accessibilityLabel(for episode: MediaItem, isUpNext: Bool) -> String {
        var parts: [String] = []
        if let season = episode.seasonNumber, let number = episode.episodeNumber {
            parts.append("\(season == 0 ? "Specials" : "Season \(season)"), Episode \(number)")
        }
        if let title = episodeTitle(for: episode) { parts.append(title) }
        if let minutes = episode.runtimeMinutes, minutes > 0 { parts.append("\(minutes) minutes") }
        if isUpNext { parts.append(progress(for: episode) != nil ? "continue here" : "up next") }
        if episode.isPlayed { parts.append("watched") }
        else if let fraction = progress(for: episode) { parts.append("\(Int((fraction * 100).rounded())) percent watched") }
        return parts.joined(separator: ", ")
    }

    /// Tag drawn over the page's current episode: "NOW VIEWING" when the viewer picked it in the rail
    /// (Silo's PhoneEpisodeRail), else "CONTINUE" when it is part-watched, else "UP NEXT".
    static func tag(for episode: MediaItem, primaryEpisodeID: String?, pickedByViewer: Bool = false) -> String? {
        guard let primaryEpisodeID, episode.id == primaryEpisodeID else { return nil }
        if pickedByViewer { return "NOW VIEWING" }
        return progress(for: episode) != nil ? "CONTINUE" : "UP NEXT"
    }

    private static func episodeTitle(for episode: MediaItem) -> String? {
        let title = episode.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        if let series = episode.seriesName?.trimmingCharacters(in: .whitespacesAndNewlines),
           series.caseInsensitiveCompare(title) == .orderedSame { return nil }
        return title
    }
}

/// Latest-choice-wins guard for season loads: a slow response for an earlier season must never
/// replace the episodes of the season the viewer chose last.
struct SeriesSeasonRequestGuard: Equatable {
    private(set) var latestSeasonID: String?

    mutating func begin(_ seasonID: String) { latestSeasonID = seasonID }
    mutating func cancel() { latestSeasonID = nil }
    func accepts(_ seasonID: String) -> Bool { latestSeasonID == seasonID }
}
