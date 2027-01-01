import Foundation
import Observation
import OSLog
import UIKit

@MainActor enum PlaybackStartupTrace {
    private static let logger = Logger(subsystem: "com.cubbiestream.app", category: "PlaybackStartup")
    private static var tappedAt: UInt64?
    /// Starts a trace. Every playback start resolves its source through
    /// `LibraryService.playbackSource(for:)`, which calls this, so all entry points are covered.
    /// Last playback phase, persisted so a hard crash during startup still
    /// leaves a breadcrumb readable in Settings → Diagnostics after relaunch.
    static var lastPhase: String? {
        UserDefaults.standard.string(forKey: "hayreel.playback.lastPhase")
    }
    private static func persist(_ phase: String) {
        UserDefaults.standard.set("\(phase) @ \(Date().formatted(date: .abbreviated, time: .standard))",
                                  forKey: "hayreel.playback.lastPhase")
    }
    static func begin(itemKind: String) {
        persist("playback_tap:\(itemKind)")
        tappedAt = DispatchTime.now().uptimeNanoseconds
        logger.info("phase=playback_tap kind=\(itemKind, privacy: .public) since_tap_ms=0")
    }
    static func event(_ name: String, milliseconds: Int? = nil) {
        persist(name)
        let total = tappedAt.map { Int((DispatchTime.now().uptimeNanoseconds - $0) / 1_000_000) } ?? 0
        if let milliseconds { logger.info("phase=\(name, privacy: .public) phase_ms=\(milliseconds, privacy: .public) since_tap_ms=\(total, privacy: .public)") }
        else { logger.info("phase=\(name, privacy: .public) since_tap_ms=\(total, privacy: .public)") }
    }
    static func playbackInfoFinished(milliseconds: Int, cached: Bool) {
        let total = tappedAt.map { Int((DispatchTime.now().uptimeNanoseconds - $0) / 1_000_000) } ?? 0
        logger.info("phase=playback_info_complete phase_ms=\(milliseconds, privacy: .public) since_tap_ms=\(total, privacy: .public) cached=\(cached, privacy: .public)")
    }
}

@MainActor
@Observable
final class LibraryService {
    private static let migrationLog = Logger(subsystem: "com.cubbiestream.app", category: "ConnectionMigration")
    private static let trendingLog = Logger(subsystem: "com.cubbiestream.app", category: "TrendingPerformance")
    private static let segmentLog = Logger(subsystem: "com.cubbiestream.app", category: "MediaSegments")
    /// Set by the connect screen before `login`. Placeholder until a connection is chosen.
    var serverURL = URL(string: "https://server.invalid")!
    /// The saved connection this service is bound to. Nil until a sign-in succeeds.
    private(set) var connectionID: String?
    /// Name and existing connection used by the next successful `login`.
    var pendingConnectionName = ""
    var reauthenticatingConnectionID: String?
    /// Called after a successful sign-in has been saved, so profiles can link the account.
    @ObservationIgnored var onAuthenticated: ((SavedConnection, MediaServerUser) -> Void)?
    @ObservationIgnored var onJellyfinCredentialRevoked: ((String) -> Void)?
    var provider: MediaServerProvider { adapter.provider }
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
    /// Parent-series TMDB IDs for episode artwork, keyed by session scope and series ID.
    @ObservationIgnored private var seriesTMDBIDs: [String: Int] = [:]
    @ObservationIgnored private var pendingSeriesTMDBIDs: [String: Task<Int?, Never>] = [:]
    /// Featured-series Next Up resolved beyond the prefetched page, tracked as
    /// observable state so carousel buttons update once resolution lands.
    private(set) var resolvedNextUpBySeries: [String: MediaItem] = [:]
    private(set) var resolvedNextUpIdentifiers = Set<String>()
    @ObservationIgnored private var inFlightNextUpResolutions = Set<String>()
    @ObservationIgnored private var failedNextUpResolution = Set<String>()
    private struct SegmentCacheEntry { let segments: [MediaSegment]; let expiresAt: Date }
    @ObservationIgnored private var segmentCache: [String: SegmentCacheEntry] = [:]
    @ObservationIgnored private var segmentTasks: [String: Task<SegmentOutcome, Never>] = [:]
    /// Optional community marker source used only for kinds the server omits.
    @ObservationIgnored private let introDB: TheIntroDBClient?
    private struct ExternalCacheEntry { let segments: [MediaSegment]; let expiresAt: Date }
    @ObservationIgnored private var externalSegmentCache: [String: ExternalCacheEntry] = [:]
    private struct SeriesExternalIDs { let tvdb: Int?; let tmdb: Int?; let imdb: String? }
    @ObservationIgnored private var seriesExternalIDCache: [String: SeriesExternalIDs] = [:]
    @ObservationIgnored private var pendingSeriesExternalIDs: [String: Task<SeriesExternalIDs?, Never>] = [:]
    /// Trending-title availability answers and complete catalog indexes, keyed by session scope.
    @ObservationIgnored private var trendingCache = TrendingAvailabilityCache()
    /// One shared catalog read per (scope, kind). A details view going away does not cancel it.
    @ObservationIgnored private var catalogIndexTasks: [String: (id: UUID, task: Task<CatalogIndex?, Never>)] = [:]
    @ObservationIgnored private let playbackStartup = PlaybackStartupLoader<PlaybackSource>()
    /// Exact-filter capability verdicts per (scope, kind). Unknown stays unknown until a control
    /// query settles it, so a failed request is never remembered as an unsupported server.
    @ObservationIgnored private var exactProviderCapabilities = ExactProviderCapabilityStore()
    /// One in-flight capability probe per (scope, kind): concurrent lookups for different titles
    /// join the control query instead of repeating it.
    @ObservationIgnored private var exactProviderProbeTasks: [String: (id: UUID, task: Task<ExactProviderProbeOutcome?, Never>)] = [:]
    /// Deduplicated title searches are ephemeral and scoped to the same active session as
    /// availability answers. Refresh/logout cancels them with the other availability work.
    @ObservationIgnored private var searchCandidateTasks: [String: (id: UUID, task: Task<SearchCandidateResult, Never>)] = [:]
    private static let searchCandidateLimit = 10
    @ObservationIgnored private var exactProviderTasks: [String: Task<ExactProviderLookup?, Never>] = [:]
    private enum ExactProviderLookup { case noMatch; case match(String) }
    /// What one capability control query observed. `unreachable` is a transient failure that
    /// stays unknown, so it is retried instead of being cached as unsupported.
    private struct ExactProviderProbeOutcome {
        enum Result { case verified; case rejected; case unreachable }
        let result: Result
        let milliseconds: Int
    }
    @ObservationIgnored private var verifiedTMDBIdentities: [String: Int] = [:]
    @ObservationIgnored private var pendingTMDBIdentities: [String: Task<Int?, Never>] = [:]
    @ObservationIgnored private var unresolvedTMDBIdentities: [String: Date] = [:]
    /// What one Stage 2 search page settled. Only diagnostics consume the verdict: the candidate
    /// ID alone decides whether the catalog fallback is skipped, exactly as before.
    struct SearchCandidateResult {
        let candidateID: String?
        let outcome: AvailabilityDiagnosticCheck.SearchOutcome
        let milliseconds: Int
    }
    /// How one search page ended before the caller inspects its contents.
    private enum SearchPageFetch {
        case page(MediaServerPage)
        case timeout
        case failed
    }
    /// Per-page timings travel with the index so one lookup's evidence stays local to that check.
    typealias CatalogIndex = (index: LibraryProviderIndex, complete: Bool, pages: Int,
                              milliseconds: Int, pageMilliseconds: [Int], fromCache: Bool)
    /// Bumped whenever availability is reset (logout, library refresh). A details view keys its
    /// check on it, so a reset that interrupts a check makes the view ask again, not show a failure.
    private(set) var trendingGeneration = 0

