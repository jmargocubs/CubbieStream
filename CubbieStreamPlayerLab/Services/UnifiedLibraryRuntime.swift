import Foundation
import Observation
import CryptoKit

func nativeSiloProviderID(_ session: SiloNativeSession) -> UnifiedProviderID {
    let scope = "\(session.serverURL)|\(session.accountID)|\(session.profileID)"
    let digest = SHA256.hash(data: Data(scope.utf8)).map { String(format: "%02x", $0) }.joined()
    return UnifiedProviderID("silo-native:\(digest)")
}

private actor NativeSiloPlaybackReporter: PlaybackReportTransport {
    let providerID: UnifiedProviderID
    let sessionID: String
    let installationID: String
    private var sequence = 0

    init(providerID: UnifiedProviderID, sessionID: String, installationID: String) {
        self.providerID = providerID; self.sessionID = sessionID; self.installationID = installationID
    }

    func send(_ event: PlaybackReportEvent) async throws {
        let connection = await SiloNativeConnection()
        guard let session = try await connection.validSession(),
              nativeSiloProviderID(session) == providerID,
              let url = URL(string: session.serverURL) else { throw MediaServerError.unauthorized }
        let client = try SiloNativeCollectionsClient(serverURL: url)
        let identity = try SiloNativeIdentity(accountID: session.accountID, profileID: session.profileID,
                                              profileToken: session.profileToken)
        sequence += 1
        switch event {
        case .start(let ticks, let paused):
            try await client.progress(sessionID: sessionID, installationID: installationID, sequence: sequence,
                                      seconds: Double(ticks ?? 0) / 10_000_000, paused: paused,
                                      bearer: session.accessToken, identity: identity)
        case .progress(let ticks, let paused):
            try await client.progress(sessionID: sessionID, installationID: installationID, sequence: sequence,
                                      seconds: Double(ticks) / 10_000_000, paused: paused,
                                      bearer: session.accessToken, identity: identity)
        case .stop(let ticks):
            try await client.stop(sessionID: sessionID, installationID: installationID, sequence: sequence,
                                  seconds: ticks.map { Double($0) / 10_000_000 },
                                  bearer: session.accessToken, identity: identity)
        }
    }
}

private struct NativeCollectionKey: Codable {
    let id: String
    let libraryID: String?
    let personal: Bool

    var encoded: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = (try? encoder.encode(self)) ?? Data()
        return "native:" + data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    init(id: String, libraryID: String?, personal: Bool) {
        self.id = id; self.libraryID = libraryID; self.personal = personal
    }

    init?(_ encoded: String) {
        guard encoded.hasPrefix("native:") else { return nil }
        var base64 = String(encoded.dropFirst(7)).replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data = Data(base64Encoded: base64), let value = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        self = value
    }
}

struct UnifiedProviderOption: Identifiable, Hashable, Sendable {
    let id: UnifiedProviderID
    let name: String
}

/// In-memory only: signed artwork is never written to the unified index.
private final class UnifiedArtworkSeeds: @unchecked Sendable {
    private final class Entry {
        let item: MediaItem
        let deadline = Date().addingTimeInterval(600)
        init(_ item: MediaItem) { self.item = item }
    }
    private let cache: NSCache<NSString, Entry> = {
        let cache = NSCache<NSString, Entry>()
        cache.countLimit = 4000
        return cache
    }()

    func store(_ item: MediaItem, for key: String) {
        guard item.imageURL != nil || item.backdropURL != nil || item.thumbURL != nil else { return }
        cache.setObject(Entry(item), forKey: key as NSString)
    }

    func item(for key: String) -> MediaItem? {
        guard let entry = cache.object(forKey: key as NSString) else { return nil }
        let urls = [entry.item.imageURL, entry.item.backdropURL, entry.item.thumbURL].compactMap { $0 }
        let expiration = urls.compactMap { url in
            URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                .first { $0.name == "exp" }?.value.flatMap(Double.init)
        }.filter { $0 > 1_000_000_000 }.min()
        guard entry.deadline > Date(),
              expiration.map({ $0 > Date().timeIntervalSince1970 + 10 }) ?? true else { return nil }
        return entry.item
    }
}

extension SiloNativeMember {
    func mediaItem(kind: MediaKind) -> MediaItem {
        MediaItem(id: contentID, title: title, subtitle: year.map(String.init) ?? "", kind: kind,
                  imageURL: poster, backdropURL: backdrop, thumbURL: still, accent: "purple",
                  overview: overview, year: year, runtimeMinutes: runtimeMinutes, dateCreated: dateAdded,
                  isPlayed: played ?? false,
                  resumePositionTicks: seconds.flatMap { Int64(exactly: ($0 * 10_000_000).rounded()) } ?? 0,
                  seriesName: seriesName, seriesID: seriesID, seasonNumber: season, episodeNumber: episode,
                  tmdbID: tmdbID, tvdbID: tvdbID, imdbID: imdbID)
    }
}

struct UnifiedCollectionContents: Hashable {
    let members: Set<String>
    let records: [UnifiedLibraryItem]
}

struct HomeActivityReadKey: Hashable, Sendable {
    let profile: String
    let sourceScope: String
    let providers: [UnifiedProviderID]
    let revision: Int
}

struct HomeActivityRead: Sendable {
    let signals: UniversalHomeSignals
    let latest: UniversalHomeSignals
}

/// Native v2 IDs never enter the MediaBrowser adapter namespace.
private actor UnifiedNativeSiloSource: UnifiedLibraryProviderSource {
    nonisolated var catalogRevision: Int { 1 }
    let providerID: UnifiedProviderID
    let session: SiloNativeSession
    private let artwork: UnifiedArtworkSeeds
    private var cursors: [UnifiedMediaKind: String] = [:]
    private var nextOffsets: [UnifiedMediaKind: Int] = [:]
    private var seen: [UnifiedMediaKind: Set<String>] = [:]

    init(session: SiloNativeSession, artwork: UnifiedArtworkSeeds) {
        self.session = session
        self.artwork = artwork
        providerID = nativeSiloProviderID(session)
    }

    func page(kind: UnifiedMediaKind, offset: Int, limit: Int) async throws -> UnifiedLibraryPage {
        guard kind == .movie || kind == .series, let url = URL(string: session.serverURL) else {
            return UnifiedLibraryPage(items: [], totalCount: 0, nextOffset: nil)
        }
        let client = try SiloNativeCollectionsClient(serverURL: url)
        let identity = try SiloNativeIdentity(accountID: session.accountID, profileID: session.profileID,
                                              profileToken: session.profileToken)
        if offset == 0 { cursors[kind] = nil; nextOffsets[kind] = 0; seen[kind] = [] }
        guard offset == nextOffsets[kind, default: 0] else { throw UnifiedLibraryIndexError.providerPageDidNotAdvance }
        let connection = await SiloNativeConnection()
        guard let current = try await connection.validSession(), nativeSiloProviderID(current) == providerID else {
            throw MediaServerError.unauthorized
        }
        let page: SiloNativeCollectionsClient.CatalogPage
        do {
            page = try await client.catalogPage(type: kind == .movie ? "movie" : "series",
                cursor: cursors[kind], bearer: current.accessToken, identity: identity)
        } catch SiloNativeCollectionsError.unauthorized {
            guard let renewed = try await connection.refreshAfterRejection(rejectedAccessToken: current.accessToken),
                  nativeSiloProviderID(renewed) == providerID else { throw MediaServerError.unauthorized }
            page = try await client.catalogPage(type: kind == .movie ? "movie" : "series",
                cursor: cursors[kind], bearer: renewed.accessToken, identity: identity)
        }
        if let next = page.nextCursor {
            guard seen[kind, default: []].insert(next).inserted, !page.items.isEmpty else {
                throw SiloNativeCollectionsError.incompletePage
            }
            cursors[kind] = next
        }
        nextOffsets[kind] = offset + page.items.count
        let items: [UnifiedLibraryItem] = page.items.compactMap { row in
            let media = row.mediaItem(kind: kind == .movie ? .movie : .series)
            artwork.store(media, for: "\(providerID.rawValue):\(row.contentID)")
            return UnifiedProviderMapping.item(media, providerID: providerID)
        }
        return UnifiedLibraryPage(items: items, totalCount: nil,
                                  nextOffset: page.nextCursor == nil ? nil : offset + page.items.count)
    }
}

/// Adapts one saved media-server session to the disk index without exposing its credential.
@MainActor
private final class UnifiedMediaServerSource: UnifiedLibraryProviderSource {
    let providerID: UnifiedProviderID
    nonisolated let catalogScope: String?
    let adapter: any MediaServerAdapter
    let session: MediaServerSession
    private let artwork: UnifiedArtworkSeeds

    init(providerID: UnifiedProviderID, adapter: any MediaServerAdapter, session: MediaServerSession,
         artwork: UnifiedArtworkSeeds) {
        self.providerID = providerID; self.adapter = adapter; self.session = session
        let account = (try? JSONEncoder().encode([session.serverURL.absoluteString, session.userID])) ?? Data()
        catalogScope = SHA256.hash(data: account).map { String(format: "%02x", $0) }.joined()
        self.artwork = artwork
    }

    func page(kind: UnifiedMediaKind, offset: Int, limit: Int) async throws -> UnifiedLibraryPage {
        guard kind == .movie || kind == .series else {
            return UnifiedLibraryPage(items: [], totalCount: 0, nextOffset: nil)
        }
        let page = if kind == .movie {
            try await adapter.movieCatalogPage(session: session, startIndex: offset)
        } else {
            try await adapter.libraryPage(session: session, kind: .series, startIndex: offset,
                                          sort: .title, genre: nil, watchFilter: .all)
        }
        for item in page.items { artwork.store(item, for: "\(providerID.rawValue):\(item.id)") }
        let items = page.items.compactMap { UnifiedProviderMapping.item($0, providerID: providerID) }
        let next = offset + page.items.count < page.totalCount ? offset + page.items.count : nil
        return UnifiedLibraryPage(items: items, totalCount: page.totalCount, nextOffset: next)
    }
}

