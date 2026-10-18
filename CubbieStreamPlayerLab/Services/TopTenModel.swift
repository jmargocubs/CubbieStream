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
        var id: Int { ranked.id }
    }

    private(set) var movies: [Entry] = []
    private(set) var shows: [Entry] = []
    @ObservationIgnored private var activeScope: String?
    @ObservationIgnored private let entryLoader: ((SimklKind, LibraryService) async -> [Entry])?
    @ObservationIgnored private let retryPause: (UInt64) async -> Void

    init(entryLoader: ((SimklKind, LibraryService) async -> [Entry])? = nil,
         retryPause: @escaping (UInt64) async -> Void = { try? await Task.sleep(nanoseconds: $0) }) {
        self.entryLoader = entryLoader
        self.retryPause = retryPause
    }

    func load(service: LibraryService) async {
        let scope = service.artworkScope
        if activeScope != scope {
            activeScope = scope
            movies = []
            shows = []
        }
        let retryDelays: [UInt64] = [3_000_000_000, 8_000_000_000, 20_000_000_000, 60_000_000_000]
        var retry = 0
        while !Task.isCancelled && activeScope == scope && (movies.isEmpty || shows.isEmpty) {
            async let movieEntries = movies.isEmpty ? loadEntries(for: .movie, service: service) : movies
            async let showEntries = shows.isEmpty ? loadEntries(for: .tv, service: service) : shows
            let (loadedMovies, loadedShows) = await (movieEntries, showEntries)
            guard !Task.isCancelled, activeScope == scope else { return }
            if !loadedMovies.isEmpty { movies = loadedMovies }
            if !loadedShows.isEmpty { shows = loadedShows }
            guard movies.isEmpty || shows.isEmpty else { return }
            await retryPause(retryDelays[min(retry, retryDelays.count - 1)])
            retry += 1
        }
    }

    private func loadEntries(for kind: SimklKind, service: LibraryService) async -> [Entry] {
        if let entryLoader { return await entryLoader(kind, service) }
        return await entries(for: kind, service: service)
    }

    private func entries(for kind: SimklKind, service: LibraryService) async -> [Entry] {
        let ranked = await SimklTrendingStore.ranking(for: kind)
        guard !ranked.isEmpty else { return [] }
        let catalog = await service.providerIndex(for: kind.libraryItemType)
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
        configuration.httpAdditionalHeaders = ["User-Agent": "Kyro/1.0 (iOS; Simkl public trending feed)"]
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
