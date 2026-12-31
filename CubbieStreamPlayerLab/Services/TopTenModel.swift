import Foundation
import Observation

/// Loads Simkl's weekly Top 10 lists and resolves each title against the
/// library. Rankings come from Simkl's public CDN with no credentials; the
/// library lookup uses the existing Silo session. Nothing here touches playback.
@MainActor @Observable
final class TopTenModel {
    struct Entry: Identifiable {
        let ranked: SimklRankedTitle
        /// Non-nil only when Silo has the title, matched on a shared external ID.
        let libraryItem: MediaItem?
        /// Ranking is ready, but the Silo catalog lookup has not finished.
        let matchPending: Bool
        var id: Int { ranked.id }

        init(ranked: SimklRankedTitle, libraryItem: MediaItem?, matchPending: Bool = false) {
            self.ranked = ranked
            self.libraryItem = libraryItem
            self.matchPending = matchPending
        }
    }

    private(set) var movies: [Entry] = []
    private(set) var shows: [Entry] = []
    @ObservationIgnored private var activeScope: String?
    @ObservationIgnored private var resolvedKinds = Set<SimklKind>()
    @ObservationIgnored private let rankingLoader: (SimklKind) async -> [SimklRankedTitle]
    @ObservationIgnored private let entryResolver: (([SimklRankedTitle], SimklKind, LibraryService) async -> [Entry])?
    @ObservationIgnored private let retryPause: (UInt64) async -> Void

    init(rankingLoader: @escaping (SimklKind) async -> [SimklRankedTitle] = SimklTrendingStore.ranking,
         entryResolver: (([SimklRankedTitle], SimklKind, LibraryService) async -> [Entry])? = nil,
         retryPause: @escaping (UInt64) async -> Void = { try? await Task.sleep(nanoseconds: $0) }) {
        self.rankingLoader = rankingLoader
        self.entryResolver = entryResolver
        self.retryPause = retryPause
    }

    func load(service: LibraryService) async {
        let scope = service.artworkScope
        if activeScope != scope {
            activeScope = scope
            movies = []
            shows = []
            resolvedKinds = []
        }
        let retryDelays: [UInt64] = [3_000_000_000, 8_000_000_000, 20_000_000_000, 60_000_000_000]
        var retry = 0
        while !Task.isCancelled && activeScope == scope &&
              (movies.isEmpty || shows.isEmpty || resolvedKinds.count < 2) {
            let loadMovies = movies.isEmpty || !resolvedKinds.contains(.movie)
            let loadShows = shows.isEmpty || !resolvedKinds.contains(.tv)
            async let movieEntries = loadMovies ? entries(for: .movie, scope: scope, service: service) : movies
            async let showEntries = loadShows ? entries(for: .tv, scope: scope, service: service) : shows
            _ = await (movieEntries, showEntries)
            guard !Task.isCancelled, activeScope == scope else { return }
            guard movies.isEmpty || shows.isEmpty || resolvedKinds.count < 2 else { return }
            await retryPause(retryDelays[min(retry, retryDelays.count - 1)])
            retry += 1
        }
    }

    private func entries(for kind: SimklKind, scope: String, service: LibraryService) async -> [Entry] {
        let existing = kind == .movie ? movies : shows
        let ranked = existing.isEmpty ? await rankingLoader(kind) : existing.map(\.ranked)
        guard !ranked.isEmpty else { return [] }
        guard !Task.isCancelled, activeScope == scope else { return [] }
        // The public ranking is sufficient to show the row. Silo matching can
        // take multiple catalog pages and must not hold the whole row hidden.
        if existing.isEmpty {
            let provisional = ranked.map { Entry(ranked: $0, libraryItem: nil, matchPending: true) }
            if kind == .movie { movies = provisional } else { shows = provisional }
        }
        let resolved: [Entry]
        if let entryResolver { resolved = await entryResolver(ranked, kind, service) }
        else { resolved = await resolveEntries(ranked, for: kind, service: service) }
        guard !Task.isCancelled, activeScope == scope else { return [] }
        if !resolved.isEmpty {
            if kind == .movie { movies = resolved } else { shows = resolved }
            resolvedKinds.insert(kind)
        }
        return resolved
    }

