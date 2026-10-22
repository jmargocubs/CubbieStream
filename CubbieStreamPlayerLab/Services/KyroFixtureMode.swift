#if DEBUG
import Foundation

enum KyroFixtureMode {
    static let argument = "-KyroFixture"
    static let markersArgument = "-KyroFixtureMarkers"
    static let scenarioArgument = "-KyroFixtureScenario"

    static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: "KyroFixtureEnabled") ||
        ProcessInfo.processInfo.environment["KYRO_FIXTURE"] == "1" ||
        ProcessInfo.processInfo.arguments.contains(argument)
    }

    static var markerMode: String {
        guard let index = ProcessInfo.processInfo.arguments.firstIndex(of: markersArgument),
              ProcessInfo.processInfo.arguments.indices.contains(index + 1) else { return "normal" }
        return ProcessInfo.processInfo.arguments[index + 1]
    }

    static var scenario: String {
        guard let index = ProcessInfo.processInfo.arguments.firstIndex(of: scenarioArgument),
              ProcessInfo.processInfo.arguments.indices.contains(index + 1) else { return "default" }
        return ProcessInfo.processInfo.arguments[index + 1]
    }
}

/// A local, authentication-free adapter used only by Debug simulator runs.
/// It deliberately returns the production MediaItem/PlaybackSource models so the
/// real browsing, marker, coordinator, and player paths remain under test.
struct KyroFixtureMediaServerAdapter: MediaServerAdapter {
    private let episode: MediaItem
    private let nextEpisode: MediaItem
    private let movie: MediaItem
    private let similarMovie: MediaItem
    private let season: MediaItem

    init() {
        let bundle = Bundle.main
        let episodeURL = bundle.url(forResource: "kyro-fixture-episode", withExtension: "mp4")!
        let movieURL = bundle.url(forResource: "kyro-fixture-movie", withExtension: "mp4")!
        season = MediaItem(id: "fixture-season-1", title: "Season 1", subtitle: "Season 1", kind: .series,
                           imageURL: nil, accent: "orange", seasonNumber: 1)
        episode = Self.item(id: "fixture-episode-1", title: "The Marker Test", subtitle: "Fixture Series · S1E1",
                            kind: .episode, url: episodeURL, seriesID: "fixture-series", episodeNumber: 1,
                            tmdbID: 90001, runtimeMinutes: 1,
                            resumeSeconds: ["intro": 4, "recap": 11, "recapLayout": 3, "tvNext": 34,
                                            "keepWatching": 34, "missingMarkers": 34,
                                            "delayedMarkers": 34][KyroFixtureMode.scenario] ?? 0)
        nextEpisode = Self.item(id: "fixture-episode-2", title: "The Next Episode", subtitle: "Fixture Series · S1E2",
                                kind: .episode, url: episodeURL, seriesID: "fixture-series", episodeNumber: 2,
                                tmdbID: 90001, runtimeMinutes: 1)
        movie = Self.item(id: "fixture-movie-1", title: "The Movie Marker Test", subtitle: "2026 · 1m",
                          kind: .movie, url: movieURL, tmdbID: 90002, runtimeMinutes: 1,
                          resumeSeconds: ["movieAutoplay": 39, "movieUnavailable": 39][KyroFixtureMode.scenario] ?? 0)
        similarMovie = Self.item(id: "fixture-movie-2", title: "The Similar Fixture Movie", subtitle: "2026 · 1m",
                                 kind: .movie, url: movieURL, tmdbID: 90003, runtimeMinutes: 1)
    }

    private static func item(id: String, title: String, subtitle: String, kind: MediaKind, url: URL,
                             seriesID: String? = nil, episodeNumber: Int? = nil,
                             tmdbID: Int, runtimeMinutes: Int, resumeSeconds: Int = 0) -> MediaItem {
        MediaItem(id: id, title: title, subtitle: subtitle, kind: kind, imageURL: nil,
                  backdropURL: nil, thumbURL: nil, logoURL: nil, accent: kind == .movie ? "purple" : "orange",
                  overview: "Deterministic Kyro playback fixture.", year: 2026, runtimeMinutes: runtimeMinutes,
                  resumePositionTicks: Int64(resumeSeconds) * 10_000_000,
                  seriesName: seriesID == nil ? nil : "Fixture Series", seriesID: seriesID,
                  seasonNumber: seriesID == nil ? nil : 1, episodeNumber: episodeNumber, tmdbID: tmdbID)
    }

    var provider: MediaServerProvider { .silo }
    var operations: Set<MediaServerOperation> { Set(MediaServerOperation.allCases) }

