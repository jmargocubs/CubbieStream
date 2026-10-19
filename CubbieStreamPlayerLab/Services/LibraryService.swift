import Foundation
import Observation
import OSLog
import UIKit

@MainActor
@Observable
final class LibraryService {
    private static let migrationLog = Logger(subsystem: "com.cubbiestream.app", category: "ConnectionMigration")
    private static let trendingLog = Logger(subsystem: "com.cubbiestream.app", category: "TrendingPerformance")
    var serverURL = URL(string: "https://jellyfin.jmargocubs.us")!
    private(set) var serverInfo: MediaServerInfo?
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
    private(set) var user: MediaServerUser?
    private(set) var isLoading = false
    private(set) var isAuthenticated = false
    private(set) var errorMessage: String?
    private var token: String?
    private let keychain: any SessionStorage
    private let connectionStore: ConnectionStore?
    private(set) var connectionMigrationFailed = false
    private let adapter: any MediaServerAdapter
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
    /// Trending-title availability answers and complete catalog indexes, keyed by session scope.
    @ObservationIgnored private var trendingCache = TrendingAvailabilityCache()
    /// One shared catalog read per (scope, kind). A details view going away does not cancel it.
    @ObservationIgnored private var catalogIndexTasks: [String: (id: UUID, task: Task<CatalogIndex?, Never>)] = [:]
    typealias CatalogIndex = (index: LibraryProviderIndex, complete: Bool)
    /// Bumped whenever availability is reset (logout, library refresh). A details view keys its
    /// check on it, so a reset that interrupts a check makes the view ask again, not show a failure.
    private(set) var trendingGeneration = 0

    var artworkScope: String { "\(artworkInstanceID)|\(sessionGeneration)|\(user?.id ?? "")|\(serverURL.absoluteString)" }

    private var currentSession: MediaServerSession? {
        guard let user, let token else { return nil }
        return MediaServerSession(serverURL: serverURL, userID: user.id,
                                  userName: user.name, credential: token)
    }

