import Foundation

/// Which weekly Simkl "Most Watched" list a row shows.
enum SimklKind: String, Codable, Equatable {
    case movie
    case tv

    /// Public CDN file; Simkl documents these as no-auth and free to read.
    var feedURL: URL {
        URL(string: "https://data.simkl.in/discover/trending/\(self == .movie ? "movies" : "tv")/week_100.json")!
    }

    /// The Jellyfin item type that corresponds to this list.
    var libraryItemType: String { self == .movie ? "Movie" : "Series" }

    /// Simkl's attribution rule: the title must include "Simkl" with "Most Watched".
    var heading: String { self == .movie ? "Top 10 Most Watched Movies on Simkl" : "Top 10 Most Watched TV Shows on Simkl" }
}

struct SimklRankedTitle: Codable, Equatable, Identifiable {
    let kind: SimklKind
    /// 1-based position in Simkl's own order after invalid entries are dropped.
    let rank: Int
    let simklID: Int
    let title: String
    let year: Int?
    let imdb: String?
    let tmdb: String?
    let tvdb: String?
    let posterPath: String?

    var id: Int { simklID }

    /// `Provider.Id` pairs for Jellyfin's `AnyProviderIdEquals`.
    var providerQuery: [String] {
        [imdb.map { "Imdb.\($0)" }, tmdb.map { "Tmdb.\($0)" }, tvdb.map { "Tvdb.\($0)" }].compactMap { $0 }
    }
}

enum SimklTrendingParser {
    static let topCount = 10

    private struct Failable<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
    }

    /// A string that may arrive as a JSON string or number.
    private struct Flexible: Decodable {
        let text: String?
        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let string = try? container.decode(String.self) { text = string }
            else if let int = try? container.decode(Int.self) { text = String(int) }
            else { text = nil }
        }
    }

    private struct Entry: Decodable {
        struct IDs: Decodable {
            let simkl_id: Int?
            let imdb: Flexible?
            let tmdb: Flexible?
            let tvdb: Flexible?
        }
        let title: String?
        let poster: String?
        let release_date: String?
        let ids: IDs?
    }

    /// Keeps Simkl's order, drops entries without a title or Simkl ID, removes
    /// duplicate IDs, and returns the first ten that remain.
    static func parse(_ data: Data, kind: SimklKind, limit: Int = topCount) -> [SimklRankedTitle] {
        guard let entries = try? JSONDecoder().decode([Failable<Entry>].self, from: data) else { return [] }
        var seen = Set<Int>()
        var ranked: [SimklRankedTitle] = []
        for case let entry? in entries.map(\.value) {
            guard ranked.count < limit,
                  let title = entry.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty,
                  let simklID = entry.ids?.simkl_id, simklID > 0,
                  seen.insert(simklID).inserted else { continue }
            ranked.append(SimklRankedTitle(
                kind: kind, rank: ranked.count + 1, simklID: simklID, title: title,
                year: year(from: entry.release_date),
                imdb: clean(entry.ids?.imdb?.text), tmdb: clean(entry.ids?.tmdb?.text),
                tvdb: clean(entry.ids?.tvdb?.text), posterPath: clean(entry.poster)))
        }
        return ranked
    }

    private static func clean(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    /// Simkl dates look like "10/14/2026"; the year is the last four digits.
    private static func year(from date: String?) -> Int? {
        guard let date, date.count >= 4 else { return nil }
        return Int(date.suffix(4))
    }
}

/// A Simkl title counts as a library match only on a shared external ID.
/// Titles and years are never compared, so a remake cannot match an original.
enum SimklMatcher {
    static func isMatch(_ entry: SimklRankedTitle, providerIDs: [String: String]) -> Bool {
        let ids = Dictionary(uniqueKeysWithValues: providerIDs.map { ($0.key.lowercased(), $0.value.lowercased()) })
        func same(_ key: String, _ wanted: String?) -> Bool {
            guard let wanted = wanted?.lowercased(), !wanted.isEmpty else { return false }
            return ids[key] == wanted
        }
        return same("imdb", entry.imdb) || same("tmdb", entry.tmdb) || same("tvdb", entry.tvdb)
    }
}

enum SimklImage {
    /// Simkl image paths are proxied through wsrv.nl; `_m` is 340 px wide.
    static func posterURL(path: String?) -> URL? {
        guard let path, !path.isEmpty else { return nil }
        return URL(string: "https://wsrv.nl/?url=https://simkl.in/posters/\(path)_m.webp&q=90")
    }
}

/// Ranking cache freshness: about a day, since Simkl regenerates the weekly file daily.
enum SimklRankingCachePolicy {
    static let lifetime: TimeInterval = 24 * 60 * 60

    static func isFresh(savedAt: Date, now: Date = Date()) -> Bool {
        let age = now.timeIntervalSince(savedAt)
        return age >= 0 && age < lifetime
    }
}
