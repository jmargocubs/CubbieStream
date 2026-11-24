import Foundation
// host-test-extra: CubbieStreamPlayerLab/App/UnifiedSourceSettingsView.swift

private final class MockTestMediaServerAdapter: MediaServerAdapter, @unchecked Sendable {
    var provider: MediaServerProvider { .jellyfin }
    var operations: Set<MediaServerOperation> { [] }

    var catalogItems: [MediaItem] = []
    var shouldFailCatalog = false
    var shouldFailHome = false
    var resumeItems: [MediaItem] = []
    var nextUpItems: [MediaItem] = []
    var lastRequestedPlaybackItemID: String?

    func authenticate(serverURL: URL, username: String, password: String) async throws -> MediaServerSession {
        MediaServerSession(serverURL: serverURL, userID: "u1", userName: username, credential: "cred")
    }
    func restoreSession(from storedCredential: String) -> MediaServerSession? {
        MediaServerSession(serverURL: URL(string: "http://example.com")!, userID: "u1", userName: "User", credential: storedCredential)
    }
    func storedCredential(for session: MediaServerSession) throws -> String { session.credential }
    func isAuthenticationFailure(_ error: Error) -> Bool { false }
    func serverInfo(session: MediaServerSession) async throws -> MediaServerInfo {
        MediaServerInfo(serverName: "Test", version: "1", id: "s1")
    }
    func libraries(session: MediaServerSession) async throws -> [MediaLibrary] { [] }
    func libraryPage(session: MediaServerSession, kind: MediaKind, startIndex: Int,
                     sort: LibrarySort, genre: String?, watchFilter: LibraryWatchFilter) async throws -> MediaServerPage {
        if shouldFailCatalog { throw MediaServerError.unauthorized }
        let matching = catalogItems.filter { $0.kind == kind }
        let paged = Array(matching.dropFirst(startIndex).prefix(50))
        return MediaServerPage(items: paged, totalCount: matching.count)
    }
    func discoveryPage(session: MediaServerSession, kind: DiscoveryKind, startIndex: Int) async throws -> MediaServerPage {
        if shouldFailHome { throw MediaServerError.unauthorized }
        let items = kind == .continueWatching ? resumeItems : []
        return MediaServerPage(items: items, totalCount: items.count)
    }
    func search(session: MediaServerSession, query: String, startIndex: Int) async throws -> MediaServerPage {
        MediaServerPage(items: [], totalCount: 0)
    }
    func genres(session: MediaServerSession) async throws -> [String] { [] }
    func nextUpPage(session: MediaServerSession, seriesID: String?, limit: Int) async throws -> MediaServerPage {
        if shouldFailHome { throw MediaServerError.unauthorized }
        return MediaServerPage(items: nextUpItems, totalCount: nextUpItems.count)
    }
    func seasons(session: MediaServerSession, seriesID: String) async throws -> [MediaItem] { [] }
    func episodes(session: MediaServerSession, seriesID: String, seasonID: String) async throws -> [MediaItem] { [] }
    func item(session: MediaServerSession, id: String) async throws -> MediaItem {
        guard let found = catalogItems.first(where: { $0.id == id }) else {
            throw MediaServerError.unauthorized
        }
        return found
    }
    func providerIDPage(session: MediaServerSession, kind: MediaKind, startIndex: Int, limit: Int) async throws -> MediaServerProviderIDPage {
        MediaServerProviderIDPage(items: [], totalCount: 0)
    }
    func exactProviderIDPage(session: MediaServerSession, kind: MediaKind, tmdbID: Int) async throws -> MediaServerProviderIDPage {
        MediaServerProviderIDPage(items: [], totalCount: 0)
    }
    func candidateProviderIDPage(session: MediaServerSession, kind: MediaKind, searchTerm: String, limit: Int) async throws -> MediaServerPage {
        MediaServerPage(items: [], totalCount: 0)
    }
    func artworkData(session: MediaServerSession, at url: URL) async throws -> Data {
        Data("\(session.serverURL.host ?? "")|\(url.path)".utf8)
    }
    func playbackSource(session: MediaServerSession, itemID: String) async throws -> PlaybackSource {
        lastRequestedPlaybackItemID = itemID
        return PlaybackSource(url: URL(string: "http://example.com/play/\(itemID)")!,
                              httpHeaders: [:], mode: .directPlay, container: "mp4",
                              videoCodec: "h264", audioCodec: "aac", resolution: "1080p")
    }
}