/// Adapts an Xtream account's existing disk-backed movie/series catalog. This does not perform
/// authentication or copy server addresses/credentials into the unified index.
@MainActor
private final class UnifiedXtreamSource: UnifiedLibraryProviderSource {
    let providerID: UnifiedProviderID
    nonisolated var catalogRevision: Int { 1 }
    private let uuid: UUID
    private let service: IPTVService

    init(uuid: UUID, service: IPTVService) {
        self.uuid = uuid; self.service = service
        providerID = UnifiedProviderMapping.iptvID(providerID: uuid)
    }

    func page(kind: UnifiedMediaKind, offset: Int, limit: Int) async throws -> UnifiedLibraryPage {
        guard kind == .movie || kind == .series else {
            return UnifiedLibraryPage(items: [], totalCount: 0, nextOffset: nil)
        }
        let catalogKind: IPTVVODKind = kind == .movie ? .movie : .series
        guard !service.needsVODMetadataMigration(providerID: uuid, kind: catalogKind) else {
            throw IPTVError.unsupportedResponse
        }
        let page = try await service.vodPage(providerID: uuid, kind: catalogKind,
                                             startIndex: offset, limit: limit)
        let items = page.items.compactMap { UnifiedProviderMapping.item($0, providerID: providerID) }
        let next = offset + page.items.count < page.totalCount ? offset + page.items.count : nil
        return UnifiedLibraryPage(items: items, totalCount: page.totalCount, nextOffset: next)
    }
}

/// App-lifetime owner for provider registration, once-per-index imports, and bounded queries.
/// The index contains metadata and opaque provider item IDs only; credentials stay in their
/// existing stores and are used transiently to restore provider sessions.
@MainActor
@Observable
final class UnifiedLibraryRuntime {
    @ObservationIgnored private var collectionScopeCache: [String: (Date, Bool)] = [:]
    @ObservationIgnored private var collectionContentCache: [String: (Date, UnifiedCollectionContents)] = [:]
    private struct CollectionRead {
        let task: Task<UnifiedCollectionContents, Error>
        var waiters: Set<UUID>
    }
    @ObservationIgnored private var collectionReads: [String: CollectionRead] = [:]
    private(set) var isPreparing = false
    private(set) var homeSourcesReady = false
    private(set) var preparationError: String?
    private(set) var providers: [UnifiedProviderOption] = []
    private(set) var catalogGeneration = 0
    @ObservationIgnored private let connectionStore: ConnectionStore?
    @ObservationIgnored private let index: UnifiedLibraryIndex
    @ObservationIgnored private let snapshotIO: UnifiedLibraryIndex
    @ObservationIgnored private let artworkSeeds = UnifiedArtworkSeeds()
    @ObservationIgnored private let nativeDetailCache = SiloNativeCollectionsClient.DetailCache()
    @ObservationIgnored private let nativePlaybackReads = SiloNativeCollectionsClient.PlaybackReads()
    @ObservationIgnored private let homeActivityReads = ScopedReadCache<HomeActivityReadKey, HomeActivityRead>(limit: 8)
    private var serverSessions: [UnifiedProviderID: (any MediaServerAdapter, MediaServerSession)] = [:]
    private var nativeSilo: SiloNativeSession?
    @ObservationIgnored private let nativeSessionReader: @MainActor () async throws -> SiloNativeSession?
    private func activeNativeSession(for providerID: UnifiedProviderID) async throws -> SiloNativeSession? {
        guard let nativeSilo, nativeSiloProviderID(nativeSilo) == providerID else { return nil }
        guard let renewed = try await nativeSessionReader(),
              nativeSiloProviderID(renewed) == providerID,
              self.nativeSilo.map(nativeSiloProviderID) == providerID else { throw MediaServerError.unauthorized }
        self.nativeSilo = renewed
        return renewed
    }
    @ObservationIgnored private var iptvService: IPTVService?
    private var needsPrepareAgain = false

    init(connectionStore: ConnectionStore?, directory: URL? = nil,
         nativeSessionReader: @escaping @MainActor () async throws -> SiloNativeSession? = {
             try await SiloNativeConnection().validSession()
         }) {
        self.connectionStore = connectionStore
        self.nativeSessionReader = nativeSessionReader
        let root = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let storage = directory ?? root.appendingPathComponent("KyroUnifiedLibrary", isDirectory: true)
        index = UnifiedLibraryIndex(directory: storage)
        snapshotIO = UnifiedLibraryIndex(directory: storage)
    }

    func registerSession(providerID: UnifiedProviderID, adapter: any MediaServerAdapter, session: MediaServerSession, name: String? = nil) async {
        serverSessions[providerID] = (adapter, session)
        await index.register(UnifiedMediaServerSource(providerID: providerID, adapter: adapter, session: session, artwork: artworkSeeds))
        if !providers.contains(where: { $0.id == providerID }) {
            providers.append(UnifiedProviderOption(id: providerID, name: name ?? providerID.rawValue))
        }
        catalogGeneration &+= 1
    }

    func unregisterSession(providerID: UnifiedProviderID) async {
        serverSessions[providerID] = nil
        await index.unregister(providerID: providerID)
        providers.removeAll { $0.id == providerID }
        catalogGeneration &+= 1
    }

    func registerNativeSilo(_ session: SiloNativeSession) async {
        if let nativeSilo, nativeSiloProviderID(nativeSilo) == nativeSiloProviderID(session) {
            self.nativeSilo = session
            return
        }
        if let former = nativeSilo, nativeSiloProviderID(former) != nativeSiloProviderID(session) {
            await unregisterNativeSilo()
        }
        nativeSilo = session
        let source = UnifiedNativeSiloSource(session: session, artwork: artworkSeeds)
        await index.register(source)
        providers.removeAll { $0.id == source.providerID }
        providers.append(UnifiedProviderOption(id: source.providerID, name: "Silo · \(session.profileName)"))
        catalogGeneration &+= 1
    }

    func prepareNativeCatalog() async {
        if let nativeSilo { await refreshIfNeeded(providerID: nativeSiloProviderID(nativeSilo)) }
    }

