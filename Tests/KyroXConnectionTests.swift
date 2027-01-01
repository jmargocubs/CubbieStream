// host-test-extra: CubbieStreamPlayerLab/App/AppViewModel.swift
// host-test-extra: CubbieStreamPlayerLab/Sports/SportsHubCatalog.swift
// host-test-extra: CubbieStreamPlayerLab/Sports/SportsHubPresentation.swift
// host-test-extra: CubbieStreamPlayerLab/Sports/SportsHubStore.swift
// host-test-extra: CubbieStreamPlayerLab/Sports/SportsNetworkFeed.swift
// host-test-extra: CubbieStreamPlayerLab/Sports/SportsSoccerRegistry.swift
import Foundation

/// First launch without any server, independent saved connections (including two of one type),
/// connection persistence across relaunch, and per-provider session restore.
private final class MemoryMetadata: ConnectionMetadataStorage {
    var values: [String: Data] = [:]
    func read(key: String) throws -> Data? { values[key] }
    func write(_ data: Data, key: String) throws { values[key] = data }
}

private final class MemoryCredentials: SessionStorage {
    var values: [String: String] = [:]
    func save(_ value: String, account: String) throws { values[account] = value }
    func read(account: String) -> String? { values[account] }
    func delete(account: String) { values.removeValue(forKey: account) }
}

@main
struct KyroXConnectionTests {
    static let identity = MediaBrowserClientIdentity(client: "Kyro X", device: "iPhone", deviceID: "dev-1", version: "1.0")

    @MainActor static func main() throws {
        try firstLaunchWithoutAnyServer()
        try independentConnectionsPersist()
        try sessionsRestorePerProvider()
        try appModelSwitchesConnections()
        print("Kyro X connection tests passed")
    }

    @MainActor static func firstLaunchWithoutAnyServer() throws {
        let store = try ConnectionStore(metadata: MemoryMetadata(), credentials: MemoryCredentials())
        let model = AppViewModel(connectionStore: store, credentialStorage: MemoryCredentials(),
                                 notificationScheduler: HayReelMemoryNotificationScheduler())
        precondition(!model.hasConnections && model.activeConnection == nil)
        precondition(!model.libraryService.isAuthenticated, "No server is required or assumed at launch")
        precondition(AppTab.live.needsMediaServer == false && AppTab.settings.needsMediaServer == false)
        precondition(!AppTab.home.needsMediaServer && AppTab.discover.needsMediaServer,
                     "Home remains available for connected IPTV without a media server")
        precondition(!AppTab.movies.needsMediaServer && !AppTab.shows.needsMediaServer,
                     "Movies and TV Shows can browse IPTV VOD without a media server")
        precondition(model.makeConnectService(provider: .plex) == nil, "Planned providers cannot connect")
        let emby = model.makeConnectService(provider: .emby)
        precondition(emby?.provider == .emby && emby?.isAuthenticated == false)
        let jellyfin = model.makeConnectService(provider: .jellyfin)
        precondition(jellyfin?.provider == .jellyfin && jellyfin?.isAuthenticated == false)
        precondition(model.makeConnectService(provider: .silo)?.provider == .silo)
    }

    static func independentConnectionsPersist() throws {
        let metadata = MemoryMetadata(), credentials = MemoryCredentials()
        let store = try ConnectionStore(metadata: metadata, credentials: credentials)
        let den = try store.saveSession("cred-den", provider: .jellyfin, connectionID: nil, displayName: "Den",
                                        serverURL: "https://den.example.test/jellyfin", serverID: nil, userID: "u1")
        let cabin = try store.saveSession("cred-cabin", provider: .jellyfin, connectionID: nil, displayName: "  ",
                                          serverURL: "https://cabin.example.test", serverID: nil, userID: "u9")
        precondition(den.id != cabin.id, "Two Jellyfin servers are two connections")
        precondition(cabin.displayName == "Jellyfin", "A blank name falls back to the provider name")
        precondition(store.activeConnectionID == cabin.id)
        // Signing in to the same server as the same user again reuses that connection.
        let again = try store.saveSession("cred-den-2", provider: .jellyfin, connectionID: nil, displayName: "",
                                          serverURL: "https://den.example.test/jellyfin", serverID: nil, userID: "u1")
        precondition(again.id == den.id && again.displayName == "Den" && store.connections.count == 2)
        precondition(store.credential(for: den.id) == "cred-den-2")
        let silo = try store.saveSession("silo-cred", provider: .silo, connectionID: nil, displayName: "Silo Home",
                                         serverURL: "https://silo.example.test", serverID: nil, userID: "s1")
        precondition(store.connections.count == 3 && store.activeConnectionID == silo.id)
        precondition(store.activeCredential(for: .jellyfin) == nil, "A credential is only handed to its own provider")
        precondition(store.activeCredential(for: .silo) == "silo-cred")
        // Re-authenticating an existing connection cannot change its provider.
        do {
            _ = try store.saveSession("x", provider: .silo, connectionID: den.id, displayName: "", serverURL: "https://den.example.test/jellyfin", serverID: nil, userID: "u1")
            preconditionFailure("Provider of an existing connection must not change")
        } catch {}

        store.clearCredential(id: cabin.id)
        precondition(!store.hasCredential(id: cabin.id) && store.connections.contains { $0.id == cabin.id },
                     "Sign-out keeps the connection")
        try store.rename(id: den.id, to: "Living Room")
        do { try store.rename(id: den.id, to: "   "); preconditionFailure("Empty names are rejected") } catch {}

        // Relaunch: a new store over the same storage sees the same connections and active ID.
        let reopened = try ConnectionStore(metadata: metadata, credentials: credentials)
        precondition(reopened.connections.count == 3 && reopened.activeConnectionID == silo.id)
        precondition(reopened.connections.first { $0.id == den.id }?.displayName == "Living Room")
        precondition(reopened.credential(for: den.id) == "cred-den-2" && !reopened.hasCredential(id: cabin.id))

        try reopened.delete(id: silo.id)
        precondition(reopened.credential(for: silo.id) == nil && reopened.connections.count == 2)
        precondition(reopened.activeConnectionID != nil && reopened.activeConnectionID != silo.id)
    }

