import Foundation
import Observation

/// App-level state for the main shell. One `LibraryService` serves the active saved connection;
/// switching connections builds a fresh service with that provider's adapter, so caches,
/// artwork scopes and playback state never mix between servers. No connection is required:
/// without one, server tabs show a "connect a source" prompt and Live TV still works.
@MainActor
@Observable
final class AppViewModel {
    @ObservationIgnored var homeTiming = HomeTiming()
    var homeActivityRevision = 0
    var selectedTab: AppTab = .home
    private(set) var libraryService: LibraryService
    private(set) var connections: [SavedConnection] = []
    private(set) var signedInConnections: [SavedConnection] = []
    private(set) var activeConnectionID: String?
    /// Changes whenever `libraryService` is replaced; the shell resets navigation on change.
    private(set) var serviceGeneration = 0
    private(set) var jellyfinSignOutPending: Set<String> = []
    var isPresentingSourcePicker = false
    /// Reported after any successful sign-in (used to link the active profile).
    @ObservationIgnored var onAuthenticated: ((SavedConnection, MediaServerUser) -> Void)?
    @ObservationIgnored let connectionStore: ConnectionStore?
    @ObservationIgnored private let credentialStorage: any SessionStorage
    let unifiedLibrary: UnifiedLibraryRuntime
    let homeAvailability = HomeAvailabilityCache()
    let sports = SportsHubStore()
    var homeSports: UniversalHomeSportsSnapshot { sports.homeSnapshot() }
    let downloads = HayReelDownloadStore()
    let watchTogether = HayReelWatchTogetherStore()
    let requests = HayReelRequestStore()
    let listen = HayReelListenStore()
    let understory = HayReelUnderstoryStore()
    let notifications: HayReelNotificationStore
    let rooms = HayReelRoomsStore()
    let nativeSilo: SiloNativeConnection

    /// Opens Sports focused on a Home shelf game (exact id from the shared Sports Hub feed).
    func openSports(gameID: String) {
        sports.openFromHome(gameID: gameID)
        selectedTab = .sports
    }

    /// Rebuilds deferred Sports + Live TV local notifications from current favorites and schedules.
    func syncNotificationSchedules(iptv: IPTVService, now: Date = .now) async {
        var sportsByID: [String: HayReelSportsReminderCandidate] = [:]
        for game in sports.homeGames + sports.feedGames {
            let favorite = sports.favoriteTeams.contains(SportsHubStore.teamKey(game.away, league: game.league))
                || sports.favoriteTeams.contains(SportsHubStore.teamKey(game.home, league: game.league))
            sportsByID[game.id] = HayReelSportsReminderCandidate(
                id: game.id,
                title: game.title,
                leagueLabel: game.league.rawValue,
                start: game.start,
                isScheduled: game.state == .scheduled,
                involvesFavoriteTeam: favorite
            )
        }
        await notifications.syncSportsReminders(Array(sportsByID.values), now: now)

        var liveCandidates: [HayReelLiveTVReminderCandidate] = []
        for channel in iptv.favorites.prefix(40) {
            let upcoming = iptv.programs(for: channel)
                .filter { $0.startDate > now }
                .prefix(2)
            for program in upcoming {
                liveCandidates.append(
                    HayReelLiveTVReminderCandidate(
                        channelID: channel.id,
                        channelName: channel.name,
                        programID: program.id,
                        programTitle: program.title,
                        start: program.startDate,
                        end: program.endDate
                    )
                )
            }
        }
        await notifications.syncLiveTVReminders(liveCandidates, now: now)
    }