    static func homeScope(connections: [SavedConnection], native: SiloNativeSession?, iptvIDs: [UUID]) -> String {
        var keys = connections.map { [$0.id, $0.provider.rawValue, $0.serverURL, $0.userID ?? ""] }
        if let native { keys.append([nativeSiloProviderID(native).rawValue]) }
        keys += iptvIDs.map { ["iptv", $0.uuidString] }
        let data = (try? JSONEncoder().encode(keys.sorted { $0.lexicographicallyPrecedes($1) })) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func homeSourcesMatch(connections: [SavedConnection], native: SiloNativeSession?, iptvIDs: [UUID]) -> Bool {
        guard homeSourcesReady, native.map(nativeSiloProviderID) == nativeSilo.map(nativeSiloProviderID) else { return false }
        for (id, (_, session)) in serverSessions {
            guard connections.contains(where: {
                UnifiedProviderMapping.mediaServerID(connectionID: $0.id) == id &&
                    $0.serverURL == session.serverURL.absoluteString && $0.userID == session.userID
            }) else { return false }
        }
        let vod = Set(iptvIDs.map(UnifiedProviderMapping.iptvID))
        return providers.allSatisfy { !$0.id.rawValue.hasPrefix("xtream:") || vod.contains($0.id) }
    }

    func homeMissingServerCount(connections: [SavedConnection]) -> Int {
        connections.filter { serverSessions[UnifiedProviderMapping.mediaServerID(connectionID: $0.id)] == nil }.count
    }

    func homeSnapshot(profile: String, scope: String) async -> UniversalHomeSnapshot? {
        await snapshotIO.homeSnapshot(profile: profile, scope: scope)
    }

    func saveHomeSnapshot(_ value: UniversalHomeSnapshot, profile: String) async throws {
        try await snapshotIO.saveHomeSnapshot(value, profile: profile)
    }

    func invalidateHomeSnapshot(profile: String, unlessScope scope: String) async {
        await snapshotIO.invalidateHomeSnapshot(profile: profile, unlessScope: scope)
    }

    func unregisterNativeSilo() async {
        guard let session = nativeSilo else { return }
        let id = nativeSiloProviderID(session)
        await index.unregister(providerID: id)
        nativeSilo = nil
        providers.removeAll { $0.id == id }
        catalogGeneration &+= 1
    }

    func prepare(iptv: IPTVService) async {
        iptvService = iptv
        guard !isPreparing else { needsPrepareAgain = true; return }
        isPreparing = true; preparationError = nil
        homeSourcesReady = false
        let started = ProcessInfo.processInfo.systemUptime
        defer {
            isPreparing = false
            ArtworkDiagnostics.record(.providers, "prepare ready=\(homeSourcesReady) cancelled=\(Task.isCancelled) ms=\(ArtworkDiagnostics.milliseconds(since: started))")
        }
        var current = Set<UnifiedProviderID>()
        var restored: [UnifiedProviderID: (any MediaServerAdapter, MediaServerSession)] = [:]
        var jellyfin: [(SavedConnection, String, JellyfinMediaServerAdapter, MediaServerSession)] = []
        var emby: [(SavedConnection, String, EmbyMediaServerAdapter, MediaServerSession)] = []
        for connection in connectionStore?.connections ?? [] {
            guard connection.provider.isAvailable,
                  let credential = connectionStore?.credential(for: connection.id),
                  let adapter = MediaServerAdapterFactory.adapter(for: connection.provider),
                  let session = adapter.restoreSession(from: credential) else { continue }
            if connection.provider == .jellyfin {
                guard let adapter = adapter as? JellyfinMediaServerAdapter,
                      connection.serverURL == session.serverURL.absoluteString,
                      connection.userID == session.userID else { continue }
                jellyfin.append((connection, credential, adapter, session))
                continue
            }
            if connection.provider == .emby {
                guard let adapter = adapter as? EmbyMediaServerAdapter,
                      connection.serverURL == session.serverURL.absoluteString,
                      connection.userID == session.userID else { continue }
                emby.append((connection, credential, adapter, session))
                continue
            }
            let id = UnifiedProviderMapping.mediaServerID(connectionID: connection.id)
            current.insert(id)
            restored[id] = (adapter, session)
        }
        // Inactive saved Jellyfin accounts can also feed the unified catalog. Verify their tokens
        // before registration, without changing the other providers' restore rules.
        await withTaskGroup(of: (Int, Bool, Bool).self) { group in
            for (offset, (_, _, adapter, session)) in jellyfin.enumerated() {
                group.addTask {
                    do {
                        _ = try await adapter.validateJellyfinSession(session)
                        return (offset, true, false)
                    } catch JellyfinAPIError.unauthorized {
                        return (offset, false, true)
                    } catch {
                        return (offset, false, false)
                    }
                }
            }
            for await (offset, verified, revoked) in group {
                let (connection, credential, adapter, session) = jellyfin[offset]
                ArtworkDiagnostics.record(.providers, "validate provider=jellyfin verified=\(verified) rejected=\(revoked)")
                guard !Task.isCancelled, connectionStore?.credential(for: connection.id) == credential else { continue }
                if revoked { connectionStore?.clearCredential(id: connection.id) }
                if verified {
                    let id = UnifiedProviderMapping.mediaServerID(connectionID: connection.id)
                    current.insert(id)
                    restored[id] = (adapter, session)
                }
            }
        }
        // Inactive saved Emby accounts similarly feed the unified catalog.
        await withTaskGroup(of: (Int, Bool, Bool).self) { group in
            for (offset, (_, _, adapter, session)) in emby.enumerated() {
                group.addTask {
                    do {
                        _ = try await adapter.validateEmbySession(session)
                        return (offset, true, false)
                    } catch EmbyAPIError.unauthorized {
                        return (offset, false, true)
                    } catch {
                        return (offset, false, false)
                    }
                }
            }
            for await (offset, verified, revoked) in group {
                let (connection, credential, adapter, session) = emby[offset]
                ArtworkDiagnostics.record(.providers, "validate provider=emby verified=\(verified) rejected=\(revoked)")
                guard !Task.isCancelled, connectionStore?.credential(for: connection.id) == credential else { continue }
                if revoked { connectionStore?.clearCredential(id: connection.id) }
                if verified {
                    let id = UnifiedProviderMapping.mediaServerID(connectionID: connection.id)
                    current.insert(id)
                    restored[id] = (adapter, session)
                }
            }
        }
        if Task.isCancelled {
            if needsPrepareAgain {
                needsPrepareAgain = false
                Task { await prepare(iptv: iptv) }
            }
            return
        }
        if let nativeSilo {
            // Native restore owns its registration and import. Re-registering it here
            // advances the index generation while its paginated import is suspended,
            // causing a valid completed import to be discarded.
            current.insert(nativeSiloProviderID(nativeSilo))
        }
        // Publish atomically; an unrelated provider refresh must not temporarily
        // make the current account's artwork keys disappear between actor hops.
        serverSessions = restored
        ArtworkDiagnostics.record(.providers, "registered mediaServers=\(restored.count) nativeSilo=\(nativeSilo != nil) iptv=\(iptv.providers.count)")
        for (id, (adapter, session)) in restored {
            await index.register(UnifiedMediaServerSource(providerID: id, adapter: adapter, session: session, artwork: artworkSeeds))
        }
        for provider in iptv.providers where provider.kind == .xtream {
            let id = UnifiedProviderMapping.iptvID(providerID: provider.id)
            current.insert(id)
            await index.register(UnifiedXtreamSource(uuid: provider.id, service: iptv))
        }
        for provider in providers where !current.contains(provider.id) {
            await index.unregister(providerID: provider.id)
            serverSessions[provider.id] = nil
        }
        providers = (connectionStore?.connections.compactMap { connection -> UnifiedProviderOption? in
            let id = UnifiedProviderMapping.mediaServerID(connectionID: connection.id)
            return current.contains(id) ? UnifiedProviderOption(id: id, name: connection.displayName) : nil
        } ?? []) + (nativeSilo.map { [UnifiedProviderOption(id: nativeSiloProviderID($0), name: "Silo · \($0.profileName)")] } ?? []) + iptv.providers.filter { $0.kind == .xtream }.map {
            UnifiedProviderOption(id: UnifiedProviderMapping.iptvID(providerID: $0.id), name: $0.name)
        }
        catalogGeneration &+= 1
        homeSourcesReady = true
        for provider in iptv.providers where provider.kind == .xtream {
            if iptv.needsVODMetadataMigration(providerID: provider.id, kind: .movie) {
                do { try await iptv.refreshVODCatalog(providerID: provider.id, kind: .movie) }
                catch { preparationError = "One or more IPTV movie catalogs could not be refreshed." }
            }
            if iptv.needsVODMetadataMigration(providerID: provider.id, kind: .series) {
                do { try await iptv.refreshVODCatalog(providerID: provider.id, kind: .series) }
                catch { preparationError = "One or more IPTV series catalogs could not be refreshed." }
            }
        }
        for id in current where !id.rawValue.hasPrefix("silo-native:") {
            await refreshIfNeeded(providerID: id)
        }
        if needsPrepareAgain {
            needsPrepareAgain = false
            isPreparing = false
            await prepare(iptv: iptv)
        }
    }

    func query(_ query: UnifiedLibraryQuery) async throws -> UnifiedLibraryPage {
        try await index.query(query)
    }

    func movies(_ query: MoviesBrowseQuery, offset: Int = 0, limit: Int = 48) async throws -> MoviesBrowsePage {
        try await index.movies(query, offset: offset, limit: limit)
    }

    func movieCount() async throws -> Int { try await index.movieCount() }

    func movieDiscovery() async throws -> MoviesDiscovery { try await index.movieDiscovery() }

    func series(_ query: MoviesBrowseQuery, offset: Int = 0, limit: Int = 48) async throws -> MoviesBrowsePage {
        try await index.series(query, offset: offset, limit: limit)
    }

    func seriesDiscovery() async throws -> MoviesDiscovery { try await index.seriesDiscovery() }

    func seriesCollectionMembers(providerID: UnifiedProviderID, collectionID: String) async throws -> Set<String> {
        try await collectionContents(providerID: providerID, collectionID: collectionID, kind: .series).members
    }

    func refreshSeries() async {
        for provider in providers {
            guard !Task.isCancelled else { return }
            do {
                if let iptvService, provider.id.rawValue.hasPrefix("xtream:"),
                   let uuid = UUID(uuidString: String(provider.id.rawValue.dropFirst("xtream:".count))) {
                    try await iptvService.refreshVODCatalog(providerID: uuid, kind: .series)
                }
                if try await index.refresh(providerID: provider.id, kind: .series, force: true) != nil {
                    catalogGeneration &+= 1
                }
            } catch { /* Keep the existing snapshot on refresh failure. */ }
        }
    }

    func televisionFeeds() async throws -> [TelevisionFeed] {
        let generation = catalogGeneration
        let contexts = serverSessions
        let artworkScopes = contexts.keys.reduce(into: [UnifiedProviderID: String]()) {
            $0[$1] = homeArtworkScope(for: $1)
        }
        let kinds = TelevisionFeed.Kind.allCases
        let fetched = await withTaskGroup(of: [(UnifiedProviderID, TelevisionFeed.Kind, [MediaItem])].self) { group in
            for (id, (adapter, session)) in contexts {
                group.addTask {
                    var result: [(UnifiedProviderID, TelevisionFeed.Kind, [MediaItem])] = []
                    // One request at a time per provider; never enumerate every episode.
                    for kind in kinds where !Task.isCancelled {
                        let page = try? await adapter.discoveryPage(session: session, kind: kind.discovery, startIndex: 0)
                        result.append((id, kind, Array((page?.items ?? []).prefix(40))))
                    }
                    return result
                }
            }
            var result: [(UnifiedProviderID, TelevisionFeed.Kind, [MediaItem])] = []
            for await values in group { result += values }
            return result
        }
        try Task.checkCancellation()
        var parentIDs = Set<String>()
        for (provider, _, items) in fetched {
            for item in items where item.kind == .episode {
                if let id = item.seriesID { parentIDs.insert(Self.seriesSourceID(provider, id)) }
            }
        }
        let series = try await index.seriesMatching(parentIDs)
        guard generation == catalogGeneration else { throw CancellationError() }
        return kinds.compactMap { kind in
            var seen = Set<String>()
            var rows: [TelevisionFeed.Entry] = []
            for (provider, _, items) in fetched.filter({ $0.1 == kind }).sorted(by: { $0.0.rawValue < $1.0.rawValue }) {
                for item in items where item.kind == .episode {
                    guard let parent = item.seriesID, let show = series[Self.seriesSourceID(provider, parent)],
                          let record = Self.seriesEpisode(item, provider: provider, seriesID: show.id),
                          let source = record.availability.first, seen.insert(source.id).inserted,
                          kind != .resume || MoviePlaybackIntent.resumeSource(for: record) != nil,
                          kind != .nextUp || !item.isPlayed else { continue }
                    if rows.count < 80, let scope = artworkScopes[provider] {
                        rows.append(.init(series: show, episode: item, source: source, artworkScope: scope))
                    }
                }
            }
            return rows.isEmpty ? nil : TelevisionFeed(kind: kind, entries: rows)
        }
    }

    private static func seriesSourceID(_ provider: UnifiedProviderID, _ opaqueID: String) -> String {
        UnifiedAvailability(providerID: provider, providerItemID: opaqueID, isPlayable: false).id
    }

    private static func seriesEpisode(_ item: MediaItem, provider: UnifiedProviderID,
                                      seriesID: String) -> UnifiedLibraryItem? {
        guard item.kind == .episode,
              let identity = UnifiedEpisodeIdentity(parentSeriesID: seriesID, seasonNumber: item.seasonNumber,
                                                   episodeNumber: item.episodeNumber) else { return nil }
        let ids = UnifiedExternalIDs(tmdb: item.tmdbID.map(String.init), tvdb: item.tvdbID.map(String.init), imdb: item.imdbID)
        let source = UnifiedAvailability(providerID: provider, providerItemID: item.id, isPlayable: true,
                                         progress: .init(positionSeconds: Double(item.resumePositionTicks) / 10_000_000,
                                                         isPlayed: item.isPlayed),
                                         quality: item.movieMetadata?.height.map { .init(height: $0, bitrate: nil) })
        return .init(id: source.id, title: item.title, year: item.year, kind: .episode, externalIDs: ids,
                     episode: identity, availability: [source], overview: item.overview,
                     runtimeMinutes: item.runtimeMinutes, rating: item.rating, dateAdded: item.dateCreated)
    }

    func seriesInventory(_ series: UnifiedLibraryItem) async -> SeriesInventory {
        var inventory = SeriesInventory()
        for source in series.availability where !Task.isCancelled {
            do {
                if let (adapter, session) = serverSessions[source.providerID] {
                    let seasons = try await adapter.seasons(session: session, seriesID: source.providerItemID)
                    for season in seasons {
                        guard let number = season.seasonNumber, number >= 0 else { continue }
                        inventory.seasons[number, default: []].append(.init(series: source, seasonID: season.id))
                    }
                    if let feed = try? await adapter.nextUpPage(session: session, seriesID: source.providerItemID, limit: 5),
                       let episode = feed.items.first(where: { $0.kind == .episode && $0.seriesID == source.providerItemID &&
                           !$0.isPlayed && $0.seasonNumber != nil && $0.episodeNumber != nil }),
                       let season = episode.seasonNumber {
                        inventory.nextUp.append((Self.seriesSourceID(source.providerID, episode.id), season))
                    }
                } else if let native = try await activeNativeSession(for: source.providerID),
                          let url = URL(string: native.serverURL) {
                    let client = try SiloNativeCollectionsClient(serverURL: url)
                    let identity = try SiloNativeIdentity(accountID: native.accountID, profileID: native.profileID,
                                                          profileToken: native.profileToken)
                    let seasons = try await client.seasons(seriesID: source.providerItemID,
                                                           bearer: native.accessToken, identity: identity)
                    for season in seasons where season.number >= 0 {
                        inventory.seasons[season.number, default: []].append(.init(series: source,
                                                                                   seasonID: String(season.number)))
                    }
                } else if let iptvService, IPTVVODItemID.parse(source.providerItemID)?.part == .series {
                    let episodes = try await iptvService.seriesEpisodes(itemID: source.providerItemID)
                    for (number, items) in Dictionary(grouping: episodes, by: \.seasonNumber) {
                        guard let number, number >= 0 else { continue }
                        inventory.seasons[number, default: []].append(.init(series: source, seasonID: nil, embedded: items))
                    }
                }
            } catch { inventory.partial = true }
        }
        return inventory
    }

    func seriesSeason(_ number: Int, inventory: SeriesInventory, seriesID: String) async -> SeriesSeasonEpisodes {
        var result = SeriesSeasonEpisodes()
        var records: [UnifiedLibraryItem] = []
        for ref in inventory.seasons[number] ?? [] where !Task.isCancelled {
            do {
                let items: [MediaItem]
                if let season = ref.seasonID {
                    if let native = try await activeNativeSession(for: ref.series.providerID),
                       let number = Int(season), let url = URL(string: native.serverURL) {
                        let client = try SiloNativeCollectionsClient(serverURL: url)
                        let identity = try SiloNativeIdentity(accountID: native.accountID, profileID: native.profileID,
                                                              profileToken: native.profileToken)
                        let episodes = try await client.episodes(seriesID: ref.series.providerItemID,
                            seasonNumber: number, bearer: native.accessToken, identity: identity)
                        items = episodes.map {
                            MediaItem(id: $0.id, title: $0.title, subtitle: "", kind: .episode,
                                      imageURL: $0.still, thumbURL: $0.still, accent: "purple",
                                      overview: $0.overview, seriesID: ref.series.providerItemID,
                                      seasonNumber: $0.seasonNumber, episodeNumber: $0.episodeNumber)
                        }
                    } else {
                    guard let (adapter, session) = serverSessions[ref.series.providerID] else {
                        result.partial = true
                        continue
                    }
                    items = try await adapter.televisionEpisodes(session: session, seriesID: ref.series.providerItemID, seasonID: season)
                    }
                } else { items = ref.embedded }
                for item in items where item.seasonNumber == number &&
                    (item.seriesID == nil || item.seriesID == ref.series.providerItemID) {
                    guard let record = Self.seriesEpisode(item, provider: ref.series.providerID, seriesID: seriesID),
                          let source = record.availability.first else { continue }
                    records.append(record)
                    result.providerItems[source.id] = item
                }
            } catch { result.partial = true }
        }
        result.items = SeriesLibraryPolicy.episodes(records)
        return result
    }

    /// Refresh only the bounded first page of resume items, after drawing cached discovery.
    func refreshMovieResume() async throws -> MoviesDiscovery {
        let generation = catalogGeneration
        let context = serverSessions
        guard !context.isEmpty else { return try await index.movieDiscovery() }
        let live = await withTaskGroup(of: (UnifiedProviderID, [String: UnifiedPlaybackProgress])?.self) { group in
            for (provider, (adapter, session)) in context {
                group.addTask {
                    guard let page = try? await adapter.discoveryPage(session: session, kind: .continueWatching, startIndex: 0)
                    else { return nil }
                    var progress: [String: UnifiedPlaybackProgress] = [:]
                    for item in page.items.prefix(50) where item.kind == .movie {
                        if let source = UnifiedProviderMapping.item(item, providerID: provider)?.availability.first {
                            progress[source.id] = source.progress
                        }
                    }
                    return (provider, progress)
                }
            }
            var feeds: [UnifiedProviderID: [String: UnifiedPlaybackProgress]] = [:]
            for await result in group {
                if let (provider, progress) = result { feeds[provider] = progress }
            }
            return feeds
        }
        guard generation == catalogGeneration, !Task.isCancelled else { throw CancellationError() }
        return try await index.updateMovieResume(live)
    }

    var movieCollectionProviders: Set<UnifiedProviderID> {
        Set(serverSessions.compactMap { id, context in context.0.supportsCollections ? id : nil })
            .union(nativeSilo.map { [nativeSiloProviderID($0)] } ?? [])
    }

    func movieCollections(providerID: UnifiedProviderID, offset: Int, kind: MediaKind = .movie) async throws -> MediaServerCollectionPage {
        if let native = try await activeNativeSession(for: providerID),
           let url = URL(string: native.serverURL) {
            let client = try SiloNativeCollectionsClient(serverURL: url)
            let identity = try SiloNativeIdentity(accountID: native.accountID, profileID: native.profileID,
                                                  profileToken: native.profileToken)
            let libraries = try await client.libraries(bearer: native.accessToken, identity: identity)
            var collections: [MediaCollection] = []
            for library in libraries where ["movies", "movie", "series", "show", "shows", "tv", "tvshow", "tvshows", "television", "mixed", "video"].contains(library.type.lowercased()) {
                let type = library.type.lowercased()
                if kind == .movie, ["series", "show", "shows", "tv", "tvshow", "tvshows", "television"].contains(type) { continue }
                if kind == .series, ["movie", "movies"].contains(type) { continue }
                try Task.checkCancellation()
                let rows = try await client.collections(libraryID: library.id, bearer: native.accessToken, identity: identity)
                for row in rows {
                    guard try await collectionHasMembers(row, kind: kind, provider: providerID, client: client,
                                                         native: native, identity: identity) else { continue }
                    let key = NativeCollectionKey(id: row.id, libraryID: row.kind == .personal ? nil : library.id,
                        personal: row.kind == .personal)
                    collections.append(MediaCollection(id: key.encoded, title: row.title, imageURL: row.artwork))
                }
            }
            let personal = try await client.personalCollections(bearer: native.accessToken, identity: identity)
            for row in personal {
                guard try await collectionHasMembers(row, kind: kind, provider: providerID, client: client,
                                                     native: native, identity: identity) else { continue }
                collections.append(MediaCollection(id: NativeCollectionKey(id: row.id, libraryID: nil, personal: true).encoded,
                                title: row.title, imageURL: row.artwork))
            }
            let unique = Dictionary(grouping: collections, by: \.id).compactMap { $0.value.first }
                .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            let end = min(unique.count, offset + 100)
            return MediaServerCollectionPage(items: offset < end ? Array(unique[offset..<end]) : [],
                                             totalCount: unique.count)
        }
        guard let (adapter, session) = serverSessions[providerID], adapter.supportsCollections else {
            throw MediaServerError.unsupportedOperation
        }
        let page = try await adapter.collectionPage(session: session, startIndex: offset)
        var scoped: [MediaCollection] = []
        for row in page.items {
            try Task.checkCancellation()
            let key = "\(providerID.rawValue)|\(row.id)|\(kind.rawValue)"
            let present: Bool
            if let cached = collectionScopeCache[key], cached.0 > Date() { present = cached.1 }
            else {
                present = try await adapter.collectionHasItems(session: session, collectionID: row.id, kind: kind)
                if collectionScopeCache.count >= 1000 { collectionScopeCache.removeAll() }
                collectionScopeCache[key] = (Date().addingTimeInterval(300), present)
            }
            if present { scoped.append(row) }
        }
        return MediaServerCollectionPage(sourceCount: page.items.count, items: scoped, totalCount: page.totalCount)
    }

    private func collectionHasMembers(_ row: SiloNativeCollection, kind: MediaKind, provider: UnifiedProviderID,
                                      client: SiloNativeCollectionsClient, native: SiloNativeSession,
                                      identity: SiloNativeIdentity) async throws -> Bool {
        let key = "\(provider.rawValue)|\(row.kind)|\(row.id)|\(kind.rawValue)"
        if let cached = collectionScopeCache[key], cached.0 > Date() {
            ArtworkDiagnostics.record(.collections, "classification cache=hit medium=\(kind.rawValue)")
            return cached.1
        }
        var found = false
        for type in kind == .movie ? ["movie"] : ["series", "episode"] {
            try Task.checkCancellation()
            let rows = try await client.members(of: row, bearer: native.accessToken, identity: identity,
                mediaType: type, includeOwningLibrary: true, firstPageOnly: true)
            if rows.contains(where: { $0.videoType == type }) { found = true; break }
            guard rows.isEmpty else { throw SiloNativeCollectionsError.invalidResponse }
        }
        if collectionScopeCache.count >= 1000 { collectionScopeCache = collectionScopeCache.filter { $0.value.0 > Date() } }
        if collectionScopeCache.count >= 1000 { collectionScopeCache.removeValue(forKey: collectionScopeCache.keys.sorted().first!) }
        collectionScopeCache[key] = (Date().addingTimeInterval(300), found)
        ArtworkDiagnostics.record(.collections, "classification identity=\(ArtworkDiagnostics.token(key)) medium=\(kind.rawValue) present=\(found) bounded=true")
        return found
    }

    func movieCollectionMembers(providerID: UnifiedProviderID, collectionID: String) async throws -> Set<String> {
        try await collectionContents(providerID: providerID, collectionID: collectionID, kind: .movie).members
    }

    func collectionContents(providerID: UnifiedProviderID, collectionID: String,
                            kind: MediaKind) async throws -> UnifiedCollectionContents {
        try Task.checkCancellation()
        guard providers.contains(where: { $0.id == providerID }) else { throw MediaServerError.unauthorized }
        let key = "\(providerID.rawValue)|\(collectionID)|\(kind.rawValue)"
        if let cached = collectionContentCache[key], cached.0 > Date() {
            try Task.checkCancellation()
            ArtworkDiagnostics.record(.collections, "membership cache=hit identity=\(ArtworkDiagnostics.token(key)) medium=\(kind.rawValue)")
            return cached.1
        }
        do {
            let waiter = UUID()
            if collectionReads[key] == nil {
                collectionReads[key] = CollectionRead(task: Task {
                    try await self.readCollectionContents(providerID: providerID, collectionID: collectionID, kind: kind)
                }, waiters: [])
            }
            collectionReads[key]?.waiters.insert(waiter)
            let task = collectionReads[key]!.task
            defer { releaseCollectionRead(key, waiter: waiter) }
            let result = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                Task { @MainActor in self.releaseCollectionRead(key, waiter: waiter) }
            }
            try Task.checkCancellation()
            if collectionContentCache.count >= 64 { collectionContentCache.removeAll() }
            collectionContentCache[key] = (Date().addingTimeInterval(300), result)
            return result
        } catch {
            ArtworkDiagnostics.record(.collections, "membership outcome=\(Task.isCancelled ? "cancelled" : "failed") medium=\(kind.rawValue)")
            throw error
        }
    }

