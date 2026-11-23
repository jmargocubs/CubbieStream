import Foundation
import Observation

struct UnifiedProviderOption: Identifiable, Hashable, Sendable {
    let id: UnifiedProviderID
    let name: String
}

/// Adapts one saved media-server session to the disk index without exposing its credential.
@MainActor
private final class UnifiedMediaServerSource: UnifiedLibraryProviderSource {
    let providerID: UnifiedProviderID
    let adapter: any MediaServerAdapter
    let session: MediaServerSession

    init(providerID: UnifiedProviderID, adapter: any MediaServerAdapter, session: MediaServerSession) {
        self.providerID = providerID; self.adapter = adapter; self.session = session
    }

    func page(kind: UnifiedMediaKind, offset: Int, limit: Int) async throws -> UnifiedLibraryPage {
        guard kind == .movie || kind == .series else {
            return UnifiedLibraryPage(items: [], totalCount: 0, nextOffset: nil)
        }
        let mediaKind: MediaKind = kind == .movie ? .movie : .series
        let page = try await adapter.libraryPage(session: session, kind: mediaKind, startIndex: offset,
                                                sort: .title, genre: nil, watchFilter: .all)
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
    private(set) var isPreparing = false
    private(set) var preparationError: String?
    private(set) var providers: [UnifiedProviderOption] = []
    @ObservationIgnored private let connectionStore: ConnectionStore?
    @ObservationIgnored private let index: UnifiedLibraryIndex
    @ObservationIgnored private var serverSessions: [UnifiedProviderID: (any MediaServerAdapter, MediaServerSession)] = [:]
    @ObservationIgnored private var iptvService: IPTVService?
    private var needsPrepareAgain = false

    init(connectionStore: ConnectionStore?) {
        self.connectionStore = connectionStore
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        index = UnifiedLibraryIndex(directory: support.appendingPathComponent("KyroUnifiedLibrary", isDirectory: true))
    }

    func prepare(iptv: IPTVService) async {
        iptvService = iptv
        guard !isPreparing else { needsPrepareAgain = true; return }
        isPreparing = true; preparationError = nil
        defer { isPreparing = false }
        var current = Set<UnifiedProviderID>()
        serverSessions.removeAll(keepingCapacity: true)
        for connection in connectionStore?.connections ?? [] {
            guard connection.provider.isAvailable,
                  let credential = connectionStore?.credential(for: connection.id),
                  let adapter = MediaServerAdapterFactory.adapter(for: connection.provider),
                  let session = adapter.restoreSession(from: credential) else { continue }
            let id = UnifiedProviderMapping.mediaServerID(connectionID: connection.id)
            current.insert(id)
            serverSessions[id] = (adapter, session)
            await index.register(UnifiedMediaServerSource(providerID: id, adapter: adapter, session: session))
            await refreshIfNeeded(providerID: id)
        }
        for provider in iptv.providers where provider.kind == .xtream {
            let id = UnifiedProviderMapping.iptvID(providerID: provider.id)
            current.insert(id)
            if case .notImported = iptv.vodCatalogState(providerID: provider.id, kind: .movie) {
                do { try await iptv.refreshVODCatalog(providerID: provider.id, kind: .movie) }
                catch { preparationError = "One or more IPTV movie catalogs could not be refreshed." }
            }
            if case .notImported = iptv.vodCatalogState(providerID: provider.id, kind: .series) {
                do { try await iptv.refreshVODCatalog(providerID: provider.id, kind: .series) }
                catch { preparationError = "One or more IPTV series catalogs could not be refreshed." }
            }
            await index.register(UnifiedXtreamSource(uuid: provider.id, service: iptv))
            await refreshIfNeeded(providerID: id)
        }
        for provider in providers where !current.contains(provider.id) {
            await index.unregister(providerID: provider.id)
            serverSessions[provider.id] = nil
        }
        providers = (connectionStore?.connections.compactMap { connection -> UnifiedProviderOption? in
            let id = UnifiedProviderMapping.mediaServerID(connectionID: connection.id)
            return current.contains(id) ? UnifiedProviderOption(id: id, name: connection.displayName) : nil
        } ?? []) + iptv.providers.filter { $0.kind == .xtream }.map {
            UnifiedProviderOption(id: UnifiedProviderMapping.iptvID(providerID: $0.id), name: $0.name)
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

    func mediaItem(_ item: UnifiedLibraryItem) -> MediaItem {
        let kind: MediaKind = switch item.kind { case .movie: .movie; case .series: .series; case .episode: .episode }
        let availability = item.availability.first
        let progress = availability?.progress
        return MediaItem(id: item.id, title: item.title, subtitle: item.year.map(String.init) ?? "",
                         kind: kind, imageURL: nil, accent: "purple",
                         year: item.year, isPlayed: progress?.isPlayed ?? false,
                         resumePositionTicks: Int64((progress?.positionSeconds ?? 0) * 10_000_000),
                         seasonNumber: item.episode?.seasonNumber,
                         episodeNumber: item.episode?.episodeNumber,
                         tmdbID: item.externalIDs.tmdb.flatMap(Int.init),
                         tvdbID: item.externalIDs.tvdb.flatMap(Int.init), imdbID: item.externalIDs.imdb)
    }

    func playbackSource(for availability: UnifiedAvailability) async throws -> PlaybackSource {
        if let (adapter, session) = serverSessions[availability.providerID] {
            return try await adapter.playbackSource(session: session, itemID: availability.providerItemID)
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
        for kind in [UnifiedMediaKind.movie, .series] where !(await index.hasIndex(providerID: providerID, kind: kind)) {
            do { _ = try await index.refresh(providerID: providerID, kind: kind) }
            catch { preparationError = "Some connected catalogs could not be indexed." }
        }
    }
}