    func authenticate(serverURL: URL, username: String, password: String) async throws -> MediaServerSession {
        session(serverURL: serverURL)
    }
    func restoreSession(from storedCredential: String) -> MediaServerSession? { session(serverURL: URL(string: "fixture://local")!) }
    func storedCredential(for session: MediaServerSession) throws -> String { "kyro-fixture" }
    func isAuthenticationFailure(_ error: Error) -> Bool { false }
    func serverInfo(session: MediaServerSession) async throws -> MediaServerInfo {
        MediaServerInfo(serverName: "Kyro Fixture", version: "local", id: "fixture")
    }
    func libraries(session: MediaServerSession) async throws -> [MediaLibrary] {
        [MediaLibrary(id: "fixture-library", name: "Kyro Fixtures", collectionType: "movies", itemCount: 2)]
    }
    func libraryPage(session: MediaServerSession, kind: MediaKind, startIndex: Int, sort: LibrarySort,
                    genre: String?, watchFilter: LibraryWatchFilter) async throws -> MediaServerPage {
        let items = kind == .movie ? [movie, similarMovie] : [series]
        return MediaServerPage(items: Array(items.dropFirst(startIndex)), totalCount: items.count)
    }
    func discoveryPage(session: MediaServerSession, kind: DiscoveryKind, startIndex: Int) async throws -> MediaServerPage {
        let items: [MediaItem]
        switch kind {
        case .recentMovies, .favorites: items = [movie]
        case .recentEpisodes, .continueWatching, .nextUp, .unwatched: items = [episode]
        default: items = []
        }
        return MediaServerPage(items: Array(items.dropFirst(startIndex)), totalCount: items.count)
    }
    func search(session: MediaServerSession, query: String, startIndex: Int) async throws -> MediaServerPage {
        let all = [movie, similarMovie, series]
        return MediaServerPage(items: all.filter { $0.title.localizedCaseInsensitiveContains(query) }, totalCount: all.count)
    }
    func genres(session: MediaServerSession) async throws -> [String] { ["Fixture"] }
    func nextUpPage(session: MediaServerSession, seriesID: String?, limit: Int) async throws -> MediaServerPage {
        MediaServerPage(items: [episode], totalCount: 1)
    }
    func seasons(session: MediaServerSession, seriesID: String) async throws -> [MediaItem] { [season] }
    func episodes(session: MediaServerSession, seriesID: String, seasonID: String) async throws -> [MediaItem] { [episode, nextEpisode] }
    func item(session: MediaServerSession, id: String) async throws -> MediaItem {
        guard let result = [episode, nextEpisode, movie, similarMovie, series, season].first(where: { $0.id == id }) else {
            throw MediaServerError.unsupportedOperation
        }
        return result
    }
    func providerIDPage(session: MediaServerSession, kind: MediaKind, startIndex: Int, limit: Int) async throws -> MediaServerProviderIDPage {
        let items = (kind == .movie ? [movie, similarMovie] : [series]).map { MediaServerProviderIDRecord(itemID: $0.id, ids: ["Tmdb": String($0.tmdbID ?? 0)]) }
        return MediaServerProviderIDPage(items: Array(items.dropFirst(startIndex)), totalCount: items.count)
    }
    func artworkData(session: MediaServerSession, at url: URL) async throws -> Data { Data() }
    func playbackSource(session: MediaServerSession, itemID: String) async throws -> PlaybackSource {
        let item = try await self.item(session: session, id: itemID)
        let url = Bundle.main.url(forResource: item.kind == .movie ? "kyro-fixture-movie" : "kyro-fixture-episode", withExtension: "mp4")!
        return PlaybackSource(url: url, httpHeaders: [:], mode: .directPlay, container: "mp4",
                              videoCodec: "h264", audioCodec: "aac", resolution: "320×180")
    }
    func mediaSegments(session: MediaServerSession, itemID: String) async throws -> [MediaSegment] {
        if KyroFixtureMode.markerMode == "empty" || KyroFixtureMode.scenario == "missingMarkers" { return [] }
        if KyroFixtureMode.markerMode == "delayed" || KyroFixtureMode.scenario == "delayedMarkers" {
            try? await Task.sleep(for: .seconds(2))
        }
        if itemID == movie.id { return [MediaSegment(kind: .credits, startSeconds: 37, endSeconds: 55)] }
        if KyroFixtureMode.scenario == "recapLayout" {
            return [MediaSegment(kind: .recap, startSeconds: 2, endSeconds: 50)]
        }
        return [MediaSegment(kind: .intro, startSeconds: 3, endSeconds: 8),
                MediaSegment(kind: .recap, startSeconds: 10, endSeconds: 14),
                MediaSegment(kind: .credits, startSeconds: 37, endSeconds: 55)]
    }

    private var series: MediaItem {
        MediaItem(id: "fixture-series", title: "Fixture Series", subtitle: "2026", kind: .series,
                  imageURL: nil, accent: "orange", overview: "Deterministic Kyro playback fixture.", year: 2026,
                  genres: ["Fixture"], unplayedItemCount: 2, tmdbID: 90001)
    }
    private func session(serverURL: URL) -> MediaServerSession {
        MediaServerSession(serverURL: serverURL, userID: "fixture-user", userName: "Fixture User", credential: "fixture")
    }
}

private extension MediaServerOperation {
    static var allCases: [MediaServerOperation] {
        [.passwordAuthentication, .savedSession, .libraries, .pagination, .metadata, .artwork,
         .playbackSources, .playbackProgressReporting, .favorites, .resumePositions, .nextUp,
         .providerIDs, .mediaSegments]
    }
}
#endif