    private func releaseCollectionRead(_ key: String, waiter: UUID) {
        guard var read = collectionReads[key], read.waiters.remove(waiter) != nil else { return }
        if read.waiters.isEmpty { read.task.cancel(); collectionReads[key] = nil }
        else { collectionReads[key] = read }
    }

    private func readCollectionContents(providerID: UnifiedProviderID, collectionID: String,
                                        kind: MediaKind) async throws -> UnifiedCollectionContents {
        if let native = try await activeNativeSession(for: providerID),
           let url = URL(string: native.serverURL), let key = NativeCollectionKey(collectionID) {
            let client = try SiloNativeCollectionsClient(serverURL: url)
            let identity = try SiloNativeIdentity(accountID: native.accountID, profileID: native.profileID,
                                                  profileToken: native.profileToken)
            let collection = SiloNativeCollection(id: key.id, title: "", artwork: nil, itemCount: nil,
                kind: key.personal ? .personal : .curated(libraryID: key.libraryID ?? ""))
            // Retain the owning library and medium like Build 111's scoped query.
            // TV also reads episode membership explicitly; series scope excludes it.
            var members: [SiloNativeMember] = []
            for type in kind == .movie ? ["movie"] : ["series", "episode"] {
                members += try await client.members(of: collection, bearer: native.accessToken, identity: identity,
                                                    mediaType: type, includeOwningLibrary: true)
            }
            var seen = Set<String>()
            var wrongKind = 0, duplicate = 0, unmapped = 0
            let records = members.compactMap { row -> UnifiedLibraryItem? in
                let mediaKind: MediaKind
                switch (kind, row.videoType) {
                case (.movie, "movie"): mediaKind = .movie
                case (.series, "series"): mediaKind = .series
                case (.series, "episode"): mediaKind = .episode
                default: wrongKind += 1; return nil
                }
                guard seen.insert(row.contentID).inserted else { duplicate += 1; return nil }
                let record = mapNative(row, kind: mediaKind, providerID: providerID)
                if record == nil { unmapped += 1 }
                return record
            }
            ArtworkDiagnostics.record(.collections, "membership provider=native-silo identity=\(ArtworkDiagnostics.token(collectionID)) outcome=ok medium=\(kind.rawValue) received=\(members.count) filtered=\(members.count - records.count) mapped=\(records.count) wrongKind=\(wrongKind) duplicate=\(duplicate) unmapped=\(unmapped) movies=\(members.filter { $0.videoType == "movie" }.count) series=\(members.filter { $0.videoType == "series" }.count) episodes=\(members.filter { $0.videoType == "episode" }.count)")
            return UnifiedCollectionContents(members: Set(records.flatMap { $0.availability.map(\.id) }), records: records)
        }
        guard let (adapter, session) = serverSessions[providerID], adapter.supportsCollections else {
            throw MediaServerError.unsupportedOperation
        }
        let items = try await adapter.collectionItems(session: session, collectionID: collectionID)
        try Task.checkCancellation()
        let records = items.filter { $0.kind == kind }.compactMap { UnifiedProviderMapping.item($0, providerID: providerID) }
        ArtworkDiagnostics.record(.collections, "membership provider=\(adapter.provider.rawValue) outcome=ok medium=\(kind.rawValue) received=\(items.count) filtered=\(items.count - records.count) mapped=\(records.count)")
        let members = Set(records.flatMap { $0.availability.map(\.id) })
        return UnifiedCollectionContents(members: members, records: records)
    }

