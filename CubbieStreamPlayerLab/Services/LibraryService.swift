import Foundation
import Observation
import OSLog
import UIKit

@MainActor
@Observable
final class LibraryService {
    private static let migrationLog = Logger(subsystem: "com.cubbiestream.app", category: "ConnectionMigration")
    var serverURL = URL(string: "https://jellyfin.jmargocubs.us")!
    private(set) var serverInfo: JellyfinServerInfo?
    private(set) var libraries: [MediaLibrary] = []
    private(set) var movies: [MediaItem] = []
    private(set) var shows: [MediaItem] = []
    private(set) var movieTotal = 0
    private(set) var showTotal = 0
    private(set) var discoveryRows: [DiscoveryRow] = []
    private(set) var featuredItems: [MediaItem] = []
    private(set) var featuredItem: MediaItem?
    private(set) var nextUpEpisodes: [MediaItem] = []
    private(set) var availableMovieGenres: [String] = []
    private(set) var isLoadingMoreMovies = false
    private(set) var isLoadingMoreShows = false
    private(set) var user: JellyfinUser?
    private(set) var isLoading = false
    private(set) var isAuthenticated = false
    private(set) var errorMessage: String?
    private var token: String?
    private let keychain: any SessionStorage
    private let connectionStore: ConnectionStore?
    private(set) var connectionMigrationFailed = false
    private let httpSession: URLSession
    private let artworkInstanceID = UUID()
    private var pendingSessionRestore = false
    private var sessionGeneration = 0
    private var movieQueryGeneration = 0
    private var showQueryGeneration = 0
    private var discoveryGeneration = 0
    private var movieQuerySignature = "Title||All"
    private var showQuerySignature = "Title||All"
    @ObservationIgnored private let artworkCache = RawArtworkCache(limit: 40 * 1024 * 1024)
    @ObservationIgnored private let artworkDownloadGate = ArtworkDownloadGate(limit: 4)
    @ObservationIgnored private var memoryWarningObserver: NSObjectProtocol?
    private struct ArtworkDownload {
        let id: UUID
        let task: Task<Data?, Never>
        let lane: ArtworkFetchLane
        var waiters: Set<UUID>
        var cancelGeneration: UUID?
        var started = false
    }
    @ObservationIgnored private var artworkTasks: [URL: ArtworkDownload] = [:]
    @ObservationIgnored private var artworkOrphans = ArtworkOrphanRetention<URL>(limit: 2)
    /// Keep a download alive briefly after Lazy stack recycling cancels the
    /// last waiter, so the next visible card can join the same request.
    private static let artworkRecycleGraceNanoseconds: UInt64 = 350_000_000
    /// Featured-series Next Up resolved beyond the prefetched page, tracked as
    /// observable state so carousel buttons update once resolution lands.
    private(set) var resolvedNextUpBySeries: [String: MediaItem] = [:]
    private(set) var resolvedNextUpIdentifiers = Set<String>()
    @ObservationIgnored private var inFlightNextUpResolutions = Set<String>()
    @ObservationIgnored private var failedNextUpResolution = Set<String>()

    var artworkScope: String { "\(artworkInstanceID)|\(sessionGeneration)|\(user?.id ?? "")|\(serverURL.absoluteString)" }