    init(connectionStore suppliedStore: ConnectionStore? = nil,
         credentialStorage: any SessionStorage = KeychainStore(),
         notificationScheduler: (any HayReelNotificationScheduling)? = nil) {
        let store = suppliedStore ?? (try? ConnectionStore(credentials: credentialStorage))
        connectionStore = store
        self.credentialStorage = credentialStorage
        notifications = HayReelNotificationStore(scheduler: notificationScheduler)
        nativeSilo = SiloNativeConnection(storage: credentialStorage)
        unifiedLibrary = UnifiedLibraryRuntime(connectionStore: store)
        let provider = store?.activeConnection?.provider ?? .silo
        libraryService = Self.makeService(provider: provider, store: store, credentialStorage: credentialStorage)
#if DEBUG
        if KyroFixtureMode.isEnabled {
            libraryService = LibraryService(adapter: KyroFixtureMediaServerAdapter())
            libraryService.activateFixtureSession()
            Task { await libraryService.refreshLibraries() }
        }
#endif
        wire(libraryService)
        refreshConnections()
    }

    var activeConnection: SavedConnection? { connections.first { $0.id == activeConnectionID } }
    var hasConnections: Bool { !connections.isEmpty }

    func connect() { Task { await libraryService.refreshLibraries() } }

    func restoreNativeSilo() async throws {
        // The catalog source renews the saved session when it actually needs the network.
        if let session = nativeSilo.session {
            await unifiedLibrary.registerNativeSilo(session)
            // Full catalog index in the background: connecting must never hang
            // the setup screen on a loading state.
            let library = unifiedLibrary
            Task { await library.prepareNativeCatalog() }
        }
    }

    func refreshConnections() {
        connections = (connectionStore?.connections ?? []).sorted { $0.lastUsedAt > $1.lastUsedAt }
        signedInConnections = connections.filter { isSignedIn($0) }
        activeConnectionID = connectionStore?.activeConnectionID
    }

    func isSignedIn(_ connection: SavedConnection) -> Bool {
        connectionStore?.hasCredential(id: connection.id) ?? false
    }

    /// A separate, unauthenticated service used by the connect screen. The current library keeps
    /// working until sign-in succeeds; only then is the new service adopted.
    func makeConnectService(provider: MediaServerProvider, reauthenticating connection: SavedConnection? = nil)
        -> LibraryService? {
        guard provider != .jellyfin || jellyfinSignOutPending.isEmpty else { return nil }
        guard provider.isAvailable, MediaServerAdapterFactory.adapter(for: provider) != nil else { return nil }
        let service = Self.makeService(provider: provider, store: connectionStore, credentialStorage: credentialStorage, restoresActive: false)
        if let connection, let url = URL(string: connection.serverURL) {
            service.serverURL = url
            service.pendingConnectionName = connection.displayName
            service.reauthenticatingConnectionID = connection.id
        }
        return service
    }

    func retryJellyfinValidation() async {
        let service = libraryService
        guard service.canRetryJellyfinValidation else { return }
        await service.restoreSavedSessionIfNeeded()
        guard libraryService === service, service.isAuthenticated else { return }
        // Rerun the existing catalog preparation after recovering from an offline launch.
        serviceGeneration += 1
    }

    func adopt(_ service: LibraryService) {
        libraryService = service
        wire(service)
        serviceGeneration += 1
        refreshConnections()
        if (service.provider == .jellyfin || service.provider == .emby), service.isAuthenticated {
            Task { await service.refreshLibraries() }
        }
    }

    func selectConnection(_ id: String) {
        guard id != activeConnectionID || !libraryService.isAuthenticated,
              let store = connectionStore, let connection = store.connections.first(where: { $0.id == id }),
              (try? store.select(id: id)) != nil else { return }
        let service = Self.makeService(provider: connection.provider, store: store, credentialStorage: credentialStorage)
        adopt(service)
        Task { await service.restoreSavedSessionIfNeeded() }
    }