    /// Detail requests preserve provider IDs. The browse snapshot is only a fallback for
    /// metadata and progress when a source is temporarily unreachable.
    func movieMetadata(for availability: UnifiedAvailability) async -> MediaItem? {
        if let (adapter, session) = serverSessions[availability.providerID] {
            if let details = try? await adapter.movieDetails(session: session, id: availability.providerItemID) {
                return details
            }
            guard !Task.isCancelled else { return nil }
            return try? await adapter.item(session: session, id: availability.providerItemID)
        }
        guard let parsed = IPTVVODItemID.parse(availability.providerItemID),
              UnifiedProviderMapping.iptvID(providerID: parsed.providerID) == availability.providerID else { return nil }
        let previous = await iptvService?.vodItem(id: availability.providerItemID)
        let result = await iptvService?.movieMetadata(itemID: availability.providerItemID)
        if result?.tmdbID != previous?.tmdbID || result?.imdbID != previous?.imdbID {
            _ = try? await index.refresh(providerID: availability.providerID, kind: .movie, force: true)
            catalogGeneration &+= 1
        }
        return result
    }

    func homeActivity(for key: HomeActivityReadKey,
                      onPartial: @escaping @MainActor @Sendable (UniversalHomeSignals) -> Void) async -> HomeActivityRead {
        let value = try? await homeActivityReads.read(key, ttl: .seconds(30), cacheable: {
            !$0.signals.unavailable.values.contains { $0.hasSuffix("failed") }
                && !$0.latest.unavailable.values.contains { $0.hasSuffix("failed") }
        }) {
            async let signals = self.universalHomeSignals(onPartial: onPartial)
            async let latest = self.universalHomeLatest()
            return await HomeActivityRead(signals: signals, latest: latest)
        }
        return value ?? HomeActivityRead(signals: .init(), latest: .init())
    }

