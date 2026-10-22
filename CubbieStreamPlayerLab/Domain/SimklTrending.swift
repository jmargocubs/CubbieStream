import Foundation

/// Which weekly Simkl "Most Watched" list a row shows.
enum SimklKind: String, Codable, Equatable {
    case movie
    case tv

    /// Public CDN file; Simkl documents these as no-auth and free to read.
    var feedURL: URL {
        URL(string: "https://data.simkl.in/discover/trending/\(self == .movie ? "movies" : "tv")/week_100.json")!
    }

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

/// External IDs of every item of one library type, built from the server's own
/// `ProviderIds`. A Simkl title matches only on a shared external ID, tried in
/// the order IMDb, TMDB, TVDB. Titles and years are never compared, so a remake
/// cannot match an original, and an item without IDs is never matched.
struct LibraryProviderIndex {
    private var imdb: [String: String] = [:]
    private var tmdb: [String: String] = [:]
    private var tvdb: [String: String] = [:]
    /// Every item that carries a TMDB ID, in catalog order, so a shared ID is detectable.
    private var tmdbItems: [String: [String]] = [:]
    private var tmdbByItem: [String: Set<Int>] = [:]
    private(set) var itemCount = 0
    private(set) var withIMDb = 0
    private(set) var withTMDb = 0
    private(set) var withTVDb = 0

    /// First item wins when two share an ID, so results are stable.
    mutating func add(itemID: String, providerIDs: [String: String]?) {
        itemCount += 1
        let ids = Dictionary((providerIDs ?? [:]).map { ($0.key.lowercased(), $0.value.trimmingCharacters(in: .whitespaces).lowercased()) },
                             uniquingKeysWith: { first, _ in first })
        if let value = ids["imdb"], !value.isEmpty { withIMDb += 1; if imdb[value] == nil { imdb[value] = itemID } }
        if let value = ids["tmdb"], !value.isEmpty {
            withTMDb += 1
            if tmdb[value] == nil { tmdb[value] = itemID }
            if tmdbItems[value]?.contains(itemID) != true { tmdbItems[value, default: []].append(itemID) }
            if let number = Int(value), number > 0 { tmdbByItem[itemID, default: []].insert(number) }
        }
        if let value = ids["tvdb"], !value.isEmpty { withTVDb += 1; if tvdb[value] == nil { tvdb[value] = itemID } }
    }

    enum Via: String { case imdb, tmdb, tvdb }

    /// All library items sharing this exact TMDB ID. The caller decides what more than one means.
    func tmdbItemIDs(_ id: Int) -> [String] { tmdbItems[String(id)] ?? [] }
    func tmdbIDs(itemID: String) -> [Int] { Array(tmdbByItem[itemID] ?? []).sorted() }

    func match(_ entry: SimklRankedTitle) -> (itemID: String, via: Via)? {
        func lookup(_ value: String?, _ table: [String: String], _ via: Via) -> (String, Via)? {
            guard let value = value?.lowercased(), !value.isEmpty, let id = table[value] else { return nil }
            return (id, via)
        }
        if let hit = lookup(entry.imdb, imdb, .imdb) ?? lookup(entry.tmdb, tmdb, .tmdb) ?? lookup(entry.tvdb, tvdb, .tvdb) {
            return (hit.0, hit.1)
        }
        return nil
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