@main struct UnifiedProviderPlaybackTests {
    static func main() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("unified-playback-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let runtime = await UnifiedLibraryRuntime(connectionStore: nil, directory: tempDir)

        let provider1 = UnifiedProviderID("media-server:test-provider-1")
        let provider2 = UnifiedProviderID("media-server:test-provider-2")
        let adapter1 = MockTestMediaServerAdapter()
        let adapter2 = MockTestMediaServerAdapter()
        let session1 = MediaServerSession(serverURL: URL(string: "http://srv1.local")!, userID: "u1", userName: "User1", credential: "c1")
        let session2 = MediaServerSession(serverURL: URL(string: "http://srv2.local")!, userID: "u2", userName: "User2", credential: "c2")

        await runtime.registerSession(providerID: provider1, adapter: adapter1, session: session1, name: "Provider One")
        await runtime.registerSession(providerID: provider2, adapter: adapter2, session: session2, name: "Provider Two")

        // 1. Exact Provider Item ID & Special Characters in Playback Resolution
        let complexOpaqueID = "custom/path:Item-ID_999#123@xyz"
        let avail1 = UnifiedAvailability(providerID: provider1, providerItemID: complexOpaqueID,
                                         isPlayable: true,
                                         progress: UnifiedPlaybackProgress(positionSeconds: 120.0, isPlayed: false))
        let source1 = try await runtime.playbackSource(for: avail1)
        try expect(adapter1.lastRequestedPlaybackItemID == complexOpaqueID,
                   "Exact provider item ID must be forwarded to adapter without alteration or canonicalization")
        try expect(source1.url.absoluteString == "http://example.com/play/\(complexOpaqueID)",
                   "Playback source URL must reflect exact provider item ID")

        // 2. Exact Provider Progress Ownership & Display Availability Selection
        let avail2 = UnifiedAvailability(providerID: provider2, providerItemID: "item-p2-clean",
                                         isPlayable: true,
                                         progress: UnifiedPlaybackProgress(positionSeconds: 0, isPlayed: false))
        let unifiedItem = UnifiedLibraryItem(id: "movie:tmdb:9999", title: "Test Cinema", year: 2024,
                                             kind: .movie, externalIDs: UnifiedExternalIDs(tmdb: "9999"),
                                             availability: [avail1, avail2])

        let displayAvail = runtime.displayAvailability(for: unifiedItem)
        try expect(displayAvail?.providerID == provider1,
                   "displayAvailability must prioritize in-progress availability over unplayed")

        let mediaItem1 = runtime.mediaItem(unifiedItem, availability: avail1)
        try expect(mediaItem1.resumePositionTicks == 1_200_000_000,
                   "MediaItem must preserve exact provider 1 progress ticks (120s * 10M)")
        try expect(mediaItem1.isPlayed == false, "MediaItem must preserve played state")

        let mediaItem2 = runtime.mediaItem(unifiedItem, availability: avail2)
        try expect(mediaItem2.resumePositionTicks == 0,
                   "MediaItem must preserve exact provider 2 progress ticks (0s)")

        // Manual override selects provider 2
        let overridden = UnifiedSourceSelectionPolicy.manualOverride(providerID: provider2, among: unifiedItem.availability)
        try expect(overridden?.providerItemID == "item-p2-clean",
                   "Manual override must yield the exact chosen provider item ID")
        _ = try await runtime.playbackSource(for: overridden!)
        try expect(adapter2.lastRequestedPlaybackItemID == "item-p2-clean",
                   "Manual override must route to provider 2 with exact provider 2 item ID")

        // 3. User-Initiated Refresh & Invalidation Mechanism
        adapter1.catalogItems = [
            MediaItem(id: "item-101", title: "Alpha Movie", subtitle: "", kind: .movie,
                      imageURL: nil, accent: "blue", year: 2020),
            MediaItem(id: "item-102", title: "Beta Movie", subtitle: "", kind: .movie,
                      imageURL: nil, accent: "blue", year: 2021)
        ]
        let initialGen = runtime.catalogGeneration
        try await runtime.refresh(providerID: provider1)
        try expect(runtime.catalogGeneration > initialGen,
                   "User-initiated refresh must advance catalogGeneration")

        let page1 = try await runtime.query(UnifiedLibraryQuery(kind: .movie, providerID: provider1, limit: 10))
        try expect(page1.items.count == 2,
                   "Initial refresh must index catalog items into the disk snapshot")

        // Provider adds a new item; re-refresh
        adapter1.catalogItems.append(
            MediaItem(id: "item-103", title: "Gamma Movie", subtitle: "", kind: .movie,
                      imageURL: nil, accent: "blue", year: 2022)
        )
        let beforeSecondRefreshGen = runtime.catalogGeneration
        try await runtime.refresh(providerID: provider1)
        try expect(runtime.catalogGeneration > beforeSecondRefreshGen,
                   "Subsequent user-initiated refresh must again advance catalogGeneration")

        let page2 = try await runtime.query(UnifiedLibraryQuery(kind: .movie, providerID: provider1, limit: 10))
        try expect(page2.items.count == 3,
                   "User refresh must reload provider catalog and replace index atomically")
        let movieArt = URL(string: "https://srv2.local/art/movie-9")!
        let providerMovie = MediaItem(id: "movie/9:opaque", title: "Provider Two Film", subtitle: "", kind: .movie,
                                      imageURL: movieArt, accent: "purple", year: 2025,
                                      runtimeMinutes: 90, resumePositionTicks: 870_000_000)
        let seriesArt = URL(string: "https://srv2.local/art/series-9")!
        adapter2.catalogItems = [
            providerMovie,
            MediaItem(id: "series-9", title: "A Series", subtitle: "", kind: .series,
                      imageURL: seriesArt, accent: "purple", year: 2021)
        ]
        try await runtime.refresh(providerID: provider2)
        let shows = try await runtime.query(UnifiedLibraryQuery(kind: .series, limit: 10))
        try expect(shows.items.count == 1 && shows.items[0].availability[0].providerItemID == "series-9",
                   "TV browsing must retain the exact provider series ID")
        adapter1.shouldFailHome = true
        adapter2.resumeItems = [MediaItem(id: "resume-9", title: "Resumable movie", subtitle: "", kind: .movie,
                                         imageURL: nil, accent: "purple", resumePositionTicks: 45_000_000)]
        adapter2.nextUpItems = [MediaItem(id: "episode-9", title: "Pilot", subtitle: "", kind: .episode,
                                         imageURL: nil, accent: "purple", seriesID: "series-9",
                                         seasonNumber: 1, episodeNumber: 1)]
        let signals = await runtime.universalHomeSignals()
        let home = signals.rows()
        let catalog = try await runtime.universalHomeCatalog()
        let homeShows = catalog.filter { $0.kind == .series }
        try expect(catalog.filter { $0.kind == .movie }.count == 4 && homeShows.count == 1,
                   "Home shelves must use the same indexed movies and shows as catalog tabs")
        try expect(home[.continueWatching]?.first?.availability.first?.providerItemID == "resume-9"
                   && home[.nextUp]?.first?.availability.first?.providerItemID == "episode-9"
                   && signals.unavailable[.continueWatching] == "provider-request-failed",
                   "A healthy Jellyfin source supplies progress and Next Up without Silo or a second working server")
        adapter1.shouldFailHome = false
        adapter1.resumeItems = [MediaItem(id: "opaque/episode:1", title: "Other sender", subtitle: "", kind: .episode,
            imageURL: nil, accent: "purple", resumePositionTicks: 55_000_000, seriesID: "series-1",
            seasonNumber: 1, episodeNumber: 2)]
        let mixed = await runtime.universalHomeSignals().rows()[.continueWatching] ?? []
        try expect(Set(mixed.map(\.kind)) == [.movie, .episode] &&
                   Set(mixed.flatMap(\.availability).map(\.providerItemID)) == ["opaque/episode:1", "resume-9"],
                   "Continue Watching combines mixed providers and media kinds without altering playback IDs")
        let displayed = await runtime.displayMediaItem(homeShows[0])
        try expect(displayed.id == homeShows[0].id && displayed.imageURL == seriesArt,
                   "Home resolves the source artwork without replacing the canonical card identity")
        let accountScope = runtime.homeArtworkScope(for: provider2)
        let artBytes = await runtime.homeArtworkData(at: seriesArt, providerID: provider2, scope: accountScope)
        try expect(artBytes == Data("srv2.local|/art/series-9".utf8),
                   "Authenticated artwork bytes are requested with the selected provider session")
        let staleArtwork = await runtime.homeArtworkData(at: seriesArt, providerID: provider2, scope: "previous-account")
        try expect(staleArtwork == nil, "Artwork captured for a different account must not use the current session")
        let movies = try await runtime.movies(MoviesBrowseQuery(), limit: 10)
        try expect(movies.items.count == 4, "Movies browse reads the merged catalog without a Silo connection")
        guard let movie = movies.items.first(where: { $0.title == providerMovie.title }),
              let availability = movie.availability.first else { throw TestFailure("Movie route missing") }
        let resolvedMovie = await runtime.movieMetadata(for: availability)
        try expect(resolvedMovie?.imageURL == movieArt && resolvedMovie?.resumePositionTicks == 870_000_000,
                   "Movie detail artwork and resume metadata must come from the exact provider item")
        let movieBytes = await runtime.homeArtworkData(at: movieArt, providerID: availability.providerID,
                                                      scope: runtime.homeArtworkScope(for: availability.providerID))
        try expect(movieBytes == Data("srv2.local|/art/movie-9".utf8), "Movie artwork must use the owning session")
        _ = try await runtime.playbackSource(for: MoviePlaybackIntent.startOver.availability(availability))
        try expect(adapter2.lastRequestedPlaybackItemID == "movie/9:opaque", "Movie start-over preserves the opaque playback ID")
        let searched = try await runtime.query(UnifiedLibraryQuery(kind: .movie, searchText: "Gamma", limit: 10))
        try expect(searched.items.count == 1 && searched.items[0].title == "Gamma Movie",
                   "unified search must match indexed browsing content")
        adapter1.shouldFailCatalog = true
        do {
            try await runtime.refresh(providerID: provider1)
            throw TestFailure("failed provider refresh should report an error")
        } catch MediaServerError.unauthorized { }
        let afterFailure = try await runtime.query(UnifiedLibraryQuery(kind: .movie, limit: 10))
        try expect(afterFailure.items.count == 4,
                   "a failed provider refresh must preserve its last good snapshot")
        let healthyShows = try await runtime.query(UnifiedLibraryQuery(kind: .series, providerID: provider2, limit: 10))
        try expect(healthyShows.items.count == 1,
                   "one provider failure must not hide a healthy provider")
        adapter1.shouldFailCatalog = false

        // refreshAll
        let beforeRefreshAllGen = runtime.catalogGeneration
        await runtime.refreshAll()
        try expect(runtime.catalogGeneration > beforeRefreshAllGen,
                   "refreshAll must advance catalogGeneration")

        // 4. Provider Invalidation & Disconnect
        await runtime.unregisterSession(providerID: provider1)
        let queryAfterUnregister = try await runtime.query(UnifiedLibraryQuery(kind: .movie, limit: 10))
        try expect(queryAfterUnregister.items.allSatisfy { !$0.availability.contains(where: { $0.providerID == provider1 }) },
                   "Unregistered provider must immediately be excluded from unified queries")
        let moviesAfterDisconnect = try await runtime.movies(MoviesBrowseQuery(), limit: 10)
        try expect(moviesAfterDisconnect.items.map(\.id) == [movie.id],
                   "Movies invalidates its sorted snapshot on disconnect and retains healthy providers")

        print("Unified provider playback identity and refresh tests passed")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw TestFailure(message) }
    }
}

private struct TestFailure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}
