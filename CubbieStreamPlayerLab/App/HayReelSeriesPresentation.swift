import Foundation

// HayReel series detail: season order/labels, episode rail captions, request guard.

enum SeriesSeasonPresentation {
    /// Numbered seasons ascending, Specials last, duplicates dropped, unnumbered trail.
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

    static func label(for season: MediaItem) -> String {
        if let number = season.seasonNumber { return number == 0 ? "Specials" : "Season \(number)" }
        let title = season.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? "Season" : title
    }

    static func episodesTitle(for season: MediaItem?) -> String {
        guard let season else { return "Episodes" }
        let label = label(for: season)
        return season.seasonNumber == 0 ? label : "\(label) Episodes"
    }

    static func countText(_ count: Int?) -> String? {
        guard let count, count > 0 else { return nil }
        return "\(count) episode\(count == 1 ? "" : "s")"
    }

    static func seasonCountText(_ seasons: [MediaItem]) -> String? {
        let count = ordered(seasons).filter { ($0.seasonNumber ?? 0) > 0 }.count
        guard count > 0 else { return nil }
        return "\(count) Season\(count == 1 ? "" : "s")"
    }

    static func initialSeason(in seasons: [MediaItem], preferredNumber: Int?) -> MediaItem? {
        let ordered = ordered(seasons)
        if let preferredNumber, let match = ordered.first(where: { $0.seasonNumber == preferredNumber }) {
            return match
        }
        return ordered.first
    }
}

enum SeriesEpisodeCaption {
    static func code(season: Int, episode: Int) -> String { String(format: "S%02dE%02d", season, episode) }

    static func railTitle(for episode: MediaItem) -> String {
        let title = episodeTitle(for: episode)
        guard let season = episode.seasonNumber, let number = episode.episodeNumber else {
            return title ?? episode.title
        }
        let code = code(season: season, episode: number)
        return title.map { "\(code) · \($0)" } ?? code
    }

    static func railMetadata(for episode: MediaItem) -> String? {
        var parts: [String] = []
        if let year = episode.year, year > 0 { parts.append(String(year)) }
        if let minutes = episode.runtimeMinutes, minutes > 0 { parts.append(HomeFeedMeta.runtime(minutes: minutes)) }
        return parts.isEmpty ? nil : parts.joined(separator: "  ·  ")
    }

    static func progress(for episode: MediaItem) -> Double? {
        guard !episode.isPlayed else { return nil }
        return DetailPresentationPolicy.progressFraction(episode)
    }

    static func accessibilityLabel(for episode: MediaItem, isUpNext: Bool) -> String {
        var parts: [String] = []
        if let season = episode.seasonNumber, let number = episode.episodeNumber {
            parts.append("\(season == 0 ? "Specials" : "Season \(season)"), Episode \(number)")
        }
        if let title = episodeTitle(for: episode) { parts.append(title) }
        if let minutes = episode.runtimeMinutes, minutes > 0 { parts.append("\(minutes) minutes") }
        if isUpNext { parts.append(progress(for: episode) != nil ? "continue here" : "up next") }
        if episode.isPlayed { parts.append("watched") }
        else if let fraction = progress(for: episode) {
            parts.append("\(Int((fraction * 100).rounded())) percent watched")
        }
        return parts.joined(separator: ", ")
    }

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

struct SeriesSeasonRequestGuard: Equatable {
    private(set) var latestSeasonID: String?

    mutating func begin(_ seasonID: String) { latestSeasonID = seasonID }
    mutating func cancel() { latestSeasonID = nil }
    func accepts(_ seasonID: String) -> Bool { latestSeasonID == seasonID }
}
