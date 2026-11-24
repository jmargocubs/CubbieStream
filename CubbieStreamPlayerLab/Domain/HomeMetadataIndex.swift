import Foundation

/// Built off the main actor from active local catalog records; remote candidates never
/// create availability. Inferred IDs only annotate the Home projection, not playback identity.
struct HomeMetadataIndex: Sendable {
    private var ids: [String: [UnifiedLibraryItem]] = [:]
    private enum TitleEntry: Sendable { case unique(UnifiedLibraryItem), ambiguous }
    private var titles: [String: TitleEntry] = [:]
    struct Counts: Sendable {
        var total = 0
        var tmdb = 0
        var imdb = 0
    }
    private(set) var countsBySource: [String: Counts] = [:]
    let count: Int
    private(set) var eligibleCount = 0
    var uniqueIDCount: Int { ids.count }
    let recentVerified: [UnifiedLibraryItem]

    init(_ items: [UnifiedLibraryItem]) throws {
        count = items.count
        var recent: [UnifiedLibraryItem] = []
        for (offset, item) in items.enumerated() {
            if offset.isMultiple(of: 256) { try Task.checkCancellation() }
            let id = item.externalIDs.tmdb.flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil }
            if let provider = item.availability.first?.providerID.rawValue {
                let family = provider.hasPrefix("silo-native:") ? "native-silo" :
                    provider.hasPrefix("xtream:") ? "xtream" : "media-server"
                countsBySource[family, default: .init()].total += 1
                if id != nil { countsBySource[family, default: .init()].tmdb += 1 }
                if item.externalIDs.imdb != nil { countsBySource[family, default: .init()].imdb += 1 }
            }
            guard !item.availability.isEmpty, item.kind == .series ||
                (item.kind == .movie && item.availability.contains(where: \.isPlayable)) else { continue }
            let kind: TrendingKind = item.kind == .movie ? .movie : .tv
            if let key = Self.titleKey(kind, item.title, item.year) {
                titles[key] = titles[key] == nil ? .unique(item) : .ambiguous
            }
            if let id {
                eligibleCount += 1
                ids[Self.idKey(kind, id), default: []].append(item)
                recent.append(item)
            }
        }
        let conflicts = Set(ids.compactMap { key, values in
            [\UnifiedExternalIDs.imdb, \.tvdb].contains { field in
                Set(values.compactMap { $0.externalIDs[keyPath: field]?.lowercased() }).count > 1
            } ? key : nil
        })
        for key in conflicts { ids[key] = [] }
        recentVerified = Array(recent.filter { item in
            guard let id = item.externalIDs.tmdb.flatMap(Int.init) else { return false }
            return !conflicts.contains(Self.idKey(item.kind == .movie ? .movie : .tv, id))
        }.sorted { ($0.dateAdded ?? "", $0.id) > ($1.dateAdded ?? "", $1.id) }.prefix(32))
    }

    func matches(_ candidates: [TrendingTitle], corroborating: [TrendingTitle] = []) -> [UnifiedLibraryItem] {
        var candidateIDs: [String: Set<Int>] = [:]
        for candidate in candidates + corroborating {
            if let key = Self.titleKey(candidate.kind, candidate.title, candidate.year) {
                candidateIDs[key, default: []].insert(candidate.tmdbID)
            }
        }
        return candidates.flatMap { candidate -> [UnifiedLibraryItem] in
            guard candidate.tmdbID > 0 else { return [] }
            if let exact = ids[Self.idKey(candidate.kind, candidate.tmdbID)] { return exact }
            guard let key = Self.titleKey(candidate.kind, candidate.title, candidate.year),
                  candidateIDs[key]?.count == 1, case .unique(var item)? = titles[key],
                  item.externalIDs.identifiers(for: item.kind).isEmpty else { return [] }
            item.externalIDs.tmdb = String(candidate.tmdbID)
            return [item]
        }
    }

    /// Paged service feeds must not infer an identity using uniqueness in just one
    /// remote page. Exact IDs are looked up in constant time; conflicts stay excluded.
    func serviceMatches(_ ids: [Int], kind: TrendingKind) -> [UnifiedLibraryItem] {
        UniversalHomeSignals.shelf(ids.flatMap { self.ids[Self.idKey(kind, $0)] ?? [] }, limit: .max)
    }

    /// Keep rank within each medium while giving movies and shows a share of the request cap.
    static func streamingVerificationOrder(_ items: [UnifiedLibraryItem]) -> [UnifiedLibraryItem] {
        var seen = Set<String>()
        let unique = items.filter { item in
            guard item.kind != .episode, let id = item.externalIDs.tmdb.flatMap(Int.init), id > 0 else { return false }
            return seen.insert("\(item.kind.rawValue):\(id)").inserted
        }
        let movies = unique.filter { $0.kind == .movie }.prefix(32)
        let shows = unique.filter { $0.kind == .series }.prefix(32)
        return Array((0..<max(movies.count, shows.count)).lazy.flatMap { index in
            [movies.indices.contains(index) ? movies[index] : nil,
             shows.indices.contains(index) ? shows[index] : nil].compactMap { $0 }
        }.prefix(32))
    }

    private static func idKey(_ kind: TrendingKind, _ id: Int) -> String { "\(kind.rawValue):\(id)" }

    private static func titleKey(_ kind: TrendingKind, _ title: String, _ year: Int?) -> String? {
        guard let year, (1888...2200).contains(year) else { return nil }
        // Xtream catalogs commonly duplicate their explicit release year as a title suffix.
        let suffix = " (\(year))"
        let name = title.hasSuffix(suffix) ? String(title.dropLast(suffix.count)) : title
        let normalized = name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                                       locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
        return normalized.isEmpty ? nil : "\(kind.rawValue):\(year):\(normalized)"
    }
}