    init(keychain: any SessionStorage = KeychainStore(), session: URLSession = .shared,
         connectionStore suppliedConnectionStore: ConnectionStore? = nil) {
        self.keychain = keychain
        self.httpSession = session
        if let suppliedConnectionStore {
            connectionStore = suppliedConnectionStore
        } else if keychain is KeychainStore {
            do { connectionStore = try ConnectionStore(credentials: keychain) }
            catch {
                connectionStore = nil; connectionMigrationFailed = true
                Self.migrationLog.error("Connection metadata unavailable; using legacy session if present")
            }
        } else {
            // Existing injected session stores keep their established test behavior.
            connectionStore = nil
        }
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.artworkCache.removeAll() }
        }
        if let connectionStore {
            do { try connectionStore.migrateLegacySessionIfNeeded() }
            catch {
                connectionMigrationFailed = true
                Self.migrationLog.error("Connection migration deferred; legacy session retained")
            }
        }
        let saved = keychain.read(account: "session")
        let restored = connectionStore?.activeSiloSession()
            ?? saved.flatMap { try? JSONDecoder().decode(SiloSessionCredential.self, from: Data($0.utf8)) }
        if let session = restored, let url = URL(string: session.serverURL) {
            serverURL = url; token = session.token; user = JellyfinUser(id: session.userID, name: session.userName); isAuthenticated = true
            pendingSessionRestore = true
        }
    }

    func restoreSavedSessionIfNeeded() async {
        guard pendingSessionRestore else { return }
        pendingSessionRestore = false
        await refreshLibraries()
    }

    func login(username: String, password: String) async {
        guard !isLoading else { return }
        isLoading = true; errorMessage = nil
        defer { isLoading = false }
        do {
            let response = try await JellyfinAPIClient(serverURL: serverURL, session: httpSession).authenticate(username: username, password: password)
            sessionGeneration += 1
            pendingSessionRestore = false
            token = response.accessToken; user = response.user; isAuthenticated = true
            let session = SiloSessionCredential(serverURL: serverURL.absoluteString, token: response.accessToken, userID: response.user.id, userName: response.user.name)
            let data = try JSONEncoder().encode(session)
            let saved = String(decoding: data, as: UTF8.self)
            if let connectionStore {
                do {
                    try connectionStore.saveSiloSession(saved)
                    keychain.delete(account: "session")
                } catch {
                    connectionMigrationFailed = true
                    Self.migrationLog.error("Connection persistence deferred; saving legacy session")
                    try keychain.save(saved, account: "session")
                }
            } else {
                try keychain.save(saved, account: "session")
            }
            await loadLibraries(generation: sessionGeneration)
        } catch { isAuthenticated = false; errorMessage = error.localizedDescription }
    }

    func logout() {
        sessionGeneration += 1
        pendingSessionRestore = false
        keychain.delete(account: "session")
        connectionStore?.clearSiloCredential()
        movieQueryGeneration += 1; showQueryGeneration += 1; discoveryGeneration += 1
        isLoading = false; isLoadingMoreMovies = false; isLoadingMoreShows = false
        token = nil; user = nil; isAuthenticated = false; serverInfo = nil; libraries = []; movies = []; shows = []
        movieTotal = 0; showTotal = 0; discoveryRows = []; featuredItems = []; featuredItem = nil; nextUpEpisodes = []; availableMovieGenres = []
        resolvedNextUpBySeries = [:]; resolvedNextUpIdentifiers = []; inFlightNextUpResolutions = []; failedNextUpResolution = []
        artworkTasks.values.forEach { $0.task.cancel() }
        artworkTasks.removeAll()
        artworkOrphans = ArtworkOrphanRetention<URL>(limit: 2)
        artworkCache.removeAll()
    }

#if DEBUG || ARTWORK_DIAGNOSTICS
    /// `hit` is stored bytes, `inflight` is a download still running, `miss` is neither.
    /// The lookup does not count as a use of the raw cache.
    func artworkAvailability(for url: URL) -> String {
        if artworkCache.contains(url) { return "hit" }
        if artworkTasks[url] != nil { return "inflight" }
        return "miss"
    }