    func signOut(_ connection: SavedConnection) {
        if connection.provider == .jellyfin {
            guard let store = connectionStore, let credential = store.credential(for: connection.id),
                  !jellyfinSignOutPending.contains(connection.id) else { return }
            let adapter = MediaServerAdapterFactory.adapter(for: .jellyfin) as? JellyfinMediaServerAdapter
            let session = adapter?.restoreSession(from: credential)
            if connection.id == activeConnectionID { libraryService.logout() }
            else { store.clearCredential(id: connection.id) }
            jellyfinSignOutPending.insert(connection.id)
            refreshConnections()
            Task {
                await unifiedLibrary.unregisterSession(providerID: UnifiedProviderMapping.mediaServerID(connectionID: connection.id))
                if let adapter, let session, session.serverURL.absoluteString == connection.serverURL,
                   session.userID == connection.userID {
                    // Local sign-out works offline; revoke only this saved Jellyfin session if reachable.
                    try? await adapter.endJellyfinSession(session)
                }
                jellyfinSignOutPending.remove(connection.id)
            }
            return
        }
        if connection.provider == .emby {
            guard let store = connectionStore, let credential = store.credential(for: connection.id) else { return }
            let adapter = MediaServerAdapterFactory.adapter(for: .emby) as? EmbyMediaServerAdapter
            let session = adapter?.restoreSession(from: credential)
            if connection.id == activeConnectionID { libraryService.logout() }
            else { store.clearCredential(id: connection.id) }
            refreshConnections()
            Task {
                await unifiedLibrary.unregisterSession(providerID: UnifiedProviderMapping.mediaServerID(connectionID: connection.id))
                if let adapter, let session, session.serverURL.absoluteString == connection.serverURL,
                   session.userID == connection.userID {
                    try? await adapter.endEmbySession(session)
                }
            }
            return
        }
        if connection.id == activeConnectionID {
            libraryService.logout()
        } else {
            connectionStore?.clearCredential(id: connection.id)
        }
        refreshConnections()
    }

    func rename(_ connection: SavedConnection, to name: String) {
        try? connectionStore?.rename(id: connection.id, to: name)
        refreshConnections()
    }

    func remove(_ connection: SavedConnection) {
        let wasActive = connection.id == activeConnectionID
        if wasActive { libraryService.logout() }
        try? connectionStore?.delete(id: connection.id)
        if wasActive {
            let provider = connectionStore?.activeConnection?.provider ?? .silo
            let service = Self.makeService(provider: provider, store: connectionStore, credentialStorage: credentialStorage)
            adopt(service)
            Task { await service.restoreSavedSessionIfNeeded() }
        } else {
            refreshConnections()
        }
    }

    private func wire(_ service: LibraryService) {
        service.onAuthenticated = { [weak self] connection, user in
            guard let self else { return }
            self.refreshConnections()
            self.onAuthenticated?(connection, user)
        }
        service.onJellyfinCredentialRevoked = { [weak self] id in
            guard let self else { return }
            self.refreshConnections()
            Task {
                guard self.connectionStore?.hasCredential(id: id) == false else { return }
                await self.unifiedLibrary.unregisterSession(providerID: UnifiedProviderMapping.mediaServerID(connectionID: id))
            }
        }
    }

    static func makeService(provider: MediaServerProvider, store: ConnectionStore?,
                                    credentialStorage: any SessionStorage = KeychainStore(),
                                    restoresActive: Bool = true) -> LibraryService {
        let adapter = MediaServerAdapterFactory.adapter(for: provider) ?? SiloMediaServerAdapter()
        if restoresActive {
            return LibraryService(keychain: credentialStorage, connectionStore: store, adapter: adapter)
        }
        // A connect-screen service must not restore the currently active session.
        return LibraryService(keychain: credentialStorage, connectionStore: store, adapter: adapter, restoresActiveSession: false)
    }
}

enum AppTab: String, CaseIterable, Identifiable {
    case home = "Home", movies = "Movies", shows = "TV Shows", live = "Live TV", sports = "Sports", discover = "Discover", settings = "Settings"
    var id: String { rawValue }
    var icon: String {
        switch self { case .home: "house.fill"; case .movies: "film.fill"; case .shows: "tv.fill"; case .live: "dot.radiowaves.left.and.right"; case .sports: "sportscourt.fill"; case .discover: "sparkle.magnifyingglass"; case .settings: "gearshape.fill" }
    }
    /// Home and Movies/TV stay reachable with any/no provider; Discover still requires the media
    /// server-backed trending availability flow.
    var needsMediaServer: Bool { self == .discover }
}