    var artworkScope: String { "\(artworkInstanceID)|\(sessionGeneration)|\(user?.id ?? "")|\(serverURL.absoluteString)" }

    /// Normalized provider markers for one item on the active session. Duration validation is the
    /// player's job, at the moment a marker is used, because the engine's duration can settle after
    /// the request. Failures are reported but never cached.
    func mediaSegments(itemID: String, refreshEmpty: Bool = false) async -> MediaSegmentLoad {
        await loadSegments(item: nil, itemID: itemID, duration: 0, refreshEmpty: refreshEmpty)
    }

    /// Server markers merged with TheIntroDB for the kinds the server does not
    /// provide. The server always owns a kind it answers, so community data can
    /// only fill gaps. External lookups never change a failure into a success.
    func mediaSegments(item: MediaItem, duration: TimeInterval, refreshEmpty: Bool = false) async -> MediaSegmentLoad {
        await loadSegments(item: item, itemID: item.id, duration: duration, refreshEmpty: refreshEmpty)
    }

    private func loadSegments(item: MediaItem?, itemID: String, duration: TimeInterval,
                              refreshEmpty: Bool) async -> MediaSegmentLoad {
        guard let context = currentSession, !itemID.isEmpty else { return MediaSegmentLoad(failure: "No active session") }
        let scope = artworkScope
        let key = "\(scope)|\(itemID)"
        if let cached = segmentCache[key], cached.expiresAt > Date(),
           !(refreshEmpty && cached.segments.isEmpty) {
            return MediaSegmentLoad(segments: cached.segments)
        }
        if refreshEmpty { segmentCache[key] = nil }
        if let task = segmentTasks[key] {
            let shared = await task.value
            guard scope == artworkScope else { return MediaSegmentLoad(failure: "Session changed") }
            return shared.load
        }
        let adapter = adapter
        let task = Task<SegmentOutcome, Never> {
            async let external = self.externalSegments(for: item, duration: duration,
                                                       scope: scope, refresh: refreshEmpty)
            let serverSegments: [MediaSegment]
            let failure: String?
            do {
                serverSegments = try await adapter.mediaSegments(session: context, itemID: itemID)
                failure = nil
            } catch {
                serverSegments = []
                failure = MediaSegmentLoad.reason(for: error)
            }
            let externalSegments = await external
            guard failure == nil, duration > 0 else {
                return SegmentOutcome(load: MediaSegmentLoad(segments: serverSegments, failure: failure),
                                      usedExternal: false)
            }
            let merged = MarkerMergePolicy.merged(server: serverSegments, external: externalSegments,
                                                  duration: duration)
            return SegmentOutcome(load: MediaSegmentLoad(segments: merged),
                                  usedExternal: !externalSegments.isEmpty && merged.count > serverSegments.count)
        }
        segmentTasks[key] = task
        let outcome = await task.value
        segmentTasks[key] = nil
        guard !Task.isCancelled, scope == artworkScope else { return MediaSegmentLoad(failure: "Session changed") }
        guard outcome.load.failure == nil else {
            Self.segmentLog.info("segments_failed reason=\(outcome.load.failure ?? "", privacy: .public)")
            return outcome.load
        }
        Self.segmentLog.info("segments_loaded count=\(outcome.load.segments.count, privacy: .public) kinds=\(outcome.load.segments.map(\.kind.rawValue).joined(separator: ","), privacy: .public) external=\(outcome.usedExternal, privacy: .public)")
        let lifetime: TimeInterval = outcome.load.segments.isEmpty ? 900 : (outcome.usedExternal ? 24 * 3600 : 30 * 24 * 3600)
        segmentCache[key] = SegmentCacheEntry(segments: outcome.load.segments,
                                               expiresAt: Date().addingTimeInterval(lifetime))
        return outcome.load
    }

    private struct SegmentOutcome {
        let load: MediaSegmentLoad
        let usedExternal: Bool
    }

    private var currentSession: MediaServerSession? {
        guard provider != .jellyfin || isAuthenticated else { return nil }
        return storedSession
    }

    private var storedSession: MediaServerSession? {
        guard let user, let token else { return nil }
        return MediaServerSession(serverURL: serverURL, userID: user.id,
                                  userName: user.name, credential: token)
    }

    init(keychain: any SessionStorage = KeychainStore(), session: URLSession = .shared,
         connectionStore suppliedConnectionStore: ConnectionStore? = nil,
         adapter suppliedAdapter: (any MediaServerAdapter)? = nil,
         introDB suppliedIntroDB: TheIntroDBClient? = TheIntroDBClient(),
         restoresActiveSession: Bool = true) {
        self.keychain = keychain
        self.adapter = suppliedAdapter ?? SiloMediaServerAdapter(session: session)
        self.introDB = suppliedIntroDB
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
        if adapter.provider == .silo, let connectionStore {
            do { try connectionStore.migrateLegacySessionIfNeeded() }
            catch {
                connectionMigrationFailed = true
                Self.migrationLog.error("Connection migration deferred; legacy session retained")
            }
        }
        // The legacy single-session item only ever held a Silo session.
        let saved = adapter.provider == .silo ? keychain.read(account: "session") : nil
        let active = connectionStore?.activeConnection
        let stored = adapter.provider == .silo
            ? (connectionStore?.activeSiloCredential() ?? saved)
            : connectionStore?.activeCredential(for: adapter.provider)
        let restored = stored.flatMap(adapter.restoreSession(from:)).flatMap { session -> MediaServerSession? in
            // A credential is only used with the connection it was saved for.
            guard adapter.provider == .silo ||
                    (active?.serverURL == session.serverURL.absoluteString && active?.userID == session.userID) else { return nil }
            return session
        }
        guard restoresActiveSession else { return }
        if let active, active.provider == adapter.provider { connectionID = active.id }
        if let restored {
            serverURL = restored.serverURL; token = restored.credential
            user = MediaServerUser(id: restored.userID, name: restored.userName)
            isAuthenticated = adapter.provider != .jellyfin
            pendingSessionRestore = true
        }
    }

    func restoreSavedSessionIfNeeded() async {
        guard pendingSessionRestore else { return }
        if provider == .jellyfin {
            guard !isLoading, let context = storedSession, let jellyfin = adapter as? JellyfinMediaServerAdapter else { return }
            let generation = sessionGeneration
            isLoading = true
            defer { if generation == sessionGeneration { isLoading = false } }
            do {
                let verified = try await jellyfin.validateJellyfinSession(context)
                guard generation == sessionGeneration, !Task.isCancelled else { return }
                user = MediaServerUser(id: verified.id, name: verified.name)
                isAuthenticated = true
                pendingSessionRestore = false
                errorMessage = nil
                await loadLibraries(generation: generation)
            } catch JellyfinAPIError.unauthorized {
                invalidateJellyfinSession(context, generation: generation)
            } catch {
                guard generation == sessionGeneration, !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
            }
            return
        }
        pendingSessionRestore = false
        await refreshLibraries()
    }