    func universalHomeSignals(onPartial: (@MainActor (UniversalHomeSignals) -> Void)? = nil) async -> UniversalHomeSignals {
        let fetched = await withTaskGroup(of: (String, UniversalHomeSignals).self) { group in
            var nativeAuthorization: Task<SiloNativeSession?, Error>?
            defer { nativeAuthorization?.cancel() }
            if let nativeSilo {
                let provider = nativeSiloProviderID(nativeSilo)
                let authorization = Task { try await self.activeNativeSession(for: provider) }
                nativeAuthorization = authorization
                group.addTask { (provider.rawValue, await self.nativeHomeSignals(provider: provider, authorization: authorization)) }
                group.addTask { (provider.rawValue + ":next-up", await self.nativeNextUpSignals(provider: provider, authorization: authorization)) }
            }
            for (provider, (adapter, session)) in serverSessions {
                group.addTask {
                    (provider.rawValue, await self.homeSignals(provider, adapter: adapter, session: session))
                }
            }
            if let iptvService {
                group.addTask { @MainActor in
                    var local = UniversalHomeSignals()
                    let progress = iptvService.vodProgressItems()
                    for item in progress where !item.isPlayed && item.resumePositionTicks > 0 {
                        guard let parsed = IPTVVODItemID.parse(item.id) else { continue }
                        local.resumes += self.mapHomeItems([item], providerID: UnifiedProviderMapping.iptvID(providerID: parsed.providerID))
                    }
                    var series = Set<String>()
                    for item in progress where item.isPlayed && series.count < 5 {
                        guard let parent = item.seriesID, series.insert(parent).inserted,
                              let parsed = IPTVVODItemID.parse(item.id),
                              let episodes = try? await iptvService.seriesEpisodes(itemID: parent),
                              let index = episodes.firstIndex(where: { $0.id == item.id }),
                              index + 1 < episodes.count, !episodes[index + 1].isPlayed else { continue }
                        local.upNext += self.mapHomeItems([episodes[index + 1]],
                            providerID: UnifiedProviderMapping.iptvID(providerID: parsed.providerID))
                    }
                    return ("xtream-local-progress", local)
                }
            }
            var values: [(String, UniversalHomeSignals)] = []
            for await value in group {
                guard !Task.isCancelled else { break }
                values.append(value)
                onPartial?(UniversalHomeSignals.combining(values.sorted { $0.0 < $1.0 }.map(\.1)))
            }
            return values.sorted { $0.0 < $1.0 }.map(\.1)
        }
        var value = UniversalHomeSignals.combining(fetched)
        do {
            let parents = Set((value.resumes + value.upNext).compactMap { $0.episode?.parentSeriesID })
            let matches = await index.cachedSeriesMatching(parents)
            func canonical(_ item: UnifiedLibraryItem) -> UnifiedLibraryItem {
                guard let episode = item.episode, let parent = matches[episode.parentSeriesID],
                      !parent.externalIDs.identifiers(for: .series).isEmpty else { return item }
                var item = item
                item.episode = UnifiedEpisodeIdentity(parentSeriesID: parent.id,
                    seasonNumber: episode.seasonNumber, episodeNumber: episode.episodeNumber)
                return item
            }
            value.resumes = value.resumes.map(canonical)
            value.upNext = value.upNext.map(canonical)
        }
        return value
    }

    private func homeSignals(_ provider: UnifiedProviderID, adapter: any MediaServerAdapter,
                             session: MediaServerSession) async -> UniversalHomeSignals {
        var value = UniversalHomeSignals()
        for kind in [DiscoveryKind.continueWatching, .nextUp, .favorites] where !Task.isCancelled {
            do {
                let page = if kind == .nextUp {
                    try await adapter.nextUpPage(session: session, seriesID: nil, limit: 30)
                } else {
                    try await adapter.discoveryPage(session: session, kind: kind, startIndex: 0)
                }
                let items = mapHomeItems(page.items, providerID: provider)
                switch kind {
                case .continueWatching: value.resumes = items
                case .nextUp: value.upNext = items
                case .favorites: value.favorites = items
                default: break
                }
            } catch {
                let reason = (error as? MediaServerError) == .unsupportedOperation ? "unsupported" : "provider-request-failed"
                switch kind {
                case .continueWatching: value.unavailable[.continueWatching] = reason
                case .nextUp: value.unavailable[.nextUp] = reason
                case .favorites:
                    value.unavailable[.favoriteMovies] = reason
                    value.unavailable[.favoriteShows] = reason
                default: break
                }
            }
        }
        return value
    }

    private func nativeHomeSignals(provider: UnifiedProviderID, authorization: Task<SiloNativeSession?, Error>) async -> UniversalHomeSignals {
        var value = UniversalHomeSignals()
        do {
            guard let native = try await authorization.value,
                  let url = URL(string: native.serverURL) else { throw MediaServerError.unauthorized }
            let client = try SiloNativeCollectionsClient(serverURL: url)
            let identity = try SiloNativeIdentity(accountID: native.accountID, profileID: native.profileID,
                                                  profileToken: native.profileToken)
            let sections = try await client.home(bearer: native.accessToken, identity: identity)
            guard !Task.isCancelled, nativeSilo.map(nativeSiloProviderID) == provider else { return value }
            for section in sections {
                let signal = UniversalHomeSignals.nativeSignal(section.kind)
                guard signal != .nextUp else { continue }
                for member in section.items {
                    let kind: MediaKind
                    switch member.videoType {
                    case "movie": kind = .movie
                    case "series": kind = .series
                    case "episode": kind = .episode
                    default: continue
                    }
                    let isResumable = (member.seconds ?? 0) > 0 && member.played != true
                    let isNew = kind != .episode && UniversalHomeSignals.nativeRecentKind(section.kind,
                        itemKind: kind == .movie ? .movie : .series)
                    guard signal != nil || isResumable || member.favorite == true || member.dateAdded != nil || isNew,
                          let item = mapNative(member, kind: kind, providerID: provider) else { continue }
                    if isResumable || signal == .continueWatching { value.resumes.append(item) }
                    if member.favorite == true { value.favorites.append(item) }
                    if member.dateAdded != nil && kind != .episode { value.recent.append(item) }
                    if isNew { value.orderedRecent.append(item) }
                }
            }
        } catch {
            for row in UniversalHomeSignals.activityRows where row != .nextUp {
                value.unavailable[row] = "native-activity-request-failed"
            }
        }
        return value
    }

    private func nativeNextUpSignals(provider: UnifiedProviderID, authorization: Task<SiloNativeSession?, Error>) async -> UniversalHomeSignals {
        var value = UniversalHomeSignals()
        do {
            guard let native = try await authorization.value,
                  let url = URL(string: native.serverURL) else { throw MediaServerError.unauthorized }
            try Task.checkCancellation()
            let client = try SiloNativeCollectionsClient(serverURL: url)
            let identity = try SiloNativeIdentity(accountID: native.accountID, profileID: native.profileID,
                                                  profileToken: native.profileToken)
            let result = try await client.nextUp(bearer: native.accessToken, identity: identity)
            guard !Task.isCancelled, nativeSilo.map(nativeSiloProviderID) == provider else { return value }
            value.upNext = result.items.compactMap { mapNative($0, kind: .episode, providerID: provider) }
            if result.failures > 0 { value.unavailable[.nextUp] = "native-episode-progression-incomplete" }
        } catch {
            guard !Task.isCancelled, nativeSilo.map(nativeSiloProviderID) == provider else { return value }
            value.unavailable[.nextUp] = "native-history-request-failed"
        }
        return value
    }

    private func mapNative(_ row: SiloNativeMember, kind: MediaKind, providerID: UnifiedProviderID) -> UnifiedLibraryItem? {
        let media = row.mediaItem(kind: kind)
        artworkSeeds.store(media, for: "\(providerID.rawValue):\(row.contentID)")
        guard var item = UnifiedProviderMapping.item(media, providerID: providerID) else { return nil }
        if kind == .episode, let parent = item.episode,
           let scoped = UnifiedEpisodeIdentity(parentSeriesID: "\(providerID.rawValue):\(parent.parentSeriesID)",
                                              seasonNumber: parent.seasonNumber, episodeNumber: parent.episodeNumber) {
            item.episode = scoped
            item.id = UnifiedLibraryIdentity.stableID(kind: .episode, externalIDs: item.externalIDs,
                title: item.title, year: item.year, episode: scoped, fallback: row.contentID)
        }
        return item
    }

    func universalHomeCatalog() async throws -> [UnifiedLibraryItem] {
        try await index.universalHomeCatalog()
    }

    func homeMetadataIndex() async throws -> HomeMetadataIndex { try await index.homeMetadataIndex() }

    /// Bounded date-sorted provider requests, independent of the first full import.
    func universalHomeLatest() async -> UniversalHomeSignals {
        await withTaskGroup(of: (String, UniversalHomeSignals).self) { group in
            for (provider, (adapter, session)) in serverSessions {
                for (kind, row) in [(MediaKind.movie, UniversalHomeRow.recentMovies), (.series, .recentShows)] {
                    group.addTask { @MainActor in
                        var result = UniversalHomeSignals()
                        do {
                            let page = try await adapter.libraryPage(session: session, kind: kind, startIndex: 0,
                                sort: .dateAdded, genre: nil, watchFilter: .all)
                            result.orderedRecent = self.mapHomeItems(page.items, providerID: provider)
                        } catch { result.unavailable[row] = "recent-provider-request-failed" }
                        return ("\(provider.rawValue):\(row.rawValue)", result)
                    }
                }
            }
            var results: [(String, UniversalHomeSignals)] = []
            for await result in group { results.append(result) }
            return UniversalHomeSignals.combining(results.sorted { $0.0 < $1.0 }.map(\.1))
        }
    }

