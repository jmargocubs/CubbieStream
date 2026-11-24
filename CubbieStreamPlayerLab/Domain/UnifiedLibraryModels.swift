import Foundation

/// Stable provider identity is deliberately independent of server display names and URLs.
struct UnifiedProviderID: Codable, Hashable, Sendable, Identifiable, CustomStringConvertible {
    let rawValue: String
    var id: String { rawValue }
    var description: String { rawValue }
    init(_ rawValue: String) { self.rawValue = rawValue.trimmingCharacters(in: .whitespacesAndNewlines) }
}

enum UnifiedMediaKind: String, Codable, CaseIterable, Sendable { case movie, series, episode }

struct UnifiedEpisodeIdentity: Codable, Hashable, Sendable {
    let parentSeriesID: String
    let seasonNumber: Int
    let episodeNumber: Int
    init?(parentSeriesID: String?, seasonNumber: Int?, episodeNumber: Int?) {
        guard let parentSeriesID, !parentSeriesID.isEmpty, let seasonNumber, seasonNumber >= 0,
              let episodeNumber, episodeNumber > 0 else { return nil }
        self.parentSeriesID = parentSeriesID; self.seasonNumber = seasonNumber; self.episodeNumber = episodeNumber
    }
}

struct UnifiedExternalIDs: Codable, Hashable, Sendable {
    var tmdb: String?; var tvdb: String?; var imdb: String?
    func identifiers(for kind: UnifiedMediaKind) -> [String] {
        [tmdb.map { "tmdb:\($0.lowercased())" }, tvdb.map { "tvdb:\($0.lowercased())" }, imdb.map { "imdb:\($0.lowercased())" }].compactMap { $0 }
            .map { "\(kind.rawValue):\($0)" }
    }
}

struct UnifiedPlaybackProgress: Codable, Hashable, Sendable {
    var positionSeconds: Double?
    var isPlayed: Bool?
}

/// A provider availability is never collapsed into the canonical item: provider item IDs and
/// progress stay exact and provider-owned.
struct UnifiedAvailability: Codable, Hashable, Sendable, Identifiable {
    var providerID: UnifiedProviderID
    var providerItemID: String
    var isPlayable: Bool
    var progress: UnifiedPlaybackProgress?
    var quality: UnifiedQuality?
    var compatibility: UnifiedCompatibility?
    var dataCost: UnifiedDataCost?
    var artwork: UnifiedArtworkReferences? = nil
    var id: String { "\(providerID.rawValue):\(providerItemID)" }
}

struct UnifiedArtworkReferences: Codable, Hashable, Sendable {
    var poster: URL?
    var backdrop: URL?
    var thumb: URL?
}

struct UnifiedQuality: Codable, Hashable, Sendable { var height: Int?; var bitrate: Int64? }
struct UnifiedCompatibility: Codable, Hashable, Sendable { var directPlay: Bool?; var codecs: [String]? }
struct UnifiedDataCost: Codable, Hashable, Sendable { var estimatedBytes: Int64? }

struct UnifiedLibraryItem: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var title: String
    var year: Int?
    var kind: UnifiedMediaKind
    var externalIDs: UnifiedExternalIDs
    var episode: UnifiedEpisodeIdentity?
    var availability: [UnifiedAvailability]
    /// Safe descriptive metadata. Provider artwork URLs are not persisted.
    var overview: String? = nil
    var genres: [String]? = nil
    var runtimeMinutes: Int? = nil
    var rating: Double? = nil
    var dateAdded: String? = nil
    var criticRating: Double? = nil
    var studios: [String]? = nil
    var normalizedTitle: String { UnifiedLibraryIdentity.normalize(title) }
}

struct UnifiedLibraryPage: Sendable {
    var items: [UnifiedLibraryItem]
    var totalCount: Int?
    var nextOffset: Int?
}

struct UnifiedLibraryQuery: Sendable {
    var kind: UnifiedMediaKind?
    var providerID: UnifiedProviderID?
    var searchText: String?
    var offset: Int
    var limit: Int
    init(kind: UnifiedMediaKind? = nil, providerID: UnifiedProviderID? = nil, searchText: String? = nil, offset: Int = 0, limit: Int = 40) {
        self.kind = kind; self.providerID = providerID; self.searchText = searchText
        self.offset = max(0, offset); self.limit = min(100, max(1, limit))
    }
}

