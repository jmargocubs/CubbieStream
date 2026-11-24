import Foundation

struct MoviesBrowsePage: Sendable {
    let items: [UnifiedLibraryItem]
    let genres: [String]
    let nextOffset: Int?
}

/// Catalog-wide controls, independent of the provider or its native pagination.
struct MoviesBrowseQuery: Hashable, Sendable {
    var providerID: UnifiedProviderID?
    var search = ""
    var genre: String?
    var watch: LibraryWatchFilter = .all
    var sort: LibrarySort = .title
    var collectionMembers: Set<String>?
    var tmdbIDs: Set<String>?

    static func reconcile(_ movies: [UnifiedLibraryItem]) -> [UnifiedLibraryItem] {
        let dates = Dictionary(movies.flatMap { movie in
            movie.dateAdded.map { date in movie.availability.map { ($0.id, date) } } ?? []
        }, uniquingKeysWith: max)
        let merged = UnifiedLibraryIdentity.reconcile(movies)
        // Conflicting records may share one external ID without being safe to merge. Keep
        // both routable and give them distinct display identities within the Movies catalog.
        let groups = Dictionary(grouping: merged, by: \.id)
        return merged.map { item in
            var item = item
            item.dateAdded = item.availability.compactMap { dates[$0.id] }.max()
            if (groups[item.id]?.count ?? 0) > 1, let source = item.availability.first {
                item.id += "|\(source.id)"
            }
            return item
        }.sorted {
            ($0.normalizedTitle, $0.year ?? 0, $0.id) < ($1.normalizedTitle, $1.year ?? 0, $1.id)
        }
    }

    func page(_ records: [UnifiedLibraryItem], offset: Int, limit: Int) -> MoviesBrowsePage {
        let scoped = records.filter { item in
            (providerID.map { provider in item.availability.contains { $0.providerID == provider } } ?? true)
                && (collectionMembers.map { members in item.availability.contains { members.contains($0.id) } } ?? true)
        }
        let genres = Set(scoped.flatMap { $0.genres ?? [] }).sorted()
        let needle = UnifiedLibraryIdentity.normalize(search)
        let filtered = scoped.filter { item in
            let played = item.availability.contains {
                (providerID == nil || $0.providerID == providerID) && $0.progress?.isPlayed == true
            }
            return (needle.isEmpty || item.normalizedTitle.contains(needle))
                && (tmdbIDs.map { ids in item.externalIDs.tmdb.map(ids.contains) == true } ?? true)
                && (genre.map { item.genres?.contains($0) == true } ?? true)
                && (watch == .all || (watch == .watched) == played)
        }
        let ordered: [UnifiedLibraryItem]
        switch sort {
        case .title: ordered = filtered
        case .dateAdded: ordered = filtered.sorted { ($0.dateAdded ?? "") > ($1.dateAdded ?? "") }
        case .releaseDate: ordered = filtered.sorted { ($0.year ?? 0) > ($1.year ?? 0) }
        case .rating: ordered = filtered.sorted { ($0.rating ?? -.infinity) > ($1.rating ?? -.infinity) }
        }
        let start = min(ordered.count, max(0, offset))
        let end = start + min(ordered.count - start, max(1, limit))
        return MoviesBrowsePage(items: Array(ordered[start..<end]), genres: genres,
                                nextOffset: end < ordered.count ? end : nil)
    }
}

enum MoviePlaybackIntent: String, CaseIterable, Identifiable {
    case resume = "Resume", startOver = "Start from Beginning", play = "Play"
    var id: Self { self }

    static func position(for availability: UnifiedAvailability) -> Double {
        guard let progress = availability.progress, progress.isPlayed != true,
              let position = progress.positionSeconds, position.isFinite, position > 0 else { return 0 }
        return position
    }

    func availability(_ source: UnifiedAvailability) -> UnifiedAvailability {
        var copy = source
        copy.progress?.positionSeconds = self == .startOver ? 0 : Self.position(for: source)
        return copy
    }
}
