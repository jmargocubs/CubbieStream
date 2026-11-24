import Foundation

struct MoviesBrowsePage: Sendable {
    let items: [UnifiedLibraryItem]
    let genres: [String]
    let nextOffset: Int?
}

enum MoviesMode: String, CaseIterable, Identifiable {
    case recommended = "Recommended", browse = "Browse", collections = "Collections"
    static let initial: Self = .recommended
    var id: Self { self }
}

struct MoviesShelf: Identifiable, Sendable {
    let title: String
    let query: MoviesBrowseQuery
    let items: [UnifiedLibraryItem]
    var id: MoviesBrowseQuery { query }
}

struct MoviesDiscovery: Sendable {
    let totalCount: Int
    let shelves: [MoviesShelf]
}

/// Catalog-wide controls, independent of the provider or its native pagination.
struct MoviesBrowseQuery: Hashable, Sendable {
    var search = ""
    var genre: String?
    var watch: LibraryWatchFilter = .all
    var sort: LibrarySort = .title
    var collectionMembers: Set<String>?
    /// Collection rows returned by the provider, including entries not yet in the
    /// disk catalog. Never persisted into another provider's catalog snapshot.
    var collectionRecords: [UnifiedLibraryItem] = []
    var tmdbIDs: Set<String>?
    var shelf: Shelf?

    enum Shelf: Hashable, Sendable {
        case resume, added, trending([String]), rated, critics, released, genres(Set<String>), studio(String)
    }

    private static let genreGroups: [(String, Set<String>)] = [
        ("Action & Adventure", ["action", "adventure", "actionadventure", "actionandadventure"]),
        ("Comedy Movies", ["comedy"]), ("Drama", ["drama"]),
        ("Animation", ["animation"]), ("Crime", ["crime"]), ("Family Movies", ["family"]),
        ("Fantasy", ["fantasy"]), ("Horror", ["horror"]), ("Mystery", ["mystery"]),
        ("Romance", ["romance"]), ("Science Fiction", ["sciencefiction", "scifi"]),
        ("Thrillers", ["thriller", "suspense"]), ("Documentary", ["documentary"]),
        ("History", ["history"]), ("Music & Musicals", ["music", "musical", "musicals", "musicmusicals", "musicandmusicals"]),
        ("War Movies", ["war"]), ("Westerns", ["western", "westerns"])
    ]

    static func discovery(_ records: [UnifiedLibraryItem], resumeRecords: [UnifiedLibraryItem]? = nil,
                          limit: Int = 16) -> MoviesDiscovery {
        var specs: [(String, Shelf, LibrarySort)] = [
            ("Continue Watching", .resume, .title),
            ("Recently Added", .added, .dateAdded),
            ("Top Rated Movies", .rated, .rating),
            ("Critically Acclaimed", .critics, .title),
            ("Latest Releases", .released, .releaseDate)
        ]
        specs += genreGroups.map { ($0.0, .genres($0.1), .title) }
        specs.append(("A24", .studio("a24"), .title))

        // Index labels once, then construct each genre preview from its bucket.
        var genres: [String: [Int]] = [:]
        var genreLabels: [String: String] = [:]
        var studios: [String: [Int]] = [:]
        for (offset, item) in records.enumerated() {
            var seenGenres = Set<String>()
            for genre in item.genres ?? [] {
                let key = UnifiedLibraryIdentity.normalize(genre)
                guard !key.isEmpty, seenGenres.insert(key).inserted else { continue }
                genres[key, default: []].append(offset)
                if genreLabels[key] == nil { genreLabels[key] = genre.trimmingCharacters(in: .whitespacesAndNewlines) }
            }
            for studio in Set((item.studios ?? []).map(UnifiedLibraryIdentity.normalize)) where !studio.isEmpty {
                studios[studio, default: []].append(offset)
            }
        }
        let known = Set(genreGroups.flatMap(\.1))
        let extra = genreLabels.keys.filter { !known.contains($0) }.sorted().prefix(8)
        specs.insert(contentsOf: extra.compactMap { key in
            genreLabels[key].map { ($0, .genres([key]), .title) }
        }, at: specs.count - 1)
        let shelves = specs.compactMap { title, shelf, sort -> MoviesShelf? in
            let items: [UnifiedLibraryItem]
            switch shelf {
            case .resume:
                items = Array((resumeRecords ?? records.filter { qualifies($0, shelf: .resume) }).prefix(limit))
            case .genres(let keys):
                let matches = Set(keys.flatMap { genres[$0] ?? [] })
                items = matches.sorted().prefix(limit).map { records[$0] }
            case .studio(let key):
                items = (studios[key] ?? []).prefix(limit).map { records[$0] }
            default:
                items = Array(order(records.filter { qualifies($0, shelf: shelf) }, sort: sort, shelf: shelf).prefix(limit))
            }
            guard !items.isEmpty else { return nil }
            return MoviesShelf(title: title, query: MoviesBrowseQuery(sort: sort, shelf: shelf), items: items)
        }
        return MoviesDiscovery(totalCount: records.count, shelves: shelves)
    }

    /// Successful provider feeds supersede stale indexed progress for that provider. Offline or
    /// unsupported sources retain their snapshot fallback. Exact source IDs keep editions apart.
    static func resumed(_ records: [UnifiedLibraryItem],
                        live: [UnifiedProviderID: [String: UnifiedPlaybackProgress]]) -> [UnifiedLibraryItem] {
        records.compactMap { record in
            var record = record
            for i in record.availability.indices {
                let source = record.availability[i]
                if let updates = live[source.providerID] {
                    // Preserve watched flags and other metadata for unlisted alternates.
                    record.availability[i].progress = updates[source.id]
                        ?? UnifiedPlaybackProgress(positionSeconds: nil, isPlayed: source.progress?.isPlayed)
                }
            }
            return MoviePlaybackIntent.resumeSource(for: record) == nil ? nil : record
        }
    }

