import Foundation

enum SeriesLibraryPolicy {
    static func discovery(_ records: [UnifiedLibraryItem], limit: Int = 16) -> MoviesDiscovery {
        let genres = Dictionary(grouping: records.flatMap { item in
            Set(item.genres ?? []).sorted().map { (label: $0, item: item) }
        }, by: { UnifiedLibraryIdentity.normalize($0.label) })
        let studios = Dictionary(grouping: records.flatMap { item in
            Set(item.studios ?? []).sorted().map { (label: $0, item: item) }
        }, by: { UnifiedLibraryIdentity.normalize($0.label) })
        let ranked: [(String, MoviesBrowseQuery)] = [
            ("Recently Added", .init(sort: .dateAdded, shelf: .added)),
            ("Top Rated Shows", .init(sort: .rating, shelf: .rated)),
            ("Critically Acclaimed", .init(shelf: .critics))
        ]
        var shelves = ranked.compactMap { title, query -> MoviesShelf? in
            let items = Array(query.results(records).items.prefix(limit))
            return items.isEmpty ? nil : MoviesShelf(title: title, query: query, items: items)
        }
        for (groups, studio) in [(genres, false), (studios, true)] {
            for key in groups.keys.filter({ !$0.isEmpty }).sorted().prefix(studio ? 6 : 16) {
                guard let entries = groups[key], let title = entries.first?.label else { continue }
                var seen = Set<String>()
                var items: [UnifiedLibraryItem] = []
                for entry in entries where items.count < limit {
                    if seen.insert(entry.item.id).inserted { items.append(entry.item) }
                }
                guard !items.isEmpty else { continue }
                shelves.append(MoviesShelf(title: title, query: .init(shelf: studio ? .studio(key) : .genres([key])),
                                           items: items))
            }
        }
        return MoviesDiscovery(totalCount: records.count, shelves: shelves)
    }

    /// Numbering is a partition, not proof of identity. Within a slot require
    /// nonconflicting external episode IDs. Otherwise keep provider editions separate.
    static func episodes(_ records: [UnifiedLibraryItem]) -> [UnifiedLibraryItem] {
        let slots = Dictionary(grouping: records.filter { $0.kind == .episode && $0.episode != nil }, by: \.episode)
        return slots.flatMap { identity, records -> [UnifiedLibraryItem] in
            guard let identity else { return [] }
            let unique = Dictionary(records.compactMap { item in item.availability.first.map { ($0.id, item) } },
                                    uniquingKeysWith: { first, _ in first })
            // Reuse the exact-ID reconciler without its legacy number-only episode path.
            let safe = unique.sorted { $0.key < $1.key }.map { pair -> UnifiedLibraryItem in
                var record = pair.value
                record.kind = .series
                record.id = pair.key
                return record
            }
            return UnifiedLibraryIdentity.reconcile(safe, matchTitleAndYear: false, requireUnambiguousIDs: true)
                .compactMap { record in
                    var record = record
                    guard let source = record.availability.first else { return nil }
                    record.kind = .episode
                    record.id = "episode:\(identity.parentSeriesID):s\(identity.seasonNumber):e\(identity.episodeNumber)|\(source.id)"
                    return record
                }
        }.sorted {
            ($0.episode?.seasonNumber ?? 0, $0.episode?.episodeNumber ?? 0, $0.id)
                < ($1.episode?.seasonNumber ?? 0, $1.episode?.episodeNumber ?? 0, $1.id)
        }
    }
}