enum UnifiedLibraryIdentity {
    static func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
    }

    static func stableID(kind: UnifiedMediaKind, externalIDs: UnifiedExternalIDs, title: String, year: Int?, episode: UnifiedEpisodeIdentity?, fallback: String) -> String {
        if kind == .episode, let episode {
            return "episode:\(episode.parentSeriesID):s\(episode.seasonNumber):e\(episode.episodeNumber)"
        }
        if let exact = externalIDs.identifiers(for: kind).sorted().first { return exact }
        let titleKey = normalize(title)
        if !titleKey.isEmpty, let year { return "\(kind.rawValue):title:\(titleKey):\(year)" }
        return "\(kind.rawValue):provider:\(fallback)"
    }

    /// Matches exact external IDs first, but refuses a transitive merge when any two records
    /// in the resulting cluster report conflicting IDs. Name matching is used only when every
    /// provider contributes exactly one non-conflicting candidate for that title/year/kind.
    static func reconcile(_ records: [UnifiedLibraryItem], matchTitleAndYear: Bool = true,
                          requireUnambiguousIDs: Bool = false) -> [UnifiedLibraryItem] {
        var parent = Array(records.indices)
        func root(_ i: Int) -> Int { var n = i; while parent[n] != n { n = parent[n] }; return n }
        var members = Dictionary(uniqueKeysWithValues: records.indices.map { ($0, [$0]) })
        func compatible(_ a: UnifiedLibraryItem, _ b: UnifiedLibraryItem) -> Bool {
            guard a.kind == b.kind else { return false }
            if a.kind == .episode { return a.episode != nil && a.episode == b.episode }
            func disagrees(_ lhs: String?, _ rhs: String?) -> Bool {
                guard let lhs, let rhs else { return false }
                return lhs.caseInsensitiveCompare(rhs) != .orderedSame
            }
            return !disagrees(a.externalIDs.tmdb, b.externalIDs.tmdb) &&
                   !disagrees(a.externalIDs.tvdb, b.externalIDs.tvdb) &&
                   !disagrees(a.externalIDs.imdb, b.externalIDs.imdb)
        }
        func joinSafely(_ a: Int, _ b: Int) {
            let ra = root(a), rb = root(b)
            guard ra != rb, let lhs = members[ra], let rhs = members[rb],
                  lhs.allSatisfy({ left in rhs.allSatisfy { right in compatible(records[left], records[right]) } }) else { return }
            parent[rb] = ra
            members[ra] = lhs + rhs
            members[rb] = nil
        }
        var exactBuckets: [String: [Int]] = [:]
        for (i, item) in records.enumerated() {
            if item.kind == .episode, let episode = item.episode {
                let key = "episode:\(episode.parentSeriesID):s\(episode.seasonNumber):e\(episode.episodeNumber)"
                exactBuckets[key, default: []].append(i)
            } else if item.kind != .episode {
                for key in item.externalIDs.identifiers(for: item.kind) { exactBuckets[key, default: []].append(i) }
            }
        }
        let buckets = requireUnambiguousIDs ? exactBuckets.keys.sorted().compactMap { exactBuckets[$0] } : Array(exactBuckets.values)
        for ids in buckets where ids.count > 1 {
            if requireUnambiguousIDs {
                // Do not use a shared ID to arbitrarily assign an incomplete record to
                // one of several editions that disagree on another external ID.
                let conflicting = [\UnifiedExternalIDs.tmdb, \.tvdb, \.imdb].contains { key in
                    Set(ids.compactMap { records[$0].externalIDs[keyPath: key]?.lowercased() }).count > 1
                }
                if conflicting { continue }
            }
            for i in ids.dropFirst() { joinSafely(ids[0], i) }
        }
        var titleBuckets: [String: [Int]] = [:]
        for (i, item) in records.enumerated() where matchTitleAndYear && item.kind != .episode && item.year != nil && !item.normalizedTitle.isEmpty {
            titleBuckets["\(item.kind.rawValue)|\(item.normalizedTitle)|\(item.year!)", default: []].append(i)
        }
        for ids in titleBuckets.values where ids.count > 1 {
            // Weak matching never crosses conflicting IDs or multiple candidates from one provider.
            guard Set(ids.map(root)).count == ids.count else { continue }
            let providers = ids.map { Set(records[$0].availability.map(\.providerID)) }
            let identifiers = ids.map { Set(records[$0].externalIDs.identifiers(for: records[$0].kind)) }
            let allUnique = ids.indices.allSatisfy { left in
                ids.indices.allSatisfy { right in
                    left == right || (providers[left].isDisjoint(with: providers[right]) &&
                                      identifiers[left].isDisjoint(with: identifiers[right]) &&
                                      compatible(records[ids[left]], records[ids[right]]))
                }
            }
            if allUnique {
                for candidate in ids.dropFirst() { joinSafely(ids[0], candidate) }
            }
        }
        var groups: [Int: [UnifiedLibraryItem]] = [:]
        for i in records.indices { groups[root(i), default: []].append(records[i]) }
        return groups.values.map { group in
            guard group.count > 1 else { return group[0] }
            var merged = group[0]
            merged.availability = Dictionary(group.flatMap(\.availability).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }).values.sorted { $0.id < $1.id }
            if merged.externalIDs.tmdb == nil { merged.externalIDs.tmdb = group.compactMap(\.externalIDs.tmdb).first }
            if merged.externalIDs.tvdb == nil { merged.externalIDs.tvdb = group.compactMap(\.externalIDs.tvdb).first }
            if merged.externalIDs.imdb == nil { merged.externalIDs.imdb = group.compactMap(\.externalIDs.imdb).first }
            if merged.overview == nil { merged.overview = group.compactMap(\.overview).first }
            if merged.genres?.isEmpty != false { merged.genres = group.compactMap(\.genres).first(where: { !$0.isEmpty }) }
            if merged.runtimeMinutes == nil { merged.runtimeMinutes = group.compactMap(\.runtimeMinutes).first }
            if merged.rating == nil { merged.rating = group.compactMap(\.rating).first }
            if merged.criticRating == nil { merged.criticRating = group.compactMap(\.criticRating).first }
            let studios = Set(group.flatMap { $0.studios ?? [] })
            if !studios.isEmpty { merged.studios = studios.sorted() }
            if merged.kind == .episode, let episode = merged.episode {
                merged.id = stableID(kind: .episode, externalIDs: merged.externalIDs, title: merged.title, year: merged.year, episode: episode, fallback: merged.id)
            } else {
                merged.id = group.flatMap { $0.externalIDs.identifiers(for: $0.kind) }.sorted().first ?? "\(merged.kind.rawValue):title:\(merged.normalizedTitle):\(merged.year ?? 0)"
            }
            return merged
        }.map { (key: $0.normalizedTitle, item: $0) }.sorted {
            ($0.key, $0.item.year ?? 0, $0.item.kind.rawValue, $0.item.id)
                < ($1.key, $1.item.year ?? 0, $1.item.kind.rawValue, $1.item.id)
        }.map(\.item)
    }
}