    private func mapHomeItems(_ items: [MediaItem], providerID: UnifiedProviderID) -> [UnifiedLibraryItem] {
        var mapped: [UnifiedLibraryItem] = []
        for item in items.prefix(50) {
            guard var unified = UnifiedProviderMapping.item(item, providerID: providerID) else { continue }
            artworkSeeds.store(item, for: "\(providerID.rawValue):\(item.id)")
            if item.kind == .episode, let seriesID = item.seriesID {
                let canonicalParent: String
                canonicalParent = "\(providerID.rawValue):\(seriesID)"
                guard let identity = UnifiedEpisodeIdentity(parentSeriesID: canonicalParent,
                                                            seasonNumber: item.seasonNumber,
                                                            episodeNumber: item.episodeNumber) else { continue }
                unified.episode = identity
                unified.id = UnifiedLibraryIdentity.stableID(kind: .episode, externalIDs: unified.externalIDs,
                                                              title: item.title, year: item.year, episode: identity,
                                                              fallback: item.id)
            }
            mapped.append(unified)
        }
        return mapped
    }

    /// Explicit user refresh: update the provider catalog if needed, then atomically replace its
    /// unified snapshot. No credential-bearing URLs are written into the index.
    func refresh(providerID: UnifiedProviderID, publishChange: Bool = true) async throws {
        if providerID.rawValue.hasPrefix("xtream:"), let iptvService,
           let uuid = UUID(uuidString: String(providerID.rawValue.dropFirst("xtream:".count))) {
            try await iptvService.refreshVODCatalog(providerID: uuid, kind: .movie)
            try await iptvService.refreshVODCatalog(providerID: uuid, kind: .series)
            await index.register(UnifiedXtreamSource(uuid: uuid, service: iptvService))
        } else if let (adapter, session) = serverSessions[providerID] {
            await index.register(UnifiedMediaServerSource(providerID: providerID, adapter: adapter, session: session, artwork: artworkSeeds))
        } else if nativeSilo.map(nativeSiloProviderID) == providerID {
            // Native pages renew their saved session on demand. Keep their import generation.
        } else {
            throw MediaServerError.unauthorized
        }
        for kind in [UnifiedMediaKind.movie, .series] {
            _ = try await index.refresh(providerID: providerID, kind: kind, force: true)
        }
        if publishChange { catalogGeneration &+= 1 }
    }

    func refreshAll() async -> Bool {
        var succeeded = true
        let hasProviders = !providers.isEmpty
        defer { if hasProviders { catalogGeneration &+= 1 } }
        for provider in providers where !Task.isCancelled {
            do { try await refresh(providerID: provider.id, publishChange: false) }
            catch { succeeded = false }
        }
        return succeeded
    }

    func refreshMovies() async {
        for provider in providers {
            guard !Task.isCancelled else { return }
            do {
                if provider.id.rawValue.hasPrefix("xtream:"), let iptvService,
                   let uuid = UUID(uuidString: String(provider.id.rawValue.dropFirst("xtream:".count))) {
                    try await iptvService.refreshVODCatalog(providerID: uuid, kind: .movie)
                }
                if try await index.refresh(providerID: provider.id, kind: .movie, force: true) != nil {
                    catalogGeneration &+= 1
                }
            } catch {
                // Keep the working on-disk snapshot if the source is temporarily unavailable.
            }
        }
    }

    func mediaItem(_ item: UnifiedLibraryItem, availability chosen: UnifiedAvailability? = nil) -> MediaItem {
        let kind: MediaKind = switch item.kind { case .movie: .movie; case .series: .series; case .episode: .episode }
        let availability = chosen ?? displayAvailability(for: item)
        let progress = availability?.progress
        return MediaItem(id: item.id, title: item.title, subtitle: item.year.map(String.init) ?? "",
                         kind: kind, imageURL: availability?.artwork?.poster,
                         backdropURL: availability?.artwork?.backdrop, thumbURL: availability?.artwork?.thumb,
                         accent: "purple", overview: item.overview,
                         year: item.year, genres: item.genres ?? [], runtimeMinutes: item.runtimeMinutes,
                         rating: item.rating, isPlayed: progress?.isPlayed ?? false,
                         resumePositionTicks: Int64((progress?.positionSeconds ?? 0) * 10_000_000),
                         seasonNumber: item.episode?.seasonNumber,
                         episodeNumber: item.episode?.episodeNumber,
                         tmdbID: item.externalIDs.tmdb.flatMap(Int.init),
                         tvdbID: item.externalIDs.tvdb.flatMap(Int.init), imdbID: item.externalIDs.imdb)
    }

    /// Resolve artwork only for a visible item. Provider URLs (which may contain credentials)
    /// never enter the persisted unified index; the exact provider ID is used at display time.
    func displayMediaItem(_ item: UnifiedLibraryItem, availability chosen: UnifiedAvailability? = nil) async -> MediaItem {
        guard let availability = chosen ?? displayAvailability(for: item) else { return mediaItem(item) }
        if let seeded = seededMediaItem(item, availability: availability) { return seeded }
        let scope = homeArtworkScope(for: availability.providerID)
        let original: MediaItem?
        if let (adapter, session) = serverSessions[availability.providerID] {
            original = try? await adapter.item(session: session, id: availability.providerItemID)
        } else if let native = await nativeArtworkSession(for: availability.providerID),
                  let url = URL(string: native.serverURL),
                  let client = try? SiloNativeCollectionsClient(serverURL: url),
                  let identity = try? SiloNativeIdentity(accountID: native.accountID, profileID: native.profileID,
                                                          profileToken: native.profileToken),
                  let detail = try? await client.detail(itemID: availability.providerItemID,
                                                         bearer: native.accessToken, identity: identity, includeVersions: false,
                                                         cache: nativeDetailCache, scope: availability.providerID) {
            original = MediaItem(id: availability.providerItemID, title: item.title, subtitle: "",
                kind: item.kind == .movie ? .movie : (item.kind == .series ? .series : .episode),
                imageURL: detail.poster ?? detail.thumb, backdropURL: detail.backdrop,
                thumbURL: detail.thumb, accent: "purple", overview: item.overview)
        } else if let iptvService {
            original = await iptvService.vodItem(id: availability.providerItemID)
        } else { original = nil }
        if let original, !Task.isCancelled, scope == homeArtworkScope(for: availability.providerID) {
            artworkSeeds.store(original, for: availability.id)
            return mediaItem(item, availability: availability, artwork: original)
        }
        return mediaItem(item, availability: availability)
    }

    func seededMediaItem(_ item: UnifiedLibraryItem, availability chosen: UnifiedAvailability? = nil) -> MediaItem? {
        guard let availability = chosen ?? displayAvailability(for: item),
              providers.contains(where: { $0.id == availability.providerID }),
              let original = artworkSeeds.item(for: availability.id) else { return nil }
        return mediaItem(item, availability: availability, artwork: original)
    }

    private func mediaItem(_ item: UnifiedLibraryItem, availability: UnifiedAvailability, artwork original: MediaItem) -> MediaItem {
        let fallback = mediaItem(item, availability: availability)
        return MediaItem(id: item.id, title: fallback.title, subtitle: fallback.subtitle,
                             kind: fallback.kind, imageURL: original.imageURL,
                             backdropURL: original.backdropURL, thumbURL: original.thumbURL,
                             logoURL: original.logoURL, accent: original.accent,
                             overview: fallback.overview, year: fallback.year, genres: fallback.genres,
                             runtimeMinutes: fallback.runtimeMinutes, rating: fallback.rating,
                             isPlayed: fallback.isPlayed, resumePositionTicks: fallback.resumePositionTicks,
                             seriesName: original.seriesName, seriesID: item.episode?.parentSeriesID,
                             seasonNumber: fallback.seasonNumber, episodeNumber: fallback.episodeNumber,
                             tmdbID: fallback.tmdbID, tvdbID: fallback.tvdbID, imdbID: fallback.imdbID)
    }

    func homeArtworkScope(for providerID: UnifiedProviderID) -> String {
        if providerID.rawValue.hasPrefix("xtream:") { return providerID.rawValue }
        if let nativeSilo, nativeSiloProviderID(nativeSilo) == providerID { return providerID.rawValue }
        guard let (adapter, session) = serverSessions[providerID] else { return "unavailable|\(providerID.rawValue)" }
        return ArtworkRequestKey.accountScope(provider: adapter.provider.rawValue,
                                              server: session.serverURL, userID: session.userID)
    }

    func artworkSourceKey(for source: UnifiedAvailability?) -> String {
        guard let source else { return "unavailable" }
        return "\(homeArtworkScope(for: source.providerID))|\(source.id)"
    }

    func homeArtworkKey(at url: URL, providerID: UnifiedProviderID, pixelWidth: Int) -> ArtworkRequestKey? {
        if let nativeSilo, nativeSiloProviderID(nativeSilo) == providerID {
            return ArtworkRequestKey(scope: providerID.rawValue, url: url, pixelWidth: pixelWidth, serverArtwork: true)
        }
        guard let (adapter, _) = serverSessions[providerID] else { return nil }
        return ArtworkRequestKey(scope: homeArtworkScope(for: providerID), url: ArtworkRequestKey.serverURL(
            url, provider: adapter.provider.rawValue, pixelWidth: pixelWidth), pixelWidth: pixelWidth, serverArtwork: true)
    }