    @MainActor static func sessionsRestorePerProvider() throws {
        let credentials = MemoryCredentials()
        let store = try ConnectionStore(metadata: MemoryMetadata(), credentials: credentials)
        let jellyfin = JellyfinMediaServerAdapter(identity: identity)
        let session = MediaServerSession(serverURL: URL(string: "https://den.example.test/jellyfin")!,
                                         userID: "u1", userName: "Jon", credential: "tok")
        let connection = try store.saveSession(try jellyfin.storedCredential(for: session), provider: .jellyfin,
                                               connectionID: nil, displayName: "Den",
                                               serverURL: session.serverURL.absoluteString, serverID: nil, userID: "u1")
        let keychain = MemoryCredentials()

        let restored = LibraryService(keychain: keychain, connectionStore: store, adapter: jellyfin, introDB: nil)
        precondition(restored.canRetryJellyfinValidation && restored.provider == .jellyfin)
        precondition(restored.serverURL == session.serverURL && restored.connectionID == connection.id)

        let emby = EmbyMediaServerAdapter(identity: identity)
        let embySession = MediaServerSession(serverURL: URL(string: "https://vault.example.test/emby")!,
                                             userID: "u2", userName: "Alice", credential: "tok")
        let embyConnection = try store.saveSession(try emby.storedCredential(for: embySession), provider: .emby,
                                                   connectionID: nil, displayName: "Vault",
                                                   serverURL: embySession.serverURL.absoluteString, serverID: nil, userID: "u2")
        let restoredEmby = LibraryService(keychain: keychain, connectionStore: store, adapter: emby, introDB: nil)
        precondition(restoredEmby.isAuthenticated && restoredEmby.provider == .emby)
        precondition(restoredEmby.serverURL == embySession.serverURL && restoredEmby.connectionID == embyConnection.id)

        let wrongProvider = LibraryService(keychain: keychain, connectionStore: store,
                                           adapter: SiloMediaServerAdapter(), introDB: nil)
        precondition(!wrongProvider.isAuthenticated, "A Jellyfin credential never restores into Silo")

        let connectScreen = LibraryService(keychain: keychain, connectionStore: store, adapter: jellyfin,
                                           introDB: nil, restoresActiveSession: false)
        precondition(!connectScreen.isAuthenticated && connectScreen.connectionID == nil)

        // A credential saved for another address is not used with this connection.
        let moved = MediaServerSession(serverURL: URL(string: "https://other.example.test")!,
                                       userID: "u1", userName: "Jon", credential: "tok")
        try store.replaceCredential(try jellyfin.storedCredential(for: moved), for: connection.id)
        let mismatched = LibraryService(keychain: keychain, connectionStore: store, adapter: jellyfin, introDB: nil)
        precondition(!mismatched.isAuthenticated)
    }

    @MainActor static func appModelSwitchesConnections() throws {
        let store = try ConnectionStore(metadata: MemoryMetadata(), credentials: MemoryCredentials())
        let silo = try store.saveSession(
            try SiloMediaServerAdapter().storedCredential(for: MediaServerSession(
                serverURL: URL(string: "https://silo.example.test")!, userID: "s1", userName: "S", credential: "st")),
            provider: .silo, connectionID: nil, displayName: "Silo", serverURL: "https://silo.example.test",
            serverID: nil, userID: "s1")
        let jellyfinAdapter = JellyfinMediaServerAdapter(identity: identity)
        let jellyfin = try store.saveSession(
            try jellyfinAdapter.storedCredential(for: MediaServerSession(
                serverURL: URL(string: "https://den.example.test")!, userID: "u1", userName: "J", credential: "jt")),
            provider: .jellyfin, connectionID: nil, displayName: "Den", serverURL: "https://den.example.test",
            serverID: nil, userID: "u1")
        let embyAdapter = EmbyMediaServerAdapter(identity: identity)
        let emby = try store.saveSession(
            try embyAdapter.storedCredential(for: MediaServerSession(
                serverURL: URL(string: "https://vault.example.test")!, userID: "e1", userName: "E", credential: "et")),
            provider: .emby, connectionID: nil, displayName: "Vault", serverURL: "https://vault.example.test",
            serverID: nil, userID: "e1")
        let model = AppViewModel(connectionStore: store, credentialStorage: MemoryCredentials(),
                                 notificationScheduler: HayReelMemoryNotificationScheduler())
        precondition(model.activeConnectionID == emby.id && model.libraryService.provider == .emby)
        precondition(model.libraryService.isAuthenticated)
        let generation = model.serviceGeneration
        model.selectConnection(jellyfin.id)
        precondition(model.activeConnectionID == jellyfin.id && model.libraryService.provider == .jellyfin)
        precondition(model.libraryService.canRetryJellyfinValidation && model.serviceGeneration == generation + 1)
        model.selectConnection(silo.id)
        precondition(model.activeConnectionID == silo.id && model.libraryService.provider == .silo)
        precondition(model.libraryService.isAuthenticated && model.serviceGeneration == generation + 2)
        model.rename(silo, to: "Basement Silo")
        precondition(model.activeConnection?.displayName == "Basement Silo")
    }
}
