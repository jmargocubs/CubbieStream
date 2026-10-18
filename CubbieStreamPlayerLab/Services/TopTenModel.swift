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
    @ObservationIgnored private var loadedScope: String?

    func load(service: LibraryService) async {
        let scope = service.artworkScope
        guard loadedScope != scope else { return }
        loadedScope = scope
        async let movieEntries = entries(for: .movie, service: service)
        async let showEntries = entries(for: .tv, service: service)
        let (loadedMovies, loadedShows) = await (movieEntries, showEntries)
        guard loadedScope == scope else { return }
        movies = loadedMovies
        shows = loadedShows
    }

    private func entries(for kind: SimklKind, service: LibraryService) async -> [Entry] {
        let ranked = await SimklTrendingStore.ranking(for: kind)
        return await withTaskGroup(of: (Int, MediaItem?).self) { group in
            for title in ranked {
                group.addTask { (title.rank, await service.resolveLibraryItem(for: title)) }
            }
            var matches: [Int: MediaItem] = [:]
            for await (rank, item) in group { if let item { matches[rank] = item } }
            return ranked.map { Entry(ranked: $0, libraryItem: matches[$0.rank]) }
        }
    }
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