    func homeArtworkData(at url: URL, providerID: UnifiedProviderID, scope: String) async -> Data? {
        guard url.scheme != "kyro-artwork" else { return nil }
        if scope == providerID.rawValue, let native = await nativeArtworkSession(for: providerID),
           let serverURL = URL(string: native.serverURL),
           let client = try? SiloNativeCollectionsClient(serverURL: serverURL),
           let identity = try? SiloNativeIdentity(accountID: native.accountID, profileID: native.profileID,
                                                  profileToken: native.profileToken) {
            return try? await client.artworkData(at: url, bearer: native.accessToken, identity: identity)
        }
        guard homeArtworkScope(for: providerID) == scope, let (adapter, session) = serverSessions[providerID] else { return nil }
        return try? await adapter.artworkData(session: session, at: url)
    }

    private func nativeArtworkSession(for providerID: UnifiedProviderID) async -> SiloNativeSession? {
        if let session = nativeSilo, nativeSiloProviderID(session) == providerID,
           session.expiresAt > Date().addingTimeInterval(60) { return session }
        return try? await activeNativeSession(for: providerID)
    }

    func displayAvailability(for item: UnifiedLibraryItem) -> UnifiedAvailability? {
        item.availability.first(where: { ($0.progress?.positionSeconds ?? 0) > 0 && $0.progress?.isPlayed != true })
            ?? item.availability.first
    }

    /// Movie detail can begin an authenticated metadata read before Play.
    /// Only a single known native source is eligible; this never creates a play session.
    func prewarmNativeMovieDetail(_ movie: UnifiedLibraryItem) async {
        guard movie.kind == .movie, movie.availability.count == 1, let source = movie.availability.first,
              nativeSilo.map(nativeSiloProviderID) == source.providerID,
              let native = await nativeArtworkSession(for: source.providerID),
              !Task.isCancelled,
              let url = URL(string: native.serverURL),
              let client = try? SiloNativeCollectionsClient(serverURL: url),
              let identity = try? SiloNativeIdentity(accountID: native.accountID, profileID: native.profileID,
                                                      profileToken: native.profileToken) else { return }
        _ = try? await client.playbackDetail(itemID: source.providerItemID, bearer: native.accessToken,
                                             identity: identity, providerID: source.providerID,
                                             reads: nativePlaybackReads)
    }

    func playbackSource(for availability: UnifiedAvailability) async throws -> PlaybackSource {
        if let (adapter, session) = serverSessions[availability.providerID] {
            return try await adapter.playbackSource(session: session, itemID: availability.providerItemID)
        }
        let report = PlaybackRouteReport.shared
        let native: SiloNativeSession?
        do {
            native = try await activeNativeSession(for: availability.providerID)
        } catch {
            report.recordFailure(.silo_native_v2, .native_session, error: error)
            throw error
        }
        if let native, let url = URL(string: native.serverURL) {
            let client: SiloNativeCollectionsClient
            let identity: SiloNativeIdentity
            do {
                client = try SiloNativeCollectionsClient(serverURL: url)
                identity = try SiloNativeIdentity(accountID: native.accountID, profileID: native.profileID,
                                                  profileToken: native.profileToken)
            } catch {
                report.recordFailure(.silo_native_v2, .native_session, error: error)
                throw error
            }
            let reads = nativePlaybackReads
            async let installationID = client.playbackInstallationID(bearer: native.accessToken, identity: identity,
                providerID: availability.providerID, reads: reads)
            let detail: SiloNativeCollectionsClient.NativeDetail
            do {
                detail = try await client.playbackDetail(itemID: availability.providerItemID,
                    bearer: native.accessToken, identity: identity, providerID: availability.providerID, reads: reads)
            } catch {
                report.recordFailure(.silo_native_v2, .native_item_detail, error: error)
                throw error
            }
            guard let version = detail.versions.first(where: { $0.fileID == detail.lastFileID }) ?? detail.versions.first
            else {
                report.record(.silo_native_v2, .native_version_selection, .no_playable_version)
                throw MediaServerError.unsupportedOperation
            }
            let plan = try await client.startPlayback(fileID: version.fileID, profileID: native.profileID,
                bearer: native.accessToken, identity: identity, startSeconds: detail.resumeSeconds,
                installationID: try await installationID)
            let reporter = NativeSiloPlaybackReporter(providerID: availability.providerID,
                sessionID: plan.sessionID, installationID: plan.installationID)
            let mode = SiloPlaybackDelivery.mode(for: plan.delivery)
            var source = PlaybackSource(url: plan.url, httpHeaders: plan.headers, mode: mode,
                container: plan.container, videoCodec: version.videoCodec,
                audioCodec: version.audioCodec, resolution: version.resolution, reporting: reporter)
            source.timelineOrigin = plan.timelineOrigin
            return source
        }
        guard let iptvService,
              let parsed = IPTVVODItemID.parse(availability.providerItemID),
              UnifiedProviderMapping.iptvID(providerID: parsed.providerID) == availability.providerID else {
            throw MediaServerError.unauthorized
        }
        return try await iptvService.vodPlaybackSource(itemID: availability.providerItemID)
    }

    /// Loads series episodes lazily from the provider detail APIs; episode records never cause a
    /// full series-by-series scan during startup indexing.
    func episodes(for series: UnifiedLibraryItem) async throws -> [UnifiedLibraryItem] {
        guard series.kind == .series else { return [] }
        var results: [UnifiedLibraryItem] = []
        for availability in series.availability.prefix(8) {
            let providerItems: [MediaItem]
            if let (adapter, session) = serverSessions[availability.providerID] {
                do {
                    let seasons = try await adapter.seasons(session: session, seriesID: availability.providerItemID)
                    var loaded: [MediaItem] = []
                    for season in seasons.prefix(30) {
                        let episodes = try await adapter.episodes(session: session, seriesID: availability.providerItemID,
                                                                  seasonID: season.id)
                        loaded.append(contentsOf: episodes.prefix(max(0, 1000 - loaded.count)))
                        if loaded.count >= 1000 { break }
                    }
                    providerItems = loaded
                } catch { continue }
            } else if let native = try await activeNativeSession(for: availability.providerID),
                      let url = URL(string: native.serverURL) {
                let client = try SiloNativeCollectionsClient(serverURL: url)
                let identity = try SiloNativeIdentity(accountID: native.accountID, profileID: native.profileID,
                                                      profileToken: native.profileToken)
                let seasons = try await client.seasons(seriesID: availability.providerItemID,
                                                       bearer: native.accessToken, identity: identity)
                var loaded: [MediaItem] = []
                for season in seasons.prefix(30) {
                    let episodes = try await client.episodes(seriesID: availability.providerItemID,
                        seasonNumber: season.number, bearer: native.accessToken, identity: identity)
                    loaded += episodes.prefix(max(0, 1000 - loaded.count)).map {
                        MediaItem(id: $0.id, title: $0.title, subtitle: season.title, kind: .episode,
                                  imageURL: $0.still, accent: "purple", overview: $0.overview,
                                  seriesID: availability.providerItemID, seasonNumber: $0.seasonNumber,
                                  episodeNumber: $0.episodeNumber)
                    }
                    if loaded.count >= 1000 { break }
                }
                providerItems = loaded
            } else if let iptvService,
                      IPTVVODItemID.parse(availability.providerItemID)?.part == .series {
                do { providerItems = try await iptvService.seriesEpisodes(itemID: availability.providerItemID) }
                catch { continue }
            } else { continue }

            for providerItem in providerItems {
                guard let identity = UnifiedEpisodeIdentity(parentSeriesID: series.id,
                                                            seasonNumber: providerItem.seasonNumber,
                                                            episodeNumber: providerItem.episodeNumber) else { continue }
                let mapped = UnifiedProviderMapping.item(providerItem, providerID: availability.providerID)
                let externalIDs = mapped?.externalIDs ?? UnifiedExternalIDs()
                let episodeAvailability = UnifiedAvailability(providerID: availability.providerID,
                                                               providerItemID: providerItem.id,
                                                               isPlayable: true,
                                                               progress: mapped?.availability.first?.progress,
                                                               quality: nil, compatibility: nil, dataCost: nil)
                let id = UnifiedLibraryIdentity.stableID(kind: .episode, externalIDs: externalIDs,
                                                         title: providerItem.title, year: providerItem.year,
                                                         episode: identity, fallback: providerItem.id)
                results.append(UnifiedLibraryItem(id: id, title: providerItem.title,
                                                  year: providerItem.year, kind: .episode,
                                                  externalIDs: externalIDs, episode: identity,
                                                  availability: [episodeAvailability]))
            }
        }
        return UnifiedLibraryIdentity.reconcile(results)
    }

    func recordStart(providerID: UnifiedProviderID, succeeded: Bool) {
        let storage = UserDefaultsUnifiedSourcePreferenceStorage()
        var preferences = storage.load()
        var value = preferences.reliabilityByProvider[providerID] ?? UnifiedSourceReliability()
        if succeeded { value.successfulStarts += 1 } else { value.failedStarts += 1 }
        preferences.reliabilityByProvider[providerID] = value
        storage.save(preferences)
    }

    private func refreshIfNeeded(providerID: UnifiedProviderID) async {
        var changed = false
        for kind in [UnifiedMediaKind.movie, .series] {
            do {
                if let result = try await index.refresh(providerID: providerID, kind: kind), result.replacedSnapshot {
                    changed = true
                }
            }
            catch {
                guard !Task.isCancelled else { return }
                preparationError = "Some connected catalogs could not be indexed."
                let provider = providerID.rawValue.hasPrefix("silo-native:") ? "native-silo" :
                    providerID.rawValue.hasPrefix("xtream:") ? "xtream" : "media-server"
                let reason = error is DecodingError ? "decode-failed" : "request-or-import-failed"
                ArtworkDiagnostics.record(.providers, "catalog-import provider=\(provider) medium=\(kind.rawValue) outcome=\(reason)")
            }
        }
        if changed { catalogGeneration &+= 1 }
    }
}
