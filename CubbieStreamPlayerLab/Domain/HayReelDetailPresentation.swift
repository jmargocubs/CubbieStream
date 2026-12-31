import Foundation

// HayReel detail presentation: hero facts, play labels, credits, and episode selection.

enum HayReelHeroFactToken: Hashable {
    case text(String)
    case chip(String)
}

struct HayReelDetailFact: Hashable {
    let label: String
    let value: String
}

struct HayReelCreditNames: Equatable {
    var directors: [String] = []
    var writers: [String] = []
    var creators: [String] = []
    var cast: [String] = []

    static let empty = HayReelCreditNames()
}

enum HayReelDetailPresentation {
    static func runtime(minutes: Int?) -> String? {
        guard let minutes, minutes > 0 else { return nil }
        let hours = minutes / 60, rest = minutes % 60
        return hours > 0 ? "\(hours)h \(rest)m" : "\(rest)m"
    }

    static func factsLine(for item: MediaItem, seasonCount: Int? = nil) -> [HayReelHeroFactToken] {
        var tokens: [HayReelHeroFactToken] = []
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

    static func metadataTokens(facts: [HayReelHeroFactToken], source: [String]) -> [String] {
        var values = facts.compactMap { token -> String? in
            if case .text(let value) = token { return value }
            return nil
        }
        values.append(contentsOf: source.filter { !values.contains($0) })
        return values
    }

    static func eyebrow(for item: MediaItem) -> String? {
        guard item.kind == .episode,
              let series = item.seriesName?.trimmingCharacters(in: .whitespaces), !series.isEmpty else { return nil }
        return series
    }

    static func creditText(for kind: MediaKind, credits: HayReelCreditNames) -> String? {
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

    static func itemPlayLabel(isResuming: Bool) -> String { isResuming ? "Resume" : "Play" }

    static func episodePlayLabel(_ episode: MediaItem, isResuming: Bool) -> String {
        let verb = itemPlayLabel(isResuming: isResuming)
        guard let season = episode.seasonNumber, season >= 0,
              let number = episode.episodeNumber, number > 0 else { return verb }
        return "\(verb) S\(season)·E\(number)"
    }

    static func detailFacts(for item: MediaItem, credits: HayReelCreditNames, seasonCount: Int? = nil) -> [HayReelDetailFact] {
        var facts: [HayReelDetailFact] = []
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

enum HayReelEpisodeSelection {
    static func current(selectedID: String?, loadedEpisodes: [MediaItem], policyEpisode: MediaItem?) -> MediaItem? {
        if let selectedID, let picked = loadedEpisodes.first(where: { $0.id == selectedID && $0.kind == .episode }) {
            return picked
        }
        return policyEpisode
    }
}

typealias SiloHeroFactToken = HayReelHeroFactToken
typealias SiloDetailFact = HayReelDetailFact
typealias SiloCreditNames = HayReelCreditNames
typealias SiloDetailPresentation = HayReelDetailPresentation
typealias SiloEpisodeSelection = HayReelEpisodeSelection