#endif

    func artworkData(for item: MediaItem) async -> Data? {
        guard let imageURL = item.imageURL else { return nil }
        return await artworkData(at: imageURL)
    }

    func artworkData(at url: URL, lane: ArtworkFetchLane = ArtworkFetchLane(visible: true)) async -> Data? {
        if let cached = artworkCache.data(for: url) {
#if DEBUG || ARTWORK_DIAGNOSTICS
            ArtworkDiagnostics.record("raw-hit asset=\(ArtworkDiagnostics.asset(url)) kind=\(ArtworkDiagnostics.kind(url)) bytes=\(cached.count)")
#endif
            return cached
        }
        let waiterID = UUID()
        let download: ArtworkDownload
        if var existing = artworkTasks[url] {
#if DEBUG || ARTWORK_DIAGNOSTICS
            ArtworkDiagnostics.record("download-joined asset=\(ArtworkDiagnostics.asset(url)) kind=\(ArtworkDiagnostics.kind(url))")
#endif
            if lane.isVisible { existing.lane.promoteToVisible() }
            existing.waiters.insert(waiterID)
            existing.cancelGeneration = nil
            artworkOrphans.join(url)
            artworkTasks[url] = existing
            download = existing
        } else {
#if DEBUG || ARTWORK_DIAGNOSTICS
            ArtworkDiagnostics.record("download-start asset=\(ArtworkDiagnostics.asset(url)) kind=\(ArtworkDiagnostics.kind(url))")
#endif
            let client = makeClient()
            let gate = artworkDownloadGate
            let downloadLane = lane
            let downloadID = UUID()
            let generation = sessionGeneration
            let task = Task<Data?, Never> { @MainActor in
                guard await gate.acquire(lane: downloadLane) else { return nil }
                self.markArtworkDownloadStarted(url: url, downloadID: downloadID)
                if Task.isCancelled {
                    await gate.release()
                    self.finishArtworkDownload(url: url, downloadID: downloadID)
                    return nil
                }
                let data = try? await client.artworkData(url: url)
                await gate.release()
                if let data, generation == self.sessionGeneration {
                    self.artworkCache.store(data, for: url)
                }
                self.finishArtworkDownload(url: url, downloadID: downloadID)
                return data
            }
            download = ArtworkDownload(id: downloadID, task: task, lane: downloadLane, waiters: [waiterID], cancelGeneration: nil)
            artworkTasks[url] = download
        }
        let generation = sessionGeneration
        let data = await withTaskCancellationHandler {
            let value = await download.task.value
            releaseArtworkWaiter(at: url, downloadID: download.id, waiterID: waiterID)
            return Task.isCancelled ? nil : value
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.releaseArtworkWaiter(at: url, downloadID: download.id, waiterID: waiterID)
            }
        }
        guard generation == sessionGeneration else { return nil }
        if let data { artworkCache.store(data, for: url) }
        return data
    }

    private func releaseArtworkWaiter(at url: URL, downloadID: UUID, waiterID: UUID) {
        guard var download = artworkTasks[url], download.id == downloadID,
              download.waiters.remove(waiterID) != nil else { return }
        if download.waiters.isEmpty {
            let generation = UUID()
            download.cancelGeneration = generation
            artworkTasks[url] = download
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: Self.artworkRecycleGraceNanoseconds)
                self?.expireArtworkDownload(at: url, downloadID: downloadID, generation: generation)
            }
        } else {
            download.cancelGeneration = nil
            artworkTasks[url] = download
        }
    }

    private func markArtworkDownloadStarted(url: URL, downloadID: UUID) {
        guard var download = artworkTasks[url], download.id == downloadID else { return }
        download.started = true
        artworkTasks[url] = download
    }

    /// A cell that returns within the recycle grace joins this task. After that,
    /// a transfer that has already started is allowed to finish into the raw
    /// cache. One that is still waiting for a slot is cancelled, and only two
    /// off-screen transfers are kept.
    private func expireArtworkDownload(at url: URL, downloadID: UUID, generation: UUID) {
        guard let pending = artworkTasks[url], pending.id == downloadID,
              pending.cancelGeneration == generation, pending.waiters.isEmpty else { return }
        let cancel = artworkOrphans.detach(key: url, started: pending.started)
        for doomed in cancel {
            cancelArtworkDownload(at: doomed)
        }
#if DEBUG || ARTWORK_DIAGNOSTICS
        if pending.started && !cancel.contains(url) {
            ArtworkDiagnostics.record("download-retain asset=\(ArtworkDiagnostics.asset(url)) kind=\(ArtworkDiagnostics.kind(url))")
        }
#endif
    }

    private func cancelArtworkDownload(at url: URL) {
        guard let download = artworkTasks.removeValue(forKey: url) else { return }
        artworkOrphans.finish(url)
        download.task.cancel()
#if DEBUG || ARTWORK_DIAGNOSTICS
        ArtworkDiagnostics.record("download-cancel asset=\(ArtworkDiagnostics.asset(url)) kind=\(ArtworkDiagnostics.kind(url)) started=\(download.started)")
#endif
    }

    private func finishArtworkDownload(url: URL, downloadID: UUID) {
        artworkOrphans.finish(url)
        guard artworkTasks[url]?.id == downloadID else { return }
        artworkTasks[url] = nil
    }

    func seasons(for series: MediaItem) async throws -> [MediaItem] {
        try await seasons(seriesID: series.id)
    }

    /// Series-ID entry point so the in-player episode picker can load a show's
    /// seasons from a playing episode (which only carries `seriesID`).
    func seasons(seriesID: String) async throws -> [MediaItem] {
        guard let user, token != nil else { throw JellyfinAPIError.unauthorized }
        let client = makeClient()
        return try await client.seasons(seriesID: seriesID, userID: user.id).map { season in
            MediaItem(id: season.id, title: season.name,
                      subtitle: season.indexNumber.map { "Season \($0)" } ?? "Season",
                      kind: .series,
                      imageURL: season.imageTags?["Primary"].flatMap { client.imageURL(itemID: season.id, tag: $0) },
                      accent: "orange",
                      seasonNumber: season.indexNumber)
        }
    }

    func episodes(for series: MediaItem, season: MediaItem) async throws -> [MediaItem] {
        try await episodes(seriesID: series.id, seasonID: season.id)
    }

    func episodes(seriesID: String, seasonID: String) async throws -> [MediaItem] {
        guard let user, token != nil else { throw JellyfinAPIError.unauthorized }
        let client = makeClient()
        return try await client.episodes(seriesID: seriesID, seasonID: seasonID, userID: user.id).map { episode in
            mediaItem(from: episode, client: client)
        }
    }

    func playbackSource(for item: MediaItem) async throws -> PlaybackSource {
        guard let user, token != nil else { throw JellyfinAPIError.unauthorized }
        let client = makeClient()
        let result = try await client.playbackInfo(itemID: item.id, userID: user.id)
        return try PlaybackSource.select(from: result, client: client)
    }

    func nextUpEpisode(for series: MediaItem) -> MediaItem? {
        nextUpEpisodes.first(where: { $0.seriesID == series.id }) ?? resolvedNextUpBySeries[series.id]
    }

    /// On-demand resolution for featured series absent from the prefetched
    /// Next Up page. Results are cached so the carousel shows Play (or Details)
    /// from genuine availability instead of truncating the prefetch window.
    func resolveNextUpEpisode(for series: MediaItem) async -> MediaItem? {
        guard series.kind == .series else { return nextUpEpisode(for: series) }
        if let known = nextUpEpisode(for: series) { resolvedNextUpIdentifiers.insert(series.id); return known }
        guard !failedNextUpResolution.contains(series.id),
              !inFlightNextUpResolutions.contains(series.id) else { return nil }
        inFlightNextUpResolutions.insert(series.id)
        defer { inFlightNextUpResolutions.remove(series.id) }
        do {
            let fetched = try await fetchNextUpEpisode(for: series)
            if let fetched {
                resolvedNextUpBySeries[series.id] = fetched
                resolvedNextUpIdentifiers.insert(series.id)
            } else {
                failedNextUpResolution.insert(series.id)
            }
            return fetched
        } catch {
            failedNextUpResolution.insert(series.id)
            return nil
        }
    }

    func fetchNextUpEpisode(for series: MediaItem) async throws -> MediaItem? {
        guard let user, token != nil else { throw JellyfinAPIError.unauthorized }
        let client = makeClient()
        let page = try await client.nextUpItems(userID: user.id, seriesID: series.id, limit: 1)
        return page.items.first.map { mediaItem(from: $0, client: client) }
    }

    func nextEpisode(after episode: MediaItem) async -> MediaItem? {
        guard episode.kind == .episode, let seriesID = episode.seriesID else { return nil }
        if let next = nextUpEpisodes.first(where: { $0.seriesID == seriesID && $0.id != episode.id }) {
            return next
        }
        if let next = try? await fetchNextUpEpisode(for: episode) {
            if next.id != episode.id { return next }
        }
        guard let user, token != nil else { return nil }
        let client = makeClient()
        if let seasonNum = episode.seasonNumber, let epNum = episode.episodeNumber {
            if let seasons = try? await client.seasons(seriesID: seriesID, userID: user.id) {
                if let seasonItem = seasons.first(where: { $0.indexNumber == seasonNum }) {
                    if let eps = try? await client.episodes(seriesID: seriesID, seasonID: seasonItem.id, userID: user.id) {
                        let sortedEps = eps.sorted(by: { ($0.indexNumber ?? 0) < ($1.indexNumber ?? 0) })
                        if let nextInSeason = sortedEps.first(where: { ($0.indexNumber ?? 0) > epNum }) {
                            return mediaItem(from: nextInSeason, client: client)
                        }
                    }
                }
                if let nextSeasonItem = seasons.first(where: { ($0.indexNumber ?? 0) > seasonNum }) {
                    if let eps = try? await client.episodes(seriesID: seriesID, seasonID: nextSeasonItem.id, userID: user.id) {
                        let sortedEps = eps.sorted(by: { ($0.indexNumber ?? 0) < ($1.indexNumber ?? 0) })
                        if let firstInNext = sortedEps.first {
                            return mediaItem(from: firstInNext, client: client)
                        }
                    }
                }
            }
        }
        return nil
    }

    func refreshLibraries() async {
        guard isAuthenticated, !isLoading else { return }
        isLoading = true; errorMessage = nil
        defer { isLoading = false }
        await loadLibraries(generation: sessionGeneration)
    }

    private func loadLibraries(generation: Int) async {
        guard let user else { return }
        let client = makeClient()
        movieQueryGeneration += 1; showQueryGeneration += 1
        movieQuerySignature = "Title||All"; showQuerySignature = "Title||All"
        isLoadingMoreMovies = false; isLoadingMoreShows = false
        let movieGeneration = movieQueryGeneration
        let showGeneration = showQueryGeneration
        discoveryGeneration += 1
        let requestGeneration = discoveryGeneration
        var pages: [DiscoveryKind: JellyfinItemsPage] = [:]
        // The first group can show Home content without waiting for library
        // metadata, and every request after it shares the same four-slot cap.
        let requests: [StartupRequest] = [
            .serverInfo, .discovery(.recentMovies), .movies, .shows,
            .discovery(.continueWatching), .discovery(.recentEpisodes),
            .discovery(.favorites), .discovery(.nextUp), .discovery(.unwatched),
            .libraries, .genres
        ]
        await withTaskGroup(of: StartupResult.self) { group in
            for request in requests.prefix(4) {
                group.addTask { await request.perform(client: client, userID: user.id) }
            }
            var nextRequest = 4
            for await result in group {
                guard generation == sessionGeneration,
                      requestGeneration == discoveryGeneration,
                      !Task.isCancelled else {
                    group.cancelAll()
                    break
                }
                switch result {
                case .serverInfo(let info): serverInfo = info
                case .libraries(let views):
                    libraries = views.map { MediaLibrary(id: $0.id, name: $0.name, collectionType: $0.collectionType, itemCount: nil) }
                case .movies(let page):
                    if movieGeneration == movieQueryGeneration {
                        movies = page.items.map { mediaItem(from: $0, client: client) }
                        movieTotal = page.totalCount
                        availableMovieGenres = Array(Set(movies.flatMap(\.genres))).sorted()
                    }
                case .shows(let page):
                    if showGeneration == showQueryGeneration {
                        shows = page.items.map { mediaItem(from: $0, client: client) }
                        showTotal = page.totalCount
                    }
                case .discovery(let kind, let page):
                    pages[kind] = page
                    publishDiscoveryPages(pages, client: client)
                case .genres(let genres): availableMovieGenres = genres.sorted()
                case .failure(let message):
                    if errorMessage == nil { errorMessage = message }
                case .unauthorized:
                    group.cancelAll()
                    logout()
                    errorMessage = "Your Silo session expired. Sign in again."
                }
                guard generation == sessionGeneration else { break }
                if nextRequest < requests.count {
                    let request = requests[nextRequest]
                    nextRequest += 1
                    group.addTask { await request.perform(client: client, userID: user.id) }
                }
            }
        }
    }

    func loadLibraryPage(kind: MediaKind, sort: LibrarySort, genre: String?,
                         watchFilter: LibraryWatchFilter, reset: Bool) async {
        guard let user, token != nil, kind == .movie || kind == .series else { return }
        let signature = "\(sort.rawValue)|\(genre ?? "")|\(watchFilter.rawValue)"
        let isMovie = kind == .movie
        if reset {
            if isMovie, signature == movieQuerySignature, !movies.isEmpty { return }
            if !isMovie, signature == showQuerySignature, !shows.isEmpty { return }
            // The startup request for the default sort is already in flight.
            if (isLoading || pendingSessionRestore) && signature == "Title||All" { return }
            if isMovie {
                movieQueryGeneration += 1; movies = []; movieTotal = 0
                movieQuerySignature = signature; isLoadingMoreMovies = false
            } else {
                showQueryGeneration += 1; shows = []; showTotal = 0
                showQuerySignature = signature; isLoadingMoreShows = false
            }
        }
        if isMovie {
            guard !isLoadingMoreMovies, movies.count < movieTotal || reset else { return }
            isLoadingMoreMovies = true
        } else {
            guard !isLoadingMoreShows, shows.count < showTotal || reset else { return }
            isLoadingMoreShows = true
        }
        let queryGeneration = isMovie ? movieQueryGeneration : showQueryGeneration
        let session = sessionGeneration
        let start = isMovie ? movies.count : shows.count
        defer {
            if isMovie, queryGeneration == movieQueryGeneration { isLoadingMoreMovies = false }
            if !isMovie, queryGeneration == showQueryGeneration { isLoadingMoreShows = false }
        }
        do {
            let client = makeClient()
            let page = try await client.itemPage(userID: user.id, types: isMovie ? "Movie" : "Series",
                                                 startIndex: start, sortBy: sort.serverKey,
                                                 sortOrder: sort.serverOrder, genre: genre,
                                                 isPlayed: watchFilter.isPlayed)
            guard session == sessionGeneration,
                  queryGeneration == (isMovie ? movieQueryGeneration : showQueryGeneration) else { return }
            let mapped = page.items.map { mediaItem(from: $0, client: client) }
            if isMovie { movies += mapped; movieTotal = page.totalCount }
            else { shows += mapped; showTotal = page.totalCount }
        } catch {
            guard session == sessionGeneration else { return }
            errorMessage = error.localizedDescription
        }
    }

    func search(query: String, startIndex: Int = 0) async throws -> MediaSearchPage {
        guard let user, token != nil else { throw JellyfinAPIError.unauthorized }
        let client = makeClient()
        let page = try await client.itemPage(userID: user.id, types: "Movie,Series",
                                             startIndex: startIndex, searchTerm: query)
        return MediaSearchPage(items: page.items.map { mediaItem(from: $0, client: client) },
                               totalCount: page.totalCount)
    }

    private func publishDiscoveryPages(_ pages: [DiscoveryKind: JellyfinItemsPage], client: JellyfinAPIClient) {
        var seen = Set<String>()
        featuredItem = nil
        nextUpEpisodes = pages[.nextUp]?.items.map { mediaItem(from: $0, client: client) } ?? []
        let recentMovieItems = pages[.recentMovies]?.items.map { mediaItem(from: $0, client: client) } ?? []
        let recentEpisodeItems = pages[.recentEpisodes]?.items.map { mediaItem(from: $0, client: client) } ?? []
        let favoriteItems = pages[.favorites]?.items.map { mediaItem(from: $0, client: client) } ?? []
        let unwatchedItems = pages[.unwatched]?.items.map { mediaItem(from: $0, client: client) } ?? []
        featuredItems = FeaturedTitleSelector.select(
            sources: [recentMovieItems, favoriteItems, unwatchedItems, recentEpisodeItems])
        if let featured = pages[.recentMovies]?.items.first ?? pages[.recentEpisodes]?.items.first {
            featuredItem = mediaItem(from: featured, client: client)
            seen.insert(featured.id)
        }
        discoveryRows = DiscoveryKind.allCases.filter { $0 != .nextUp }.compactMap { kind in
            guard let page = pages[kind] else { return nil }
            let items = page.items.map { mediaItem(from: $0, client: client) }
                .filter { seen.insert($0.id).inserted }
            guard !items.isEmpty else { return nil }
            return DiscoveryRow(kind: kind, items: items,
                                hasMore: page.items.count < page.totalCount,
                                nextStartIndex: page.items.count)
        }
    }

    func loadMoreDiscovery(_ kind: DiscoveryKind) async {
        guard let index = discoveryRows.firstIndex(where: { $0.kind == kind }),
              discoveryRows[index].hasMore, !discoveryRows[index].isLoadingMore,
              let user, token != nil else { return }
        discoveryRows[index].isLoadingMore = true
        let start = discoveryRows[index].nextStartIndex
        let session = sessionGeneration
        let generation = discoveryGeneration
        let client = makeClient()
        defer {
            if generation == discoveryGeneration,
               let index = discoveryRows.firstIndex(where: { $0.kind == kind }) {
                discoveryRows[index].isLoadingMore = false
            }
        }
        guard let page = try? await client.discoveryPage(kind, userID: user.id, startIndex: start),
              session == sessionGeneration, generation == discoveryGeneration,
              let currentIndex = discoveryRows.firstIndex(where: { $0.kind == kind }) else { return }
        var seen = Set(discoveryRows.flatMap(\.items).map(\.id))
        let newItems = page.items.map { mediaItem(from: $0, client: client) }
            .filter { seen.insert($0.id).inserted }
        discoveryRows[currentIndex].items += newItems
        discoveryRows[currentIndex].nextStartIndex += page.items.count
        discoveryRows[currentIndex].hasMore = page.items.count > 0 &&
            discoveryRows[currentIndex].nextStartIndex < page.totalCount
    }

    /// External IDs of the whole library for one type, read through the
    /// authenticated catalog (movies and series are indexed separately). Pages are
    /// bounded; the returned flag says whether the catalog was read in full.
    func providerIndex(for type: String) async -> (index: LibraryProviderIndex, complete: Bool)? {
        guard let user, token != nil else { return nil }
        let client = makeClient()
        var index = LibraryProviderIndex()
        let pageSize = 500, maxPages = 20
        var start = 0
        for _ in 0..<maxPages {
            guard let page = try? await client.providerIDPage(userID: user.id, type: type, startIndex: start, limit: pageSize)
            else { return index.itemCount > 0 ? (index, false) : nil }
            for item in page.items { index.add(itemID: item.id, providerIDs: item.providerIds) }
            start += page.items.count
            if page.items.isEmpty || start >= page.totalCount { return (index, true) }
        }
        return (index, false)
    }

    /// The full library item for a matched ID, in the shape the detail page expects.
    func libraryItem(id: String) async -> MediaItem? {
        guard let user, token != nil else { return nil }
        let client = makeClient()
        guard let item = try? await client.item(userID: user.id, itemID: id) else { return nil }
        return mediaItem(from: item, client: client)
    }

    private func makeClient() -> JellyfinAPIClient {
        JellyfinAPIClient(serverURL: serverURL, accessToken: token, session: httpSession)
    }

    private func mediaItem(from item: JellyfinItem, client: JellyfinAPIClient) -> MediaItem {
        let kind: MediaKind = item.type == "Episode" ? .episode : item.type == "Movie" ? .movie : .series
        let year = item.premiereDate.flatMap { Int($0.prefix(4)) }
        let minutes = item.runTimeTicks.map { Int($0 / 600_000_000) }
        let subtitle: String
        if kind == .episode {
            let episode = item.indexNumber.map { "E\($0)" } ?? "Episode"
            let season = item.parentIndexNumber.map { "S\($0)" } ?? ""
            subtitle = [item.seriesName, season + episode].compactMap { $0 }.joined(separator: " · ")
        } else {
            subtitle = [year.map(String.init), minutes.map { "\($0)m" }].compactMap { $0 }.joined(separator: " · ")
        }
        let primaryTag = item.imageTags?["Primary"]
        let backdrop = item.backdropImageTags?.first.flatMap { client.backdropURL(itemID: item.id, tag: $0) }
        let thumb = item.imageTags?["Thumb"].flatMap { client.thumbURL(itemID: item.id, tag: $0) }
        let logo = item.imageTags?["Logo"].flatMap { client.logoURL(itemID: item.id, tag: $0) }
        let cast = (item.people ?? []).filter { $0.type == nil || $0.type == "Actor" }.prefix(12).map { person in
            MediaCastMember(id: person.id ?? "\(item.id)-\(person.name)", name: person.name, role: person.role,
                            imageURL: person.id.flatMap { client.personImageURL(personID: $0, tag: person.primaryImageTag) })
        }
        return MediaItem(id: item.id, title: item.name, subtitle: subtitle, kind: kind,
                         imageURL: primaryTag.flatMap { client.imageURL(itemID: item.id, tag: $0) },
                         backdropURL: backdrop, thumbURL: thumb,
                         logoURL: logo,
                         accent: kind == .movie ? "purple" : "orange", overview: item.overview,
                         year: year, genres: item.genres ?? [], runtimeMinutes: minutes,
                         dateCreated: item.dateCreated, rating: item.communityRating,
                         isPlayed: item.userData?.played ?? false, isFavorite: item.userData?.isFavorite ?? false,
                         resumePositionTicks: item.userData?.playbackPositionTicks ?? 0,
                         seriesName: item.seriesName, seriesID: item.seriesID,
                         seasonNumber: item.parentIndexNumber, episodeNumber: item.indexNumber,
                         unplayedItemCount: item.userData?.unplayedItemCount, cast: Array(cast))
    }

    deinit {
        if let memoryWarningObserver {
            NotificationCenter.default.removeObserver(memoryWarningObserver)
        }
    }
}