    init(keychain: any SessionStorage = KeychainStore(), session: URLSession = .shared,
         connectionStore suppliedConnectionStore: ConnectionStore? = nil,
         adapter suppliedAdapter: (any MediaServerAdapter)? = nil) {
        self.keychain = keychain
        self.adapter = suppliedAdapter ?? SiloMediaServerAdapter(session: session)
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
        let restored = (connectionStore?.activeSiloCredential() ?? saved).flatMap(adapter.restoreSession(from:))
        if let restored {
            serverURL = restored.serverURL; token = restored.credential
            user = MediaServerUser(id: restored.userID, name: restored.userName); isAuthenticated = true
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
            let authenticated = try await adapter.authenticate(serverURL: serverURL, username: username, password: password)
            sessionGeneration += 1
            pendingSessionRestore = false
            token = authenticated.credential
            user = MediaServerUser(id: authenticated.userID, name: authenticated.userName)
            isAuthenticated = true
            let saved = try adapter.storedCredential(for: authenticated)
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
        resetTrendingAvailability()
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
            guard let context = currentSession else { return nil }
            let adapter = adapter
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
                let data = try? await adapter.artworkData(session: context, at: url)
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
        guard let context = currentSession else { throw MediaServerError.unauthorized }
        return try await adapter.seasons(session: context, seriesID: seriesID)
    }

    func episodes(for series: MediaItem, season: MediaItem) async throws -> [MediaItem] {
        try await episodes(seriesID: series.id, seasonID: season.id)
    }

    func episodes(seriesID: String, seasonID: String) async throws -> [MediaItem] {
        guard let context = currentSession else { throw MediaServerError.unauthorized }
        return try await adapter.episodes(session: context, seriesID: seriesID, seasonID: seasonID)
    }

    func playbackSource(for item: MediaItem) async throws -> PlaybackSource {
        guard let context = currentSession else { throw MediaServerError.unauthorized }
        return try await adapter.playbackSource(session: context, itemID: item.id)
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
        guard let context = currentSession else { throw MediaServerError.unauthorized }
        let page = try await adapter.nextUpPage(session: context, seriesID: series.id, limit: 1)
        return page.items.first
    }

    func nextEpisode(after episode: MediaItem) async -> MediaItem? {
        guard episode.kind == .episode, let seriesID = episode.seriesID else { return nil }
        if let next = nextUpEpisodes.first(where: { $0.seriesID == seriesID && $0.id != episode.id }) {
            return next
        }
        if let next = try? await fetchNextUpEpisode(for: episode) {
            if next.id != episode.id { return next }
        }
        guard let context = currentSession else { return nil }
        if let seasonNum = episode.seasonNumber, let epNum = episode.episodeNumber {
            if let seasons = try? await adapter.seasons(session: context, seriesID: seriesID) {
                if let seasonItem = seasons.first(where: { $0.seasonNumber == seasonNum }) {
                    if let eps = try? await adapter.episodes(session: context, seriesID: seriesID, seasonID: seasonItem.id) {
                        let sortedEps = eps.sorted(by: { ($0.episodeNumber ?? 0) < ($1.episodeNumber ?? 0) })
                        if let nextInSeason = sortedEps.first(where: { ($0.episodeNumber ?? 0) > epNum }) {
                            return nextInSeason
                        }
                    }
                }
                if let nextSeasonItem = seasons.first(where: { ($0.seasonNumber ?? 0) > seasonNum }) {
                    if let eps = try? await adapter.episodes(session: context, seriesID: seriesID, seasonID: nextSeasonItem.id) {
                        let sortedEps = eps.sorted(by: { ($0.episodeNumber ?? 0) < ($1.episodeNumber ?? 0) })
                        if let firstInNext = sortedEps.first {
                            return firstInNext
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
        resetTrendingAvailability()
        await loadLibraries(generation: sessionGeneration)
    }

    private func loadLibraries(generation: Int) async {
        guard let context = currentSession else { return }
        let adapter = adapter
        movieQueryGeneration += 1; showQueryGeneration += 1
        movieQuerySignature = "Title||All"; showQuerySignature = "Title||All"
        isLoadingMoreMovies = false; isLoadingMoreShows = false
        let movieGeneration = movieQueryGeneration
        let showGeneration = showQueryGeneration
        discoveryGeneration += 1
        let requestGeneration = discoveryGeneration
        var pages: [DiscoveryKind: MediaServerPage] = [:]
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
                group.addTask { await request.perform(adapter: adapter, session: context) }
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
                case .libraries(let views): libraries = views
                case .movies(let page):
                    if movieGeneration == movieQueryGeneration {
                        movies = page.items
                        movieTotal = page.totalCount
                        availableMovieGenres = Array(Set(movies.flatMap(\.genres))).sorted()
                    }
                case .shows(let page):
                    if showGeneration == showQueryGeneration {
                        shows = page.items
                        showTotal = page.totalCount
                    }
                case .discovery(let kind, let page):
                    pages[kind] = page
                    publishDiscoveryPages(pages)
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
                    group.addTask { await request.perform(adapter: adapter, session: context) }
                }
            }
        }
    }

    func loadLibraryPage(kind: MediaKind, sort: LibrarySort, genre: String?,
                         watchFilter: LibraryWatchFilter, reset: Bool) async {
        guard let context = currentSession, kind == .movie || kind == .series else { return }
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
            let page = try await adapter.libraryPage(session: context, kind: kind, startIndex: start,
                                                      sort: sort, genre: genre, watchFilter: watchFilter)
            guard session == sessionGeneration,
                  queryGeneration == (isMovie ? movieQueryGeneration : showQueryGeneration) else { return }
            if isMovie { movies += page.items; movieTotal = page.totalCount }
            else { shows += page.items; showTotal = page.totalCount }
        } catch {
            guard session == sessionGeneration else { return }
            errorMessage = error.localizedDescription
        }
    }

    func search(query: String, startIndex: Int = 0) async throws -> MediaSearchPage {
        guard let context = currentSession else { throw MediaServerError.unauthorized }
        let page = try await adapter.search(session: context, query: query, startIndex: startIndex)
        return MediaSearchPage(items: page.items, totalCount: page.totalCount)
    }

    private func publishDiscoveryPages(_ pages: [DiscoveryKind: MediaServerPage]) {
        var seen = Set<String>()
        featuredItem = nil
        nextUpEpisodes = pages[.nextUp]?.items ?? []
        let recentMovieItems = pages[.recentMovies]?.items ?? []
        let recentEpisodeItems = pages[.recentEpisodes]?.items ?? []
        let favoriteItems = pages[.favorites]?.items ?? []
        let unwatchedItems = pages[.unwatched]?.items ?? []
        featuredItems = FeaturedTitleSelector.select(
            sources: [recentMovieItems, favoriteItems, unwatchedItems, recentEpisodeItems])
        if let featured = pages[.recentMovies]?.items.first ?? pages[.recentEpisodes]?.items.first {
            featuredItem = featured
            seen.insert(featured.id)
        }
        discoveryRows = DiscoveryKind.allCases.filter { $0 != .nextUp }.compactMap { kind in
            guard let page = pages[kind] else { return nil }
            let items = page.items.filter { seen.insert($0.id).inserted }
            guard !items.isEmpty else { return nil }
            return DiscoveryRow(kind: kind, items: items,
                                hasMore: page.items.count < page.totalCount,
                                nextStartIndex: page.items.count)
        }
    }

    func loadMoreDiscovery(_ kind: DiscoveryKind) async {
        guard let index = discoveryRows.firstIndex(where: { $0.kind == kind }),
              discoveryRows[index].hasMore, !discoveryRows[index].isLoadingMore,
              let context = currentSession else { return }
        discoveryRows[index].isLoadingMore = true
        let start = discoveryRows[index].nextStartIndex
        let session = sessionGeneration
        let generation = discoveryGeneration
        defer {
            if generation == discoveryGeneration,
               let index = discoveryRows.firstIndex(where: { $0.kind == kind }) {
                discoveryRows[index].isLoadingMore = false
            }
        }
        guard let page = try? await adapter.discoveryPage(session: context, kind: kind, startIndex: start),
              session == sessionGeneration, generation == discoveryGeneration,
              let currentIndex = discoveryRows.firstIndex(where: { $0.kind == kind }) else { return }
        var seen = Set(discoveryRows.flatMap(\.items).map(\.id))
        let newItems = page.items.filter { seen.insert($0.id).inserted }
        discoveryRows[currentIndex].items += newItems
        discoveryRows[currentIndex].nextStartIndex += page.items.count
        discoveryRows[currentIndex].hasMore = page.items.count > 0 &&
            discoveryRows[currentIndex].nextStartIndex < page.totalCount
    }

    /// External IDs of the whole library for one type, read through the
    /// authenticated catalog (movies and series are indexed separately). Pages are
    /// bounded; the returned flag says whether the catalog was read in full.
    func providerIndex(for kind: MediaKind) async -> (index: LibraryProviderIndex, complete: Bool)? {
        guard let context = currentSession else { return nil }
        var index = LibraryProviderIndex()
        let pageSize = 500, maxPages = 20
        var start = 0
        for _ in 0..<maxPages {
            guard let page = try? await adapter.providerIDPage(session: context, kind: kind,
                                                                startIndex: start, limit: pageSize)
            else { return index.itemCount > 0 ? (index, false) : nil }
            for item in page.items { index.add(itemID: item.itemID, providerIDs: item.ids) }
            start += page.items.count
            if page.items.isEmpty || start >= page.totalCount { return (index, true) }
        }
        return (index, false)
    }

    // MARK: Trending availability

    /// Cancels in-flight catalog reads and forgets every availability answer and index.
    private func resetTrendingAvailability() {
        catalogIndexTasks.values.forEach { $0.task.cancel() }
        catalogIndexTasks.removeAll()
        trendingCache.removeAll()
        trendingGeneration += 1
    }

    /// Whether a trending title is on the active server, by exact TMDB ID in the matching kind's
    /// catalog and nothing else. The session is captured before the first suspension and compared
    /// after every one, so an answer for one server is never returned for another; a mismatch
    /// reports `.pending` and the caller asks again under the new scope.
    func trendingAvailability(for title: TrendingTitle) async -> TrendingAvailability {
        let scope = artworkScope
        let generation = trendingGeneration
        guard isAuthenticated, title.isValid, let context = currentSession else { return .failed }
        if let known = trendingCache.answer(scope: scope, title: title) { return known }
        guard let catalog = await catalogIndex(for: title.kind, scope: scope, context: context) else {
            // A read cancelled by a reset or a scope change is not a failure: ask again.
            return scope == artworkScope && generation == trendingGeneration ? .failed : .pending
        }
        guard scope == artworkScope, generation == trendingGeneration else { return .pending }
        let result: TrendingAvailability
        let matchStarted = DispatchTime.now().uptimeNanoseconds
        let match = TrendingMatch.resolve(tmdbID: title.tmdbID, in: catalog.index, complete: catalog.complete)
        Self.trendingLog.info("match_resolution kind=\(title.kind.rawValue, privacy: .public) complete=\(catalog.complete, privacy: .public) ms=\(Self.elapsedMilliseconds(since: matchStarted), privacy: .public)")
        switch match {
        case .notFound: result = .unavailable
        case .unconfirmed: result = .failed
        case .ambiguous: result = .ambiguous
        case .match(let itemID):
            // The index is the only link to a library item. MediaItem carries no provider IDs, so
            // the re-read can confirm the ID and kind but never substitutes for the TMDB match.
            guard let item = try? await adapter.item(session: context, id: itemID) else {
                return scope == artworkScope && generation == trendingGeneration ? .failed : .pending
            }
            guard scope == artworkScope, generation == trendingGeneration else { return .pending }
            guard item.id == itemID, item.kind == title.kind.libraryKind else { return .failed }
            result = .available(ConfirmedLibraryTitle(item: item, scope: scope))
        }
        guard generation == trendingGeneration else { return .pending }
        trendingCache.store(result, scope: scope, title: title)
        return result
    }

    /// Checks both trending rows ahead of a tap, with a small cap on confirmed-item requests.
    func warmTrendingAvailability(for titles: [TrendingTitle]) async {
        let pending = titles.filter { $0.isValid && ( $0.kind == .tv || $0.kind == .movie ) }
        await withTaskGroup(of: Void.self) { group in
            var next = 0
            for _ in 0..<min(3, pending.count) {
                let title = pending[next]; next += 1
                group.addTask { _ = await self.trendingAvailability(for: title) }
            }
            while await group.next() != nil {
                guard !Task.isCancelled else { group.cancelAll(); return }
                if next < pending.count {
                    let title = pending[next]; next += 1
                    group.addTask { _ = await self.trendingAvailability(for: title) }
                }
            }
        }
    }

    /// A settled answer already known for the active session, without any request. It lets a
    /// details screen open directly in its final state for a title checked before.
    func knownTrendingAvailability(for title: TrendingTitle) -> TrendingAvailability? {
        guard isAuthenticated, title.isValid else { return nil }
        return trendingCache.answer(scope: artworkScope, title: title)
    }

    private func catalogIndex(for kind: TrendingKind, scope: String, context: MediaServerSession) async -> CatalogIndex? {
        if let cached = trendingCache.index(scope: scope, kind: kind) { return cached }
        let key = "\(scope)|\(kind.rawValue)"
        if let running = catalogIndexTasks[key] { return await running.task.value }
        let adapter = adapter
        let id = UUID()
        let task = Task<CatalogIndex?, Never> { @MainActor [weak self] in
            let result = await Self.readCatalog(adapter: adapter, context: context, kind: kind.libraryKind)
            guard let self else { return result }
            // Only this task's own entry is cleared, and a read cancelled by a reset stores nothing,
            // so a stale index can never outlive the reset that cancelled it.
            if self.catalogIndexTasks[key]?.id == id { self.catalogIndexTasks[key] = nil }
            guard !Task.isCancelled else { return nil }
            if let result, scope == self.artworkScope {
                self.trendingCache.store(index: result.index, complete: result.complete, scope: scope, kind: kind)
            }
            return result
        }
        catalogIndexTasks[key] = (id, task)
        return await task.value
    }

    /// Reads up to 20 pages of 500, preserving any partial index after an incomplete read.
    nonisolated private static func readCatalog(adapter: any MediaServerAdapter, context: MediaServerSession,
                                                kind: MediaKind) async -> CatalogIndex? {
        var index = LibraryProviderIndex()
        let pageSize = 500, maxPages = 20
        var start = 0
        let loadStarted = DispatchTime.now().uptimeNanoseconds
        var complete = false
        for _ in 0..<maxPages {
            if Task.isCancelled { break }
            let pageStarted = DispatchTime.now().uptimeNanoseconds
            guard let page = try? await adapter.providerIDPage(session: context, kind: kind,
                                                                startIndex: start, limit: pageSize)
            else { break }
            Self.trendingLog.info("catalog_load_page kind=\(kind.rawValue, privacy: .public) ms=\(elapsedMilliseconds(since: pageStarted), privacy: .public)")
            let buildStarted = DispatchTime.now().uptimeNanoseconds
            for item in page.items { index.add(itemID: item.itemID, providerIDs: item.ids) }
            Self.trendingLog.info("catalog_index_build kind=\(kind.rawValue, privacy: .public) items=\(page.items.count, privacy: .public) ms=\(elapsedMilliseconds(since: buildStarted), privacy: .public)")
            start += page.items.count
            if page.items.isEmpty || start >= page.totalCount { complete = true; break }
        }
        guard !Task.isCancelled else { return nil }
        Self.trendingLog.info("catalog_load_total kind=\(kind.rawValue, privacy: .public) pages_items=\(start, privacy: .public) complete=\(complete, privacy: .public) ms=\(elapsedMilliseconds(since: loadStarted), privacy: .public)")
        return (index, complete)
    }

    nonisolated private static func elapsedMilliseconds(since start: UInt64) -> Int {
        Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
    }

    /// The full library item for a matched ID, in the shape the detail page expects.
    func libraryItem(id: String) async -> MediaItem? {
        guard let context = currentSession else { return nil }
        return try? await adapter.item(session: context, id: id)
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

    func perform(adapter: any MediaServerAdapter, session: MediaServerSession) async -> StartupResult {
        do {
            switch self {
            case .serverInfo: return .serverInfo(try await adapter.serverInfo(session: session))
            case .libraries: return .libraries(try await adapter.libraries(session: session))
            case .movies:
                return .movies(try await adapter.libraryPage(session: session, kind: .movie, startIndex: 0,
                                                              sort: .title, genre: nil, watchFilter: .all))
            case .shows:
                return .shows(try await adapter.libraryPage(session: session, kind: .series, startIndex: 0,
                                                             sort: .title, genre: nil, watchFilter: .all))
            case .discovery(let kind):
                return .discovery(kind, try await adapter.discoveryPage(session: session, kind: kind, startIndex: 0))
            case .genres: return .genres(try await adapter.genres(session: session))
            }
        } catch {
            return adapter.isAuthenticationFailure(error) ? .unauthorized : .failure(error.localizedDescription)
        }
    }
}

private enum StartupResult {
    case serverInfo(MediaServerInfo)
    case libraries([MediaLibrary])
    case movies(MediaServerPage)
    case shows(MediaServerPage)
    case discovery(DiscoveryKind, MediaServerPage)
    case genres([String])
    case failure(String)
    case unauthorized
}