    private func resolveEntries(_ ranked: [SimklRankedTitle], for kind: SimklKind,
                                service: LibraryService) async -> [Entry] {
        let catalog = await service.providerIndex(for: kind == .movie ? .movie : .series)
        var matches: [Int: (itemID: String, via: LibraryProviderIndex.Via)] = [:]
        if let catalog {
            for title in ranked { if let hit = catalog.index.match(title) { matches[title.rank] = hit } }
        }
#if DEBUG || ARTWORK_DIAGNOSTICS
        logMatching(kind: kind, ranked: ranked, catalog: catalog, matches: matches)
#endif
        let items = await withTaskGroup(of: (Int, MediaItem?).self) { group in
            for (rank, hit) in matches {
                group.addTask { (rank, await service.libraryItem(id: hit.itemID)) }
            }
            var resolved: [Int: MediaItem] = [:]
            for await (rank, item) in group { if let item { resolved[rank] = item } }
            return resolved
        }
        return ranked.map { Entry(ranked: $0, libraryItem: items[$0.rank]) }
    }

#if DEBUG || ARTWORK_DIAGNOSTICS
    /// IDs and counts only: no titles, tokens, or URLs.
    private func logMatching(kind: SimklKind, ranked: [SimklRankedTitle],
                             catalog: (index: LibraryProviderIndex, complete: Bool)?,
                             matches: [Int: (itemID: String, via: LibraryProviderIndex.Via)]) {
        guard let catalog else {
            ArtworkDiagnostics.record("top10 \(kind.rawValue) catalog=unavailable")
            return
        }
        let index = catalog.index
        ArtworkDiagnostics.record("top10 \(kind.rawValue) catalog items=\(index.itemCount) imdb=\(index.withIMDb) tmdb=\(index.withTMDb) tvdb=\(index.withTVDb) complete=\(catalog.complete)")
        for title in ranked {
            let has = [title.imdb != nil ? "imdb" : nil, title.tmdb != nil ? "tmdb" : nil, title.tvdb != nil ? "tvdb" : nil]
                .compactMap { $0 }.joined(separator: ",")
            ArtworkDiagnostics.record("top10 \(kind.rawValue) rank=\(title.rank) simkl=\(title.simklID) ids=\(has.isEmpty ? "none" : has) match=\(matches[title.rank]?.via.rawValue ?? "none")")
        }
    }
#endif
}

/// Fetches and caches the parsed Top 10 for about a day. A failed fetch falls
/// back to the last saved ranking, however old, and finally to an empty list.
enum SimklTrendingStore {
    private struct Saved: Codable {
        let savedAt: Date
        let titles: [SimklRankedTitle]
    }

    private static let session = URLSession(configuration: {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.httpAdditionalHeaders = ["User-Agent": "HayReel/1.0 (iOS; Simkl public trending feed)"]
        return configuration
    }())

    static func ranking(for kind: SimklKind) async -> [SimklRankedTitle] {
        let saved = load(kind)
        if let saved, SimklRankingCachePolicy.isFresh(savedAt: saved.savedAt) { return saved.titles }
        if let titles = await fetch(kind), !titles.isEmpty {
            store(Saved(savedAt: Date(), titles: titles), kind: kind)
            return titles
        }
        return saved?.titles ?? []
    }

    /// No cookies, no Silo token, no Simkl credentials: a plain GET of a public file.
    private static func fetch(_ kind: SimklKind) async -> [SimklRankedTitle]? {
        guard let (data, response) = try? await session.data(from: kind.feedURL),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return SimklTrendingParser.parse(data, kind: kind)
    }

    private static func fileURL(_ kind: SimklKind) -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("simkl-top10-\(kind.rawValue).json")
    }

    private static func load(_ kind: SimklKind) -> Saved? {
        guard let url = fileURL(kind), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Saved.self, from: data)
    }

    private static func store(_ saved: Saved, kind: SimklKind) {
        guard let url = fileURL(kind), let data = try? JSONEncoder().encode(saved) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
