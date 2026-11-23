import Foundation

// Adapted from Silo (AGPL-3.0-or-later), Copyright (C) 2026 Silo Media L.L.C. and contributors.
// Donor: jmargocubs/Kyro @ ae62d49f8ecb7d4cd4f8ba7a76d98e15b46bf0ca
//   iosApp/iosApp/Screens/Detail/Phone/PhoneHeroMetadata.swift   (facts line, source tokens, eyebrow,
//                                                               credit text, splitTitle)
//   iosApp/iosApp/Screens/Detail/DetailPlayLabel.swift           ("Play"/"Resume", "Resume S1·E2")
//   iosApp/iosApp/Screens/Detail/Phone/PhoneDetailFactsSection.swift (DetailFacts: Director, Writer, …)
//   iosApp/iosApp/Components/MediaTextFormatting.swift           (runtime "2h 15m" / "45m")
// Modified for Kyro X (2026-11-23): re-expressed over the provider-neutral `MediaItem` plus optional
// TMDB credits (names only). Fields Kyro X providers do not supply (content rating, studios,
// networks, air dates, file versions/quality chips) are omitted rather than faked; each provider
// shows only what it has. Foundation-only for the host test harness.

/// One token of the hero facts row. `.text` tokens are joined with a middle dot; `.chip` is an
/// outlined uppercase pill.
enum SiloHeroFactToken: Hashable {
    case text(String)
    case chip(String)
}

/// One "Details" row: label beside value.
struct SiloDetailFact: Hashable {
    let label: String
    let value: String
}

/// Credit names for the hero credit line and the Details list (TMDB or provider people).
struct SiloCreditNames: Equatable {
    var directors: [String] = []
    var writers: [String] = []
    var creators: [String] = []
    var cast: [String] = []

    static let empty = SiloCreditNames()
}

enum SiloDetailPresentation {
    /// "45m", "1h 0m", "2h 15m"; nil for missing or non-positive values.
    static func runtime(minutes: Int?) -> String? {
        guard let minutes, minutes > 0 else { return nil }
        let hours = minutes / 60, rest = minutes % 60
        return hours > 0 ? "\(hours)h \(rest)m" : "\(rest)m"
    }

    /// Year · runtime for a movie or episode; year · "N Seasons" for a series (the count stays off
    /// the line until seasons load). A community rating, when the provider has one, is appended.
    static func factsLine(for item: MediaItem, seasonCount: Int? = nil) -> [SiloHeroFactToken] {
        var tokens: [SiloHeroFactToken] = []
        if let year = item.year, year > 0 { tokens.append(.text(String(year))) }
        switch item.kind {
        case .series:
            if let seasonCount, seasonCount > 0 {
                tokens.append(.text("\(seasonCount) Season\(seasonCount == 1 ? "" : "s")"))
            }
        default:
            if let runtime = runtime(minutes: item.runtimeMinutes) { tokens.append(.text(runtime)) }
        }
        if let rating = item.rating, rating > 0 {
            tokens.append(.text("★ " + String(format: "%.1f", rating)))
        }
        return tokens
    }

    /// Genre (and, for an episode, its season/episode) tokens shown after the facts.
    static func sourceTokens(for item: MediaItem) -> [String] {
        let genres = item.genres.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if item.kind == .episode {
            var tokens: [String] = []
            if let label = episodeNumberLabel(season: item.seasonNumber, episode: item.episodeNumber) {
                tokens.append(label)
            }
            if let first = genres.first { tokens.append(first) }
            return tokens
        }
        return genres.isEmpty ? [] : [genres.prefix(2).joined(separator: ", ")]
    }

    /// All text tokens in display order, de-duplicated.
    static func metadataTokens(facts: [SiloHeroFactToken], source: [String]) -> [String] {
        var values = facts.compactMap { token -> String? in
            if case .text(let value) = token { return value }
            return nil
        }
        values.append(contentsOf: source.filter { !values.contains($0) })
        return values
    }

    /// Small caps line above the title: an episode's series name.
    static func eyebrow(for item: MediaItem) -> String? {
        guard item.kind == .episode,
              let series = item.seriesName?.trimmingCharacters(in: .whitespaces), !series.isEmpty else { return nil }
        return series
    }