    var canRetryJellyfinValidation: Bool { provider == .jellyfin && pendingSessionRestore }

    func login(username: String, password: String) async {
        if provider == .jellyfin {
            let server = serverURL
            await loginJellyfin { try await self.adapter.authenticate(serverURL: server, username: username, password: password) }
            return
        }
        guard !isLoading else { return }
        isLoading = true; errorMessage = nil
        defer { isLoading = false }
        do {
            let authenticated = try await adapter.authenticate(serverURL: serverURL, username: username, password: password)
            segmentTasks.values.forEach { $0.cancel() }
            segmentTasks.removeAll(); segmentCache.removeAll()
            sessionGeneration += 1
            pendingSessionRestore = false
            token = authenticated.credential
            user = MediaServerUser(id: authenticated.userID, name: authenticated.userName)
            isAuthenticated = true
            AvailabilityDiagnostics.clear()
            let saved = try adapter.storedCredential(for: authenticated)
            if let connectionStore {
                do {
                    let connection = try connectionStore.saveSession(
                        saved, provider: adapter.provider, connectionID: reauthenticatingConnectionID,
                        displayName: pendingConnectionName, serverURL: serverURL.absoluteString,
                        serverID: nil, userID: authenticated.userID)
                    connectionID = connection.id
                    reauthenticatingConnectionID = nil
                    keychain.delete(account: "session")
                    if let user { onAuthenticated?(connection, user) }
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

    func loginJellyfinQuickConnect(shouldCommit: () -> Bool, onCode: @MainActor (String) -> Void) async {
        guard let jellyfin = adapter as? JellyfinMediaServerAdapter, provider == .jellyfin else { return }
        let server = serverURL
        await loginJellyfin(shouldCommit: shouldCommit) {
            try await jellyfin.authenticateJellyfinQuickConnect(serverURL: server, onCode: onCode)
        }
    }

    private func loginJellyfin(shouldCommit: () -> Bool = { true },
                              authenticate: () async throws -> MediaServerSession) async {
        guard !isLoading, let jellyfin = adapter as? JellyfinMediaServerAdapter else { return }
        isLoading = true; errorMessage = nil
        defer { isLoading = false }
        do {
            let session = try await authenticate()
            let verified = try await jellyfin.validateJellyfinSession(session)
            try Task.checkCancellation()
            guard shouldCommit() else { return }
            guard let connectionStore else {
                throw JellyfinAPIError.invalidResponse("Could not access saved Jellyfin connections.")
            }
            if let id = reauthenticatingConnectionID {
                guard let saved = connectionStore.connections.first(where: { $0.id == id }),
                      saved.provider == .jellyfin, saved.serverURL == session.serverURL.absoluteString else {
                    throw ConnectionStoreError.invalidConnection
                }
                if let userID = saved.userID, userID.caseInsensitiveCompare(verified.id) != .orderedSame {
                    throw JellyfinConnectionError.accountMismatch
                }
            }
            let connection = try connectionStore.saveSession(
                jellyfin.storedCredential(for: session), provider: .jellyfin, connectionID: reauthenticatingConnectionID,
                displayName: pendingConnectionName, serverURL: session.serverURL.absoluteString,
                serverID: nil, userID: session.userID)
            sessionGeneration += 1
            pendingSessionRestore = false
            connectionID = connection.id
            reauthenticatingConnectionID = nil
            token = session.credential
            let signedInUser = MediaServerUser(id: session.userID, name: verified.name)
            user = signedInUser
            isAuthenticated = true
            onAuthenticated?(connection, signedInUser)
        } catch is CancellationError {
            // Cancellation leaves both the existing connection and Keychain untouched.
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func invalidateJellyfinSession(_ session: MediaServerSession, generation: Int) {
        guard generation == sessionGeneration, !Task.isCancelled else { return }
        if let id = connectionID, let store = connectionStore,
           let value = store.credential(for: id), let saved = adapter.restoreSession(from: value),
           saved.credential == session.credential, saved.serverURL == session.serverURL, saved.userID == session.userID {
            store.clearCredential(id: id)
            onJellyfinCredentialRevoked?(id)
        }
        resetSignedInState()
        errorMessage = "Your Jellyfin session expired or was revoked. Sign in again."
    }

    func logout() {
        if provider == .jellyfin || provider == .emby {
            if let id = connectionID { connectionStore?.clearCredential(id: id) }
        } else {
            keychain.delete(account: "session")
            if let id = connectionID ?? connectionStore?.activeConnectionID {
                connectionStore?.clearCredential(id: id)
            }
        }
        resetSignedInState()
    }

    private func resetSignedInState() {
        sessionGeneration += 1
        segmentTasks.values.forEach { $0.cancel() }
        segmentTasks.removeAll(); segmentCache.removeAll()
        pendingSessionRestore = false
        movieQueryGeneration += 1; showQueryGeneration += 1; discoveryGeneration += 1
        isLoading = false; isLoadingMoreMovies = false; isLoadingMoreShows = false
        token = nil; user = nil; isAuthenticated = false; serverInfo = nil; libraries = []; movies = []; shows = []
        movieTotal = 0; showTotal = 0; discoveryRows = []; featuredItems = []; featuredItem = nil; nextUpEpisodes = []; availableMovieGenres = []
        resolvedNextUpBySeries = [:]; resolvedNextUpIdentifiers = []; inFlightNextUpResolutions = []; failedNextUpResolution = []
        playbackStartup.reset()
        resetTrendingAvailability()
    }

#if DEBUG
    func activateFixtureSession() {
        guard !isAuthenticated else { return }
        serverURL = URL(string: "fixture://local")!
        token = "fixture"
        user = MediaServerUser(id: "fixture-user", name: "Fixture User")
        isAuthenticated = true
    }
#endif

#if DEBUG || ARTWORK_DIAGNOSTICS
    func artworkAvailability(for url: URL) -> String {
        ArtworkSourceStore.shared.availability(for: artworkKey(at: url, pixelWidth: 0))
    }
#endif

    var artworkAccountScope: String {
        ArtworkRequestKey.accountScope(provider: adapter.provider.rawValue, server: serverURL, userID: user?.id ?? "")
    }

    func artworkKey(at url: URL, pixelWidth: Int) -> ArtworkRequestKey {
        ArtworkRequestKey(scope: artworkAccountScope, url: ArtworkRequestKey.serverURL(
            url, provider: adapter.provider.rawValue, pixelWidth: pixelWidth), pixelWidth: pixelWidth, serverArtwork: true)
    }

    func fetchArtwork(at url: URL, scope: String) async -> Data? {
        guard artworkAccountScope == scope, let context = currentSession else { return nil }
        return try? await adapter.artworkData(session: context, at: url)
    }

    func artworkData(for item: MediaItem) async -> Data? {
        guard let imageURL = item.imageURL else { return nil }
        return await artworkData(at: imageURL)
    }

    func artworkData(at url: URL, lane: ArtworkFetchLane = ArtworkFetchLane(visible: true)) async -> Data? {
        guard let context = currentSession else { return nil }
        let scope = artworkScope
        let adapter = adapter
        let result = await ArtworkSourceStore.shared.data(for: artworkKey(at: url, pixelWidth: 0), lane: lane) {
            try? await adapter.artworkData(session: context, at: $0)
        }
        return scope == artworkScope && !Task.isCancelled ? result : nil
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

    /// The playback start path. A prewarmed source is consumed here, never handed out twice.
    func playbackSource(for item: MediaItem) async throws -> PlaybackSource {
        PlaybackStartupTrace.begin(itemKind: item.kind.rawValue)
        guard let context = currentSession else { throw MediaServerError.unauthorized }
        let scope = artworkScope
        let started = DispatchTime.now().uptimeNanoseconds
        let adapter = adapter
        let itemID = item.id
        let result = try await playbackStartup.load(scope: scope, itemID: itemID) {
            try await adapter.playbackSource(session: context, itemID: itemID)
        }
        switch result.origin {
        case .cache: PlaybackStartupTrace.event("playback_info_cache_hit")
        case .joined, .fetched:
            PlaybackStartupTrace.playbackInfoFinished(milliseconds: Self.elapsedMilliseconds(since: started),
                                                      cached: result.origin == .joined)
        }
        PlaybackStartupTrace.event("playback_source_ready")
        return result.value
    }

    /// Warm only a detail screen's primary playable item; never invoked for catalog/list rows.
    func prewarmPlaybackSource(for item: MediaItem) async {
        guard item.kind == .movie || item.kind == .episode, let context = currentSession else { return }
        let scope = artworkScope
        let adapter = adapter
        let itemID = item.id
        await playbackStartup.prewarm(scope: scope, itemID: itemID,
                                      isCurrent: { [weak self] in self?.artworkScope == scope }) {
            try await adapter.playbackSource(session: context, itemID: itemID)
        }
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

    enum NextEpisodeLookup {
        case found(MediaItem)
        case absent
        case failed
    }

    func nextEpisode(after episode: MediaItem) async -> NextEpisodeLookup {
        guard episode.kind == .episode,
              let seriesID = episode.seriesID, !seriesID.isEmpty,
              let seasonNumber = episode.seasonNumber,
              episode.episodeNumber != nil,
              let context = currentSession else { return .failed }
        // Season listings are the successor source. Home Next Up is a resume
        // hint and can point at a different episode of this series.
        let seasons: [MediaItem]
        do { seasons = try await adapter.seasons(session: context, seriesID: seriesID) }
        catch { return .failed }
        guard let currentSeason = seasons.first(where: { $0.seasonNumber == seasonNumber }) else { return .absent }
        let currentEpisodes: [MediaItem]
        do { currentEpisodes = try await adapter.episodes(session: context, seriesID: seriesID, seasonID: currentSeason.id) }
        catch { return .failed }
        let step = EpisodePlaybackLogic.successorStep(after: episode, in: currentEpisodes)
        switch step {
        case .play(let next):
            return .found(next)
        case .unavailable:
            return .absent
        case .endOfSeason:
            guard let nextSeason = seasons.first(where: { $0.seasonNumber == seasonNumber + 1 }) else { return .absent }
            let nextEpisodes: [MediaItem]
            do { nextEpisodes = try await adapter.episodes(session: context, seriesID: seriesID, seasonID: nextSeason.id) }
            catch { return .failed }
            guard let opening = EpisodePlaybackLogic.openingEpisode(in: nextEpisodes, seriesID: seriesID) else { return .absent }
            return .found(opening)
        }
    }

    func refreshLibraries() async {
        if provider == .jellyfin, pendingSessionRestore {
            await restoreSavedSessionIfNeeded()
            return
        }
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
                    if let jellyfin = adapter as? JellyfinMediaServerAdapter, adapter.provider == .jellyfin {
                        // Proxies and individual routes can return 401. Only a direct,
                        // uncached validation rejection may invalidate the saved session.
                        do { _ = try await jellyfin.validateJellyfinSession(context) }
                        catch JellyfinAPIError.unauthorized { invalidateJellyfinSession(context, generation: generation) }
                        catch { /* Keep the credential when validation was inconclusive. */ }
                        if generation == sessionGeneration, !Task.isCancelled {
                            errorMessage = "Jellyfin rejected a library request. Try refreshing this connection."
                        }
                        return
                    } else {
                        logout()
                        errorMessage = "Your \(adapter.provider.displayName) session expired. Sign in again."
                    }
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

    /// One provider page for a Recommended shelf. Unlike `loadLibraryPage`, nothing here touches
    /// the Movies/TV grid state, so shelves and the grid never overwrite each other.
    func libraryShelf(kind: MediaKind, sort: LibrarySort, genre: String?,
                      watchFilter: LibraryWatchFilter) async throws -> MediaServerPage {
        guard let context = currentSession else { throw MediaServerError.unauthorized }
        guard kind == .movie || kind == .series else { throw MediaServerError.unsupportedOperation }
        return try await adapter.libraryPage(session: context, kind: kind, startIndex: 0,
                                             sort: sort, genre: genre, watchFilter: watchFilter)
    }

    /// Whether the active provider serves collections (Movies → Collections tab).
    var supportsCollections: Bool { isAuthenticated && adapter.supportsCollections }

    func collections() async throws -> [MediaCollection] {
        guard let context = currentSession else { throw MediaServerError.unauthorized }
        return try await adapter.collections(session: context, startIndex: 0)
    }

    func collectionItems(_ collection: MediaCollection) async throws -> [MediaItem] {
        guard let context = currentSession else { throw MediaServerError.unauthorized }
        return try await adapter.collectionItems(session: context, collectionID: collection.id)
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
        let kind: TrendingKind = kind == .movie ? .movie : .tv
        guard let catalog = await catalogIndex(for: kind, scope: artworkScope, context: context) else { return nil }
        return (catalog.index, catalog.complete)
    }

    /// Exact TMDB identity attached to this item. Silo's item DTO already carries the provider
    /// ID for the selected item; other adapters may leave it empty, in which case the complete
    /// provider index is still required. Titles are never used to infer an ID.
    func tmdbID(for item: MediaItem) async -> Int? {
        guard item.kind == .movie || item.kind == .series else { return nil }
        if let exactID = item.tmdbID, exactID > 0 { return exactID }
        let cacheKey = "\(artworkScope)|\(item.id)"
        if let cached = verifiedTMDBIdentities[cacheKey] { return cached }
        if let missedAt = unresolvedTMDBIdentities[cacheKey],
           Date().timeIntervalSince(missedAt) < Self.unresolvedTMDBIdentityRetry { return nil }
        // Every artwork view for the same item shares one resolution, so a list of items without
        // ProviderIds costs one server read per item rather than one per tile.
        if let task = pendingTMDBIdentities[cacheKey] { return await task.value }
        let scope = artworkScope
        let task = Task<Int?, Never> { await self.resolveTMDBIdentity(for: item, scope: scope) }
        pendingTMDBIdentities[cacheKey] = task
        let resolved = await task.value
        guard scope == artworkScope, pendingTMDBIdentities[cacheKey] == task else { return resolved }
        pendingTMDBIdentities[cacheKey] = nil
        if let resolved {
            verifiedTMDBIdentities[cacheKey] = resolved
        } else {
            if unresolvedTMDBIdentities.count >= Self.unresolvedTMDBIdentityLimit { unresolvedTMDBIdentities.removeAll() }
            unresolvedTMDBIdentities[cacheKey] = Date()
        }
        return resolved
    }

    /// A miss may be a transient failure, so it is only remembered for a short while.
    private static let unresolvedTMDBIdentityRetry: TimeInterval = 120
    private static let unresolvedTMDBIdentityLimit = 500

    private func resolveTMDBIdentity(for item: MediaItem, scope: String) async -> Int? {
        // Some list endpoints omit ProviderIds. One item read with ProviderIds is far cheaper
        // and more reliable than indexing the whole library to recover the same exact ID.
        if let fresh = await libraryItem(id: item.id), scope == artworkScope,
           fresh.id == item.id, fresh.kind == item.kind, let exactID = fresh.tmdbID, exactID > 0 {
            return exactID
        }
        guard scope == artworkScope else { return nil }
        let kind: MediaKind = item.kind == .movie ? .movie : .series
        if let catalog = await providerIndex(for: kind), scope == artworkScope {
            let ids = catalog.index.tmdbIDs(itemID: item.id)
            if ids.count == 1 { return ids[0] }
            if ids.count > 1 { return nil }
        }
        // Title/year lookup is only an identity fallback, never library availability proof.
        guard scope == artworkScope, let year = item.year, !Task.isCancelled else { return nil }
        let searchKind: TrendingKind = item.kind == .movie ? .movie : .tv
        guard let hits = try? await TMDBTrendingClient().search(query: item.title,
                                                                filter: searchKind == .movie ? .movies : .tvShows,
                                                                limit: 8) else { return nil }
        let resolved = VerifiedTMDBIdentity.resolve(title: item.title, year: year, kind: searchKind, candidates: hits)
        if resolved == nil { Self.trendingLog.info("tmdb_identity_unavailable kind=\(item.kind.rawValue, privacy: .public)") }
        return resolved
    }

    /// Reconfirms one candidate on the current Silo/profile session using the same exact-ID
    /// catalog path as Trending. It also returns the session scope the answer belongs to.
    func confirmedMovie(tmdbID: Int) async -> ConfirmedLibraryTitle? {
        let scope = artworkScope
        guard tmdbID > 0 else { return nil }
        let title = TrendingTitle(kind: .movie, tmdbID: tmdbID, title: "Candidate", year: nil,
                                  overview: nil, posterPath: "/candidate", backdropPath: nil)
        guard case .available(let confirmed) = await trendingAvailability(
                  for: title, origin: AvailabilityCheckOrigin.autoplayRecommendation),
              scope == artworkScope, confirmed.scope == scope,
              confirmed.item.kind == .movie else { return nil }
        return confirmed
    }

    /// Fresh catalog verification for the handoff path. Unlike the UI availability cache, this
    /// reads the active Silo catalog again so a removed title cannot autoplay from a stale answer.
    func freshConfirmedMovie(tmdbID: Int, expectedScope: String) async -> ConfirmedLibraryTitle? {
        guard tmdbID > 0, expectedScope == artworkScope, let context = currentSession else { return nil }
        if let exact = await exactProviderLookup(tmdbID: tmdbID, kind: .movie, scope: expectedScope, context: context) {
            switch exact {
            case .noMatch: return nil
            case .match(let id):
                if let item = try? await adapter.item(session: context, id: id), expectedScope == artworkScope,
                   item.id == id, item.kind == .movie, item.tmdbID == tmdbID {
                    return ConfirmedLibraryTitle(item: item, scope: expectedScope)
                }
            }
        }
        guard let catalog = await catalogIndex(for: .movie, scope: expectedScope, context: context),
              catalog.complete, expectedScope == artworkScope,
              case .match(let itemID) = TrendingMatch.resolve(tmdbID: tmdbID, in: catalog.index, complete: true),
              let item = try? await adapter.item(session: context, id: itemID),
              expectedScope == artworkScope, item.id == itemID, item.kind == .movie else { return nil }
        return ConfirmedLibraryTitle(item: item, scope: expectedScope)
    }

    /// One complete catalog pass is shared by all candidates, preserving TMDB priority while
    /// avoiding a large Silo catalog read per recommendation.
    func freshConfirmedMovie(candidates: [Int], excluding itemID: String,
                             expectedScope: String) async -> MovieRecommendationResolution {
        guard !candidates.isEmpty else { return .unavailable(.noCandidates) }
        guard expectedScope == artworkScope else { return .unavailable(.sessionChanged) }
        guard let context = currentSession else { return .unavailable(.libraryUnavailable) }
        var exactWasComplete = true
        for candidate in candidates where candidate > 0 {
            guard expectedScope == artworkScope else { return .unavailable(.sessionChanged) }
            guard let exact = await exactProviderLookup(tmdbID: candidate, kind: .movie, scope: expectedScope, context: context) else {
                exactWasComplete = false
                break
            }
            if case .match(let libraryID) = exact, libraryID != itemID,
               let item = try? await adapter.item(session: context, id: libraryID),
               expectedScope == artworkScope, item.id == libraryID, item.kind == .movie, item.tmdbID == candidate {
                return .available(tmdbID: candidate, title: ConfirmedLibraryTitle(item: item, scope: expectedScope))
            }
        }
        if exactWasComplete { return .unavailable(.noExactAvailableMatch) }
        guard let catalog = await catalogIndex(for: .movie, scope: expectedScope, context: context) else {
            return expectedScope == artworkScope ? .unavailable(.libraryUnavailable) : .unavailable(.sessionChanged)
        }
        guard expectedScope == artworkScope else { return .unavailable(.sessionChanged) }
        guard catalog.complete else { return .unavailable(.incompleteLibraryIndex) }
        for id in candidates where id > 0 {
            guard case .match(let libraryID) = TrendingMatch.resolve(tmdbID: id, in: catalog.index, complete: true),
                  libraryID != itemID,
                  let item = try? await adapter.item(session: context, id: libraryID),
                  expectedScope == artworkScope, item.id == libraryID, item.kind == .movie else {
                if expectedScope != artworkScope { return .unavailable(.sessionChanged) }
                continue
            }
            return .available(tmdbID: id, title: ConfirmedLibraryTitle(item: item, scope: expectedScope))
        }
        return .unavailable(.noExactAvailableMatch)
    }

    // MARK: Trending availability

    /// Cancels in-flight catalog reads and forgets every availability answer and index.
    private func resetTrendingAvailability() {
        AvailabilityDiagnostics.clear()
        catalogIndexTasks.values.forEach { $0.task.cancel() }
        catalogIndexTasks.removeAll()
        exactProviderTasks.values.forEach { $0.cancel() }
        exactProviderTasks.removeAll()
        exactProviderProbeTasks.values.forEach { $0.task.cancel() }
        exactProviderProbeTasks.removeAll()
        searchCandidateTasks.values.forEach { $0.task.cancel() }
        searchCandidateTasks.removeAll()
        exactProviderCapabilities.removeAll()
        verifiedTMDBIdentities.removeAll()
        unresolvedTMDBIdentities.removeAll()
        pendingTMDBIdentities.values.forEach { $0.cancel() }
        pendingTMDBIdentities.removeAll()
        trendingCache.removeAll()
        trendingGeneration += 1
    }

    /// Whether a trending title is on the active server, by exact TMDB ID in the matching kind's
    /// catalog and nothing else. The session is captured before the first suspension and compared
    /// after every one, so an answer for one server is never returned for another; a mismatch
    /// reports `.pending` and the caller asks again under the new scope.
    ///
    /// Every caller passes its origin explicitly. Only the presented title's own detail check may
    /// use `AvailabilityCheckOrigin.presentedTitle`; secondary metadata must never consume a
    /// detail-history slot.
    func trendingAvailability(for title: TrendingTitle,
                              origin: AvailabilityDiagnosticCheck.Origin) async -> TrendingAvailability {
        let scope = artworkScope
        if isAuthenticated, title.isValid,
           let known = trendingCache.answer(scope: scope, title: title) {
            let trace = AvailabilityCheckTrace(kind: Self.diagnosticKind(title.kind),
                                               title: title.title, origin: origin)
            trace.path = .cache
            AvailabilityDiagnostics.record(trace.finish(outcome: Self.diagnosticOutcome(known)))
            return known
        }
        let trace = AvailabilityCheckTrace(kind: Self.diagnosticKind(title.kind),
                                           title: title.title, origin: origin)
        let result = await performTrendingAvailability(for: title, trace: trace)
        AvailabilityDiagnostics.record(trace.finish(outcome: Self.diagnosticOutcome(result)))
        return result
    }

    private func performTrendingAvailability(for title: TrendingTitle,
                                             trace: AvailabilityCheckTrace) async -> TrendingAvailability {
        let scope = artworkScope
        let generation = trendingGeneration
        guard isAuthenticated, title.isValid, let context = currentSession else { return .failed }
        if let exact = await exactProviderLookup(tmdbID: title.tmdbID, kind: title.kind.libraryKind,
                                                 scope: scope, context: context, trace: trace) {
            guard scope == artworkScope, generation == trendingGeneration else { return .pending }
            trace.path = .exact
            switch exact {
            case .noMatch:
                let result: TrendingAvailability = .unavailable
                trendingCache.store(result, scope: scope, title: title)
                return result
            case .match(let id):
                guard let item = try? await adapter.item(session: context, id: id),
                      scope == artworkScope, item.id == id, item.kind == title.kind.libraryKind,
                      item.tmdbID == title.tmdbID else {
                    trace.note = "Exact match found but the item re-read changed or failed"
                    return .pending
                }
                let result = TrendingAvailability.available(ConfirmedLibraryTitle(item: item, scope: scope))
                trendingCache.store(result, scope: scope, title: title)
                return result
            }
        }
        guard !Task.isCancelled, scope == artworkScope, generation == trendingGeneration else { return .pending }
        let search = await searchCandidateLookup(title: title, kind: title.kind.libraryKind,
                                                 scope: scope, generation: generation, context: context)
        trace.searchOutcome = search.outcome
        trace.searchMilliseconds = search.milliseconds
        if let candidateID = search.candidateID {
            guard !Task.isCancelled, scope == artworkScope, generation == trendingGeneration else { return .pending }
            guard let item = try? await adapter.item(session: context, id: candidateID),
                  !Task.isCancelled, scope == artworkScope, generation == trendingGeneration,
                  item.id == candidateID, item.kind == title.kind.libraryKind,
                  item.tmdbID == title.tmdbID else {
                trace.note = "Search candidate failed fresh ID or kind verification; catalog fallback used"
                if scope != artworkScope || generation != trendingGeneration || Task.isCancelled { return .pending }
                // A search result is only positive evidence when the re-read confirms it. A
                // malformed or incomplete result does not prove absence; continue to the index.
                trace.path = .catalog
                return await catalogFallback(for: title, scope: scope, generation: generation,
                                             context: context, trace: trace)
            }
            trace.path = .search
            let result = TrendingAvailability.available(ConfirmedLibraryTitle(item: item, scope: scope))
            trendingCache.store(result, scope: scope, title: title)
            return result
        }
        guard !Task.isCancelled, scope == artworkScope, generation == trendingGeneration else { return .pending }
        trace.path = .catalog
        return await catalogFallback(for: title, scope: scope, generation: generation,
                                     context: context, trace: trace)
    }

    /// Search may confirm one unique exact-ID candidate, but a miss, partial page, or malformed
    /// response is inconclusive. Those cases deliberately continue to the complete catalog.
    /// The returned verdict is diagnostic only: the request, its budget, and the matching rules
    /// are the same ones this stage always used.
    private func searchCandidateLookup(title: TrendingTitle, kind: MediaKind, scope: String,
                                       generation: Int, context: MediaServerSession) async -> SearchCandidateResult {
        let normalizedTitle = title.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedTitle.isEmpty else {
            return SearchCandidateResult(candidateID: nil, outcome: .skipped, milliseconds: 0)
        }
        let key = "\(scope)|\(kind.rawValue)|\(title.tmdbID)|\(normalizedTitle)"
        if let running = searchCandidateTasks[key] { return await running.task.value }
        let id = UUID()
        let adapter = self.adapter
        let task = Task<SearchCandidateResult, Never> { @MainActor [weak self] in
            let started = DispatchTime.now().uptimeNanoseconds
            func settle(_ outcome: AvailabilityDiagnosticCheck.SearchOutcome,
                        candidate: String? = nil) -> SearchCandidateResult {
                SearchCandidateResult(candidateID: candidate, outcome: outcome,
                                      milliseconds: Self.elapsedMilliseconds(since: started))
            }
            switch await Self.boundedCandidateProviderFetch(adapter: adapter, context: context,
                                                            kind: kind, title: normalizedTitle,
                                                            limit: Self.searchCandidateLimit) {
            case .timeout: return settle(.timeout)
            case .failed: return settle(.requestError)
            case .page(let page):
                guard let self, !Task.isCancelled, scope == self.artworkScope,
                      generation == self.trendingGeneration else { return settle(.skipped) }
                // A full page or any count disagreement means the result may be truncated, so it
                // cannot establish uniqueness. Do not treat such a page as a negative or a hit.
                guard page.totalCount == page.items.count,
                      page.items.count < Self.searchCandidateLimit else { return settle(.truncated) }
                guard page.items.allSatisfy({ $0.kind == kind }) else { return settle(.requestError) }
                let matches = page.items.filter { $0.tmdbID == title.tmdbID }
                guard !matches.isEmpty else { return settle(.noMatchingTMDBID) }
                guard matches.count == 1 else { return settle(.duplicateCandidates) }
                return settle(.verifiedHit, candidate: matches[0].id)
            }
        }
        searchCandidateTasks[key] = (id, task)
        let result = await task.value
        if searchCandidateTasks[key]?.id == id { searchCandidateTasks[key] = nil }
        return result
    }

    /// The same bounded search request as before, now reporting whether it timed out or failed so
    /// diagnostics can tell the two apart. Either one is inconclusive and leads to the catalog.
    nonisolated private static func boundedCandidateProviderFetch(adapter: any MediaServerAdapter,
                                                                   context: MediaServerSession,
                                                                   kind: MediaKind, title: String,
                                                                   limit: Int) async -> SearchPageFetch {
        await withTaskGroup(of: SearchPageFetch.self) { group in
            group.addTask {
                guard let page = try? await adapter.candidateProviderIDPage(session: context, kind: kind,
                                                                            searchTerm: title, limit: limit)
                else { return .failed }
                return .page(page)
            }
            group.addTask {
                try? await Task.sleep(for: .milliseconds(2_500))
                return .timeout
            }
            let first = await group.next() ?? .failed
            group.cancelAll()
            return first
        }
    }

    private func catalogFallback(for title: TrendingTitle, scope: String, generation: Int,
                                 context: MediaServerSession,
                                 trace: AvailabilityCheckTrace) async -> TrendingAvailability {
        trace.path = .catalog
        guard let catalog = await catalogIndex(for: title.kind, scope: scope, context: context) else {
            trace.note = "Catalog read cancelled"
            // A read cancelled by a reset or a scope change is not a failure: ask again.
            return scope == artworkScope && generation == trendingGeneration ? .failed : .pending
        }
        trace.catalogPages = catalog.pages
        trace.catalogComplete = catalog.complete
        trace.catalogFromCache = catalog.fromCache
        trace.catalogMilliseconds = catalog.milliseconds
        trace.catalogPageMilliseconds = catalog.pageMilliseconds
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
                trace.note = "Catalog match item re-read failed"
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

    private static func diagnosticKind(_ kind: TrendingKind) -> String {
        kind == .movie ? "movie" : "series"
    }

    private static func diagnosticOutcome(_ result: TrendingAvailability) -> AvailabilityDiagnosticCheck.Outcome {
        switch result {
        case .available: return .available
        case .unavailable: return .unavailable
        case .ambiguous: return .ambiguous
        case .failed: return .failed
        case .pending: return .pending
        }
    }

    /// An exact query is trusted only after a known-positive item in the already-loaded library
    /// is returned with its exact provider ID. If no control is available, use the complete-index
    /// fallback; a zero response from an unverified server is never treated as absence. The
    /// capability verdict is cached per session and kind, so a confirmed-unsupported filter is
    /// probed once per window instead of on every lookup, while an unanswered control query stays
    /// unknown and is retried, never remembered as unsupported.
    private func exactProviderLookup(tmdbID: Int, kind: MediaKind, scope: String,
                                     context: MediaServerSession,
                                     trace: AvailabilityCheckTrace? = nil) async -> ExactProviderLookup? {
        guard tmdbID > 0 else { return nil }
        let key = "\(scope)|\(kind.rawValue)|\(tmdbID)"
        if let task = exactProviderTasks[key] {
            trace?.note = "Joined an in-flight exact lookup"
            return await task.value
        }
        let task = Task<ExactProviderLookup?, Never> { @MainActor [weak self] in
            guard let self else { return nil }
            let kindItems = kind == .movie ? self.movies : self.shows
            guard let control = kindItems.first(where: { $0.tmdbID != nil && $0.tmdbID! > 0 }),
                  let controlID = control.tmdbID else {
                trace?.note = "No known-positive control item in the loaded library"
                return nil
            }
            let supportKey = "\(scope)|\(kind.rawValue)"
            switch self.exactProviderCapabilities.state(forKey: supportKey) {
            case .supported:
                trace?.controlVerified = true
                trace?.capability = .supportedCached
            case .unsupported:
                // No request is made for capability: the verdict was already settled for this
                // scope, so the control query is not repeated, and the exact path is skipped.
                trace?.capability = .unsupportedCached
                trace?.note = "Exact provider filter already known unsupported on this session"
                return nil
            case .unknown:
                let probe = await self.probeExactFilterSupport(key: supportKey, kind: kind,
                                                               controlID: controlID, scope: scope,
                                                               context: context)
                guard let probe else {
                    trace?.capability = .controlUnreachable
                    trace?.note = "Capability check did not settle"
                    return nil
                }
                guard probe.result == .verified else {
                    trace?.controlMilliseconds = probe.milliseconds
                    if probe.result == .rejected {
                        trace?.controlVerified = false
                        trace?.capability = .controlRejected
                        trace?.note = "Known-positive control was not returned exactly"
                    } else {
                        trace?.capability = .controlUnreachable
                        trace?.note = "Known-positive control query did not answer"
                    }
                    return nil
                }
                guard scope == self.artworkScope else {
                    trace?.note = "Session changed during the capability probe"
                    return nil
                }
                trace?.controlMilliseconds = probe.milliseconds
                trace?.controlVerified = true
                trace?.capability = .controlVerified
            }
            guard let page = await Self.boundedExactProviderPage(adapter: self.adapter, context: context,
                                                                  kind: kind, tmdbID: tmdbID) else {
                trace?.note = "Exact TMDB query did not answer"
                return nil
            }
            guard scope == self.artworkScope else {
                trace?.note = "Session changed during the exact query"
                return nil
            }
            guard page.items.allSatisfy({ record in
                let value = record.ids?.first(where: { $0.key.caseInsensitiveCompare("Tmdb") == .orderedSame })?.value
                return Int(value ?? "") == tmdbID
            }) else {
                trace?.note = "Exact query returned mismatched TMDB IDs"
                return nil
            }
            if page.items.isEmpty { return .noMatch }
            guard page.items.count == 1 else {
                trace?.note = "Exact query returned more than one item"
                return nil
            }
            return .match(page.items[0].itemID)
        }
        exactProviderTasks[key] = task
        let result = await task.value
        exactProviderTasks[key] = nil
        return result
    }

    /// One control query per (scope, kind): concurrent lookups for different titles join the
    /// running probe instead of repeating it. Only verified and rejected results are recorded,
    /// so an unreachable server stays unknown and the next lookup probes it again.
    private func probeExactFilterSupport(key: String, kind: MediaKind, controlID: Int,
                                         scope: String, context: MediaServerSession) async -> ExactProviderProbeOutcome? {
        if let running = exactProviderProbeTasks[key] {
            let outcome = await running.task.value
            return outcome
        }
        let adapter = self.adapter
        let id = UUID()
        let task = Task<ExactProviderProbeOutcome?, Never> { @MainActor [weak self] in
            let started = DispatchTime.now().uptimeNanoseconds
            let page = await Self.boundedExactProviderPage(adapter: adapter, context: context,
                                                           kind: kind, tmdbID: controlID)
            let elapsed = Self.elapsedMilliseconds(since: started)
            guard let self else { return nil }
            let outcome: ExactProviderProbeOutcome
            if let page {
                let controlValue = page.items.first?.ids?.first(where: { $0.key.caseInsensitiveCompare("Tmdb") == .orderedSame })?.value
                let verified = page.items.count == 1 && Int(controlValue ?? "") == controlID
                outcome = ExactProviderProbeOutcome(result: verified ? .verified : .rejected,
                                                    milliseconds: elapsed)
            } else {
                outcome = ExactProviderProbeOutcome(result: .unreachable, milliseconds: elapsed)
            }
            // Only this task's own entry is cleared, and a probe interrupted by a reset or a
            // scope change stores nothing.
            if self.exactProviderProbeTasks[key]?.id == id { self.exactProviderProbeTasks[key] = nil }
            guard !Task.isCancelled, scope == self.artworkScope else { return nil }
            switch outcome.result {
            case .verified: self.exactProviderCapabilities.record(.supported, forKey: key)
            case .rejected: self.exactProviderCapabilities.record(.unsupported, forKey: key)
            case .unreachable: break
            }
            return outcome
        }
        exactProviderProbeTasks[key] = (id, task)
        let outcome = await task.value
        if exactProviderProbeTasks[key]?.id == id { exactProviderProbeTasks[key] = nil }
        return outcome
    }

    /// Checks both trending rows ahead of a tap, with a small cap on confirmed-item requests.
    func warmTrendingAvailability(for titles: [TrendingTitle]) async {
        let pending = titles.filter { $0.isValid && ( $0.kind == .tv || $0.kind == .movie ) }
        await withTaskGroup(of: Void.self) { group in
            var next = 0
            for _ in 0..<min(3, pending.count) {
                let title = pending[next]; next += 1
                group.addTask { _ = await self.trendingAvailability(for: title, origin: AvailabilityCheckOrigin.prewarm) }
            }
            while await group.next() != nil {
                guard !Task.isCancelled else { group.cancelAll(); return }
                if next < pending.count {
                    let title = pending[next]; next += 1
                    group.addTask { _ = await self.trendingAvailability(for: title, origin: AvailabilityCheckOrigin.prewarm) }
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
        if let cached = trendingCache.index(scope: scope, kind: kind) {
            return (cached.index, cached.complete, 0, 0, [], true)
        }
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
        var pageCount = 0
        var pageMilliseconds: [Int] = []
        let loadStarted = DispatchTime.now().uptimeNanoseconds
        var complete = false
        for _ in 0..<maxPages {
            if Task.isCancelled { break }
            let pageStarted = DispatchTime.now().uptimeNanoseconds
            guard let page = await boundedProviderPage(adapter: adapter, context: context, kind: kind,
                                                       startIndex: start, limit: pageSize)
            else { break }
            pageCount += 1
            pageMilliseconds.append(elapsedMilliseconds(since: pageStarted))
            Self.trendingLog.info("catalog_load_page kind=\(kind.rawValue, privacy: .public) ms=\(pageMilliseconds.last ?? 0, privacy: .public)")
            let buildStarted = DispatchTime.now().uptimeNanoseconds
            for item in page.items { index.add(itemID: item.itemID, providerIDs: item.ids) }
            Self.trendingLog.info("catalog_index_build kind=\(kind.rawValue, privacy: .public) items=\(page.items.count, privacy: .public) ms=\(elapsedMilliseconds(since: buildStarted), privacy: .public)")
            start += page.items.count
            if page.items.isEmpty || start >= page.totalCount { complete = true; break }
        }
        guard !Task.isCancelled else { return nil }
        let totalMilliseconds = elapsedMilliseconds(since: loadStarted)
        Self.trendingLog.info("catalog_load_total kind=\(kind.rawValue, privacy: .public) pages_items=\(start, privacy: .public) complete=\(complete, privacy: .public) ms=\(totalMilliseconds, privacy: .public)")
        return (index, complete, pageCount, totalMilliseconds, pageMilliseconds, false)
    }

    nonisolated private static func boundedProviderPage(adapter: any MediaServerAdapter,
                                                        context: MediaServerSession, kind: MediaKind,
                                                        startIndex: Int, limit: Int) async -> MediaServerProviderIDPage? {
        await withTaskGroup(of: MediaServerProviderIDPage?.self) { group in
            group.addTask {
                try? await adapter.providerIDPage(session: context, kind: kind,
                                                  startIndex: startIndex, limit: limit)
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(12))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    nonisolated private static func boundedExactProviderPage(adapter: any MediaServerAdapter,
                                                             context: MediaServerSession, kind: MediaKind,
                                                             tmdbID: Int) async -> MediaServerProviderIDPage? {
        await withTaskGroup(of: MediaServerProviderIDPage?.self) { group in
            group.addTask { try? await adapter.exactProviderIDPage(session: context, kind: kind, tmdbID: tmdbID) }
            group.addTask { try? await Task.sleep(for: .seconds(4)); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    nonisolated private static func elapsedMilliseconds(since start: UInt64) -> Int {
        Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
    }

    /// The full library item for a matched ID, in the shape the detail page expects.
    func libraryItem(id: String) async -> MediaItem? {
        guard let context = currentSession else { return nil }
        return try? await adapter.item(session: context, id: id)
    }

    /// The verified TMDB ID of an episode's parent series on the active session. Every episode
    /// card of a season shares one server lookup instead of each fetching the series again.
    /// Only confirmed answers are kept, and only under the session they were made on.
    func seriesTMDBID(for seriesID: String) async -> Int? {
        guard !seriesID.isEmpty else { return nil }
        let scope = artworkScope
        let key = "\(scope)|\(seriesID)"
        if let id = seriesTMDBIDs[key] { return id }
        if let task = pendingSeriesTMDBIDs[key] {
            let id = await task.value
            return artworkScope == scope ? id : nil
        }
        let task = Task { () -> Int? in
            guard let series = await self.libraryItem(id: seriesID), series.kind == .series,
                  let id = series.tmdbID, id > 0 else { return nil }
            return id
        }
        pendingSeriesTMDBIDs[key] = task
        let id = await task.value
        pendingSeriesTMDBIDs[key] = nil
        guard artworkScope == scope else { return nil }
        if let id {
            if seriesTMDBIDs.count >= 200 { seriesTMDBIDs.removeAll() }
            seriesTMDBIDs[key] = id
        }
        return id
    }

    /// Community markers for the kinds the server omits. Cached separately from
    /// the merged answer so a month-long server cache never freezes it.
    private func externalSegments(for item: MediaItem?, duration: TimeInterval,
                                  scope: String, refresh: Bool) async -> [MediaSegment] {
        guard let introDB, let item,
              let identity = await markerIdentity(for: item, duration: duration) else { return [] }
        let key = "\(scope)|\(identity.cacheKey)"
        if !refresh, let cached = externalSegmentCache[key], cached.expiresAt > Date() {
            return cached.segments
        }
        let segments = await introDB.segments(for: identity)
        guard artworkScope == scope else { return [] }
        if externalSegmentCache.count > 300 { externalSegmentCache.removeAll() }
        externalSegmentCache[key] = ExternalCacheEntry(segments: segments,
                                                       expiresAt: Date().addingTimeInterval(segments.isEmpty ? 3600 : 24 * 3600))
        return segments
    }

    /// TheIntroDB identity for an item. Episodes use the parent series' IDs and
    /// the library's season/episode numbers, never an episode-level series guess.
    func markerIdentity(for item: MediaItem, duration: TimeInterval) async -> MarkerIdentity? {
        guard duration > 0 else { return nil }
        switch item.kind {
        case .movie:
            let identity = MarkerIdentity(tvdbID: item.tvdbID, tmdbID: item.tmdbID, imdbID: item.imdbID,
                                          season: nil, episode: nil, isEpisode: false,
                                          durationSeconds: duration)
            return identity.hasIdentity ? identity : nil
        case .episode:
            guard let seriesID = item.seriesID, !seriesID.isEmpty,
                  let season = item.seasonNumber, let episode = item.episodeNumber,
                  let series = await seriesExternalIDs(for: seriesID) else { return nil }
            let identity = MarkerIdentity(tvdbID: series.tvdb, tmdbID: series.tmdb, imdbID: series.imdb,
                                          season: season, episode: episode, isEpisode: true,
                                          durationSeconds: duration)
            return identity.hasIdentity ? identity : nil
        default:
            return nil
        }
    }

    private func seriesExternalIDs(for seriesID: String) async -> SeriesExternalIDs? {
        let scope = artworkScope
        let key = "\(scope)|\(seriesID)"
        if let cached = seriesExternalIDCache[key] { return cached }
        if let task = pendingSeriesExternalIDs[key] { return await task.value }
        let task = Task { () -> SeriesExternalIDs? in
            guard let series = await self.libraryItem(id: seriesID), series.kind == .series else { return nil }
            let ids = SeriesExternalIDs(tvdb: series.tvdbID, tmdb: series.tmdbID, imdb: series.imdbID)
            return ids.tvdb == nil && ids.tmdb == nil && ids.imdb == nil ? nil : ids
        }
        pendingSeriesExternalIDs[key] = task
        let ids = await task.value
        pendingSeriesExternalIDs[key] = nil
        guard artworkScope == scope, let ids else { return nil }
        if seriesExternalIDCache.count >= 200 { seriesExternalIDCache.removeAll() }
        seriesExternalIDCache[key] = ids
        return ids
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