    static func reconcile(_ movies: [UnifiedLibraryItem]) -> [UnifiedLibraryItem] {
        let dates = Dictionary(movies.flatMap { movie in
            movie.dateAdded.map { date in movie.availability.map { ($0.id, date) } } ?? []
        }, uniquingKeysWith: max)
        let merged = UnifiedLibraryIdentity.reconcile(movies, matchTitleAndYear: false, requireUnambiguousIDs: true)
        // Conflicting records may share one external ID without being safe to merge. Keep
        // both routable and give them distinct display identities within the Movies catalog.
        let groups = Dictionary(grouping: merged, by: \.id)
        return merged.map { item in
            var item = item
            item.dateAdded = item.availability.compactMap { dates[$0.id] }.max()
            if let source = item.availability.first {
                if item.externalIDs.identifiers(for: item.kind).isEmpty {
                    item.id = "\(item.kind.rawValue):provider:\(source.id)"
                } else if (groups[item.id]?.count ?? 0) > 1 {
                    item.id += "|\(source.id)"
                }
            }
            return item
        }.map { (key: $0.normalizedTitle, item: $0) }
            .sorted { ($0.key, $0.item.year ?? 0, $0.item.id) < ($1.key, $1.item.year ?? 0, $1.item.id) }
            .map(\.item)
    }

    func results(_ records: [UnifiedLibraryItem]) -> (items: [UnifiedLibraryItem], genres: [String]) {
        let availableRecords: [UnifiedLibraryItem]
        if collectionMembers != nil {
            let indexed = Set(records.flatMap { $0.availability.map(\.id) })
            availableRecords = records + collectionRecords.filter { item in
                !item.availability.contains { indexed.contains($0.id) }
            }
        } else {
            availableRecords = records
        }
        let scoped = collectionMembers.map { members in
            availableRecords.filter { item in item.availability.contains { members.contains($0.id) } }
        } ?? availableRecords
        let genres = shelf == nil ? Set(scoped.flatMap { $0.genres ?? [] }).sorted() : []
        let needle = UnifiedLibraryIdentity.normalize(search)
        let filtered = needle.isEmpty && tmdbIDs == nil && genre == nil && watch == .all && shelf == nil
            ? scoped : scoped.filter { item in
            (needle.isEmpty || item.normalizedTitle.contains(needle))
                && (tmdbIDs.map { ids in item.externalIDs.tmdb.map(ids.contains) == true } ?? true)
                && (genre.map { item.genres?.contains($0) == true } ?? true)
                && (watch == .all || (watch == .watched) == item.availability.contains { $0.progress?.isPlayed == true })
                && (shelf.map { Self.qualifies(item, shelf: $0) } ?? true)
        }
        return (Self.order(filtered, sort: sort, shelf: shelf), genres)
    }

    private static func qualifies(_ item: UnifiedLibraryItem, shelf: Shelf) -> Bool {
        switch shelf {
        case .resume: MoviePlaybackIntent.resumeSource(for: item) != nil
        case .added: item.dateAdded?.isEmpty == false
        case .trending(let ids): item.externalIDs.tmdb.map(ids.contains) == true
        case .rated: item.rating.map { $0.isFinite && $0 > 0 && $0 <= 10 } == true
        case .critics: item.criticRating.map { (80...100).contains($0) } == true
        case .released: (item.year ?? 0) > 0
        case .genres(let keys): item.genres?.contains { keys.contains(UnifiedLibraryIdentity.normalize($0)) } == true
        case .studio(let key): item.studios?.contains { UnifiedLibraryIdentity.normalize($0) == key } == true
        }
    }

    private static func order(_ items: [UnifiedLibraryItem], sort: LibrarySort, shelf: Shelf?) -> [UnifiedLibraryItem] {
        if shelf == .critics { return items.sorted { ($0.criticRating ?? 0) > ($1.criticRating ?? 0) } }
        if case .trending(let ids) = shelf {
            let buckets = Dictionary(grouping: items, by: { $0.externalIDs.tmdb ?? "" })
            // An ambiguous catalog ID must not turn a real ranking into duplicate entries.
            return ids.compactMap { id in
                guard let matches = buckets[id], matches.count == 1 else { return nil }
                return matches.first
            }
        }
        return switch sort {
        case .title: items
        case .dateAdded: items.sorted { ($0.dateAdded ?? "") > ($1.dateAdded ?? "") }
        case .releaseDate: items.sorted { ($0.year ?? 0) > ($1.year ?? 0) }
        case .rating: items.sorted { ($0.rating ?? -.infinity) > ($1.rating ?? -.infinity) }
        }
    }

    static func page(_ ordered: [UnifiedLibraryItem], genres: [String], offset: Int, limit: Int) -> MoviesBrowsePage {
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

    static func resumeSource(for movie: UnifiedLibraryItem) -> UnifiedAvailability? {
        movie.availability.first { source in
            let seconds = position(for: source)
            guard source.isPlayable, seconds > 0 else { return false }
            guard let minutes = movie.runtimeMinutes, minutes > 0 else { return true }
            return seconds < Double(minutes) * 60
        }
    }

    func availability(_ source: UnifiedAvailability) -> UnifiedAvailability {
        var copy = source
        copy.progress?.positionSeconds = self == .startOver ? 0 : Self.position(for: source)
        return copy
    }
}