    /// "Directed by …" for a movie, "Starring …" for a series, nothing for an episode.
    static func creditText(for kind: MediaKind, credits: SiloCreditNames) -> String? {
        switch kind {
        case .movie:
            guard !credits.directors.isEmpty else { return nil }
            return "Directed by " + credits.directors.prefix(2).joined(separator: ", ")
        case .series:
            guard !credits.cast.isEmpty else { return nil }
            return "Starring " + credits.cast.prefix(3).joined(separator: ", ")
        default:
            return nil
        }
    }

    /// Splits "Monarch: Legacy of Monsters" into a heavy primary line and a lighter subtitle.
    static func splitTitle(_ raw: String) -> (primary: String, subtitle: String?) {
        for separator in [": ", " — ", " – ", " - "] {
            if let range = raw.range(of: separator) {
                let head = String(raw[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                let tail = String(raw[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                if !head.isEmpty, !tail.isEmpty { return (head, tail) }
            }
        }
        return (raw, nil)
    }

    /// "Play" / "Resume" for a movie or a single episode's own page.
    static func itemPlayLabel(isResuming: Bool) -> String { isResuming ? "Resume" : "Play" }

    /// "Resume S1·E2" / "Play S1·E2" for a series page's chosen episode; just the verb when the
    /// episode carries no numbers.
    static func episodePlayLabel(_ episode: MediaItem, isResuming: Bool) -> String {
        let verb = itemPlayLabel(isResuming: isResuming)
        guard let season = episode.seasonNumber, season >= 0,
              let number = episode.episodeNumber, number > 0 else { return verb }
        return "\(verb) S\(season)·E\(number)"
    }

    /// The "Details" list, in Silo's order, using only data the provider or TMDB supplied.
    static func detailFacts(for item: MediaItem, credits: SiloCreditNames, seasonCount: Int? = nil) -> [SiloDetailFact] {
        var facts: [SiloDetailFact] = []
        func names(_ list: [String]) -> String? {
            var seen = Set<String>()
            let unique = list.filter { !$0.isEmpty && seen.insert($0).inserted }
            guard !unique.isEmpty else { return nil }
            let joined = unique.prefix(3).joined(separator: ", ")
            return unique.count > 3 ? joined + ", …" : joined
        }
        if let value = names(credits.creators) { facts.append(.init(label: "Created by", value: value)) }
        if let value = names(credits.directors) { facts.append(.init(label: "Director", value: value)) }
        if let value = names(credits.writers) { facts.append(.init(label: "Written by", value: value)) }
        let genres = item.genres.filter { !$0.isEmpty }
        if !genres.isEmpty { facts.append(.init(label: "Genres", value: genres.prefix(4).joined(separator: ", "))) }
        if let year = item.year, year > 0 {
            facts.append(.init(label: item.kind == .series ? "First Aired" : "Released", value: String(year)))
        }
        if item.kind == .series, let seasonCount, seasonCount > 0 {
            facts.append(.init(label: "Seasons", value: String(seasonCount)))
        } else if let runtime = runtime(minutes: item.runtimeMinutes) {
            facts.append(.init(label: "Runtime", value: runtime))
        }
        if let rating = item.rating, rating > 0 {
            facts.append(.init(label: "Rating", value: String(format: "%.1f / 10", rating)))
        }
        return facts
    }

    /// "Season 1 · Episode 2", "Specials · Episode 3", or the part that is known.
    static func episodeNumberLabel(season: Int?, episode: Int?) -> String? {
        let seasonPart = season.map { $0 == 0 ? "Specials" : "Season \($0)" }
        let episodePart = episode.flatMap { $0 > 0 ? "Episode \($0)" : nil }
        switch (seasonPart, episodePart) {
        case let (.some(s), .some(e)): return "\(s) \u{00B7} \(e)"
        case let (.some(s), .none): return s
        case let (.none, .some(e)): return e
        case (.none, .none): return nil
        }
    }
}

/// The series page's chosen episode. Silo's episode rail lets the viewer pick an episode
/// ("NOW VIEWING") and the primary Play button then plays that one. Kyro X keeps its verified
/// Next Up policy as the default and only honours a pick that is in the loaded episode list.
enum SiloEpisodeSelection {
    static func current(selectedID: String?, loadedEpisodes: [MediaItem], policyEpisode: MediaItem?) -> MediaItem? {
        if let selectedID, let picked = loadedEpisodes.first(where: { $0.id == selectedID && $0.kind == .episode }) {
            return picked
        }
        return policyEpisode
    }
}