/// Raw downloaded bytes. The cost limit and a memory warning can drop entries.
/// Backgrounding does not.
@MainActor
private final class RawArtworkCache {
    private var budget: ArtworkMemoryBudget<URL>
    private var bytes: [URL: Data] = [:]

    init(limit: Int) {
        budget = ArtworkMemoryBudget(limit: limit)
    }

    func contains(_ url: URL) -> Bool { bytes[url] != nil }

    func data(for url: URL) -> Data? {
        guard let data = bytes[url] else { return nil }
        budget.touch(url)
        return data
    }

    func store(_ data: Data, for url: URL) {
        let evicted = budget.store(key: url, cost: data.count)
        for item in evicted { bytes[item.key] = nil }
        if budget.contains(url) {
            bytes[url] = data
        } else {
            bytes[url] = nil
        }
    }

    func removeAll() {
        bytes.removeAll()
        _ = budget.removeAll()
    }
}

private enum StartupRequest {
    case serverInfo, libraries, movies, shows, discovery(DiscoveryKind), genres

    func perform(client: JellyfinAPIClient, userID: String) async -> StartupResult {
        do {
            switch self {
            case .serverInfo: return .serverInfo(try await client.serverInfo())
            case .libraries: return .libraries(try await client.libraries(userID: userID))
            case .movies: return .movies(try await client.itemPage(userID: userID, types: "Movie"))
            case .shows: return .shows(try await client.itemPage(userID: userID, types: "Series"))
            case .discovery(let kind):
                return .discovery(kind, try await client.discoveryPage(kind, userID: userID))
            case .genres: return .genres(try await client.genres(userID: userID))
            }
        } catch JellyfinAPIError.unauthorized {
            return .unauthorized
        } catch {
            return .failure(error.localizedDescription)
        }
    }
}

private enum StartupResult {
    case serverInfo(JellyfinServerInfo)
    case libraries([JellyfinItem])
    case movies(JellyfinItemsPage)
    case shows(JellyfinItemsPage)
    case discovery(DiscoveryKind, JellyfinItemsPage)
    case genres([String])
    case failure(String)
    case unauthorized
}
