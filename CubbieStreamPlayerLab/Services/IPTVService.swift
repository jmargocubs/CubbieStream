import Foundation
import Observation
import OSLog

@MainActor
@Observable
final class IPTVService {
    private(set) var providers: [IPTVProvider] = []
    private(set) var channels: [IPTVChannel] = [] {
        didSet { homeActivityRevision &+= 1 }
    }
    /// Every provider's kept programmes, flattened. Lookups go through `guides`; this exists for
    /// cheap change tracking and callers that only need to know whether any guide data is loaded.
    private(set) var programs: [EPGProgram] = []
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var importProgress: IPTVImportProgress?
    /// Last guide import per provider: programmes kept versus seen, and whether it was cut short.
    private(set) var lastGuideSummary: [UUID: IPTVGuideSummary] = [:]
    /// Persisted, sanitized outcome of the last guide import per provider. Survives a relaunch.
    private(set) var guideStatuses: [UUID: IPTVGuideStatus] = [:]
    /// Bumped whenever guide data is replaced, so the grid re-reads programmes.
    private(set) var guideRevision = 0
    private(set) var homeActivityRevision = 0
    private(set) var isRestoringLiveCache = false
    private(set) var lastImportMetrics: IPTVImportMetrics?
    /// Latest size-bounded download per stage ("live channel list", "movie list", "program guide"…):
    /// limit, observed bytes, attempts. Holds no URLs or credentials.
    private(set) var downloadDiagnostics: [String: IPTVDownloadDiagnostics] = [:]
    var selectedProviderID: UUID?

    private let keychain: any SessionStorage
    private let session: URLSession
    private let defaults: UserDefaults
    private let cacheDirectory: URL
    private let retryDelays: [Duration]
    @ObservationIgnored private var vodStores: [String: IPTVVODStore] = [:]
    @ObservationIgnored private var episodeItems: [String: MediaItem] = [:]
    @ObservationIgnored private var movieMetadataReads: [String: Date] = [:]

    struct VODProgress: Codable {
        let id: String
        let title: String
        let seriesID: String?
        let seriesName: String?
        let season: Int?
        let episode: Int?
        let runtime: Int?
        var ticks: Int64
        var updated: Date

        var item: MediaItem {
            let completed = runtime.map { ticks >= Int64(Double($0) * 60 * 0.95 * 10_000_000) } ?? false
            return MediaItem(id: id, title: title, subtitle: seriesName ?? "", kind: seriesID == nil ? .movie : .episode,
                imageURL: nil, accent: "orange", runtimeMinutes: runtime, isPlayed: completed,
                resumePositionTicks: completed ? 0 : ticks, seriesName: seriesName, seriesID: seriesID,
                seasonNumber: season, episodeNumber: episode)
        }
    }

    func vodProgressItems() -> [MediaItem] {
        providers.flatMap { provider in progressRecords(provider.id).values.sorted { $0.updated > $1.updated }.map(\.item) }
    }

    private func progressRecords(_ provider: UUID) -> [String: VODProgress] {
        defaults.data(forKey: "vod-progress-\(provider.uuidString)").flatMap {
            try? JSONDecoder().decode([String: VODProgress].self, from: $0)
        } ?? [:]
    }

    fileprivate func recordVODProgress(_ event: PlaybackReportEvent, item: MediaItem) {
        guard let parsed = IPTVVODItemID.parse(item.id), providers.contains(where: { $0.id == parsed.providerID }) else { return }
        let ticks: Int64?
        switch event {
        case .start(let position, _): ticks = position
        case .progress(let position, _): ticks = position
        case .stop(let position): ticks = position
        }
        guard let ticks, ticks > 0 else { return }
        var records = progressRecords(parsed.providerID)
        records[item.id] = VODProgress(id: item.id, title: item.title, seriesID: item.seriesID,
            seriesName: item.seriesName, season: item.seasonNumber, episode: item.episodeNumber,
            runtime: item.runtimeMinutes, ticks: ticks, updated: Date())
        if let data = try? JSONEncoder().encode(records) {
            defaults.set(data, forKey: "vod-progress-\(parsed.providerID.uuidString)")
            homeActivityRevision &+= 1
        }
    }

    private func applyingProgress(_ item: MediaItem, provider: UUID) -> MediaItem {
        guard let progress = progressRecords(provider)[item.id] else { return item }
        var result = item
        result.resumePositionTicks = progress.item.resumePositionTicks
        result.isPlayed = progress.item.isPlayed
        return result
    }
    private struct ProbeListKey: Hashable {
        let kind: IPTVVODKind
        let category: String
        let ids: [Int]
    }
    @ObservationIgnored private var probeProvider: UUID?
    @ObservationIgnored private var probeLists: [ProbeListKey: (expires: Date, rows: [Int: XtreamVODMetadataProbe.Evidence])] = [:]
    private(set) var vodCatalogStates: [String: IPTVVODCatalogState] = [:]
    @ObservationIgnored private var guides: [UUID: IPTVProviderGuide] = [:]
    @ObservationIgnored private var guideImportTasks: [UUID: Task<IPTVGuideStatus, Never>] = [:]
    @ObservationIgnored private var autoGuideAttempted: Set<UUID> = []
    @ObservationIgnored private var shortGuides: [String: [EPGProgram]] = [:]
    private var channelImportTasks: [UUID: Task<Void, Never>] = [:]
    private var optionalLoadTasks: [UUID: Task<Void, Never>] = [:]
    private var persistenceTasks: [UUID: Task<Void, Never>] = [:]
    private var refreshingProviderIDs: Set<UUID> = []
    private var importStartedAt: [UUID: Date] = [:]
    private var searchDocuments: [UUID: [IPTVChannelSearchDocument]] = [:]
    @ObservationIgnored private var searchIndexTasks: [UUID: Task<[IPTVChannelSearchDocument], Never>] = [:]
    @ObservationIgnored private var searchIndexGenerations: [UUID: UUID] = [:]
    private let timingLog = Logger(subsystem: "com.cubbiestream.app", category: "IPTVImport")
    private let guideLog = Logger(subsystem: "com.cubbiestream.app", category: "IPTVGuide")

    private static let providerKey = "iptv.providers.v1"
    private static let favoriteKey = "iptv.favorites.v1"
    private static let recentKey = "iptv.recents.v1"
    private static let guideStatusKey = "iptv.guideStatus.v1"
    private static let maxPlaylistBytes = IPTVCatalogLimits.maximumPlaylistBytes
    private static let maxGuideBytes = IPTVCatalogLimits.maximumGuideDownloadBytes
    private static let maxChannels = IPTVCatalogLimits.maximumChannels

    init(keychain: any SessionStorage = KeychainStore(), session: URLSession = .shared,
         defaults: UserDefaults = .standard, cacheDirectory: URL? = nil,
         retryDelays: [Duration] = IPTVFileDownloader.defaultRetryDelays) {
        self.retryDelays = retryDelays
        self.keychain = keychain
        self.session = session
        self.defaults = defaults
        self.cacheDirectory = cacheDirectory ??
            FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("CubbieStreamIPTV", isDirectory: true)
        if let data = defaults.data(forKey: Self.guideStatusKey),
           var saved = try? JSONDecoder().decode([UUID: IPTVGuideStatus].self, from: data) {
            // An import that was running when the app last stopped never finished.
            for (id, status) in saved where status.state == .importing {
                saved[id] = .failed(.interrupted, "The last guide update was interrupted before it finished.",
                                    now: status.updatedAt)
            }
            guideStatuses = saved
        }
        if let data = defaults.data(forKey: Self.providerKey),
           let saved = try? JSONDecoder().decode([IPTVProvider].self, from: data) {
            providers = saved
            selectedProviderID = saved.first?.id
            isRestoringLiveCache = !saved.isEmpty
            let directory = self.cacheDirectory
            Task { [weak self] in
                let snapshot = await Task.detached(priority: .utility) {
                    Self.readCachedCatalogs(providers: saved, directory: directory)
                }.value
                guard let self else { return }
                // An import that finished while the cache was loading is newer than the cache.
                if self.channels.isEmpty { self.channels = snapshot.channels }
                for (id, guide) in snapshot.guides where self.guides[id] == nil { self.guides[id] = guide }
                self.publishGuides()
                self.searchDocuments = self.searchDocuments.merging(snapshot.searchDocuments) { current, _ in current }
                self.isRestoringLiveCache = false
            }
        }
    }

    var visibleChannels: [IPTVChannel] {
        guard let selectedProviderID else { return channels }
        return channels.filter { $0.providerID == selectedProviderID }
    }

    var categories: [IPTVCategory] {
        Dictionary(grouping: visibleChannels, by: \.category)
            .map { IPTVCategory(id: $0.key, name: $0.key, channelCount: $0.value.count) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var favorites: [IPTVChannel] {
        let ids = favoriteIDs
        return visibleChannels.filter { ids.contains($0.id) }
    }

    func liveFavoritesAcrossProviders() async -> [IPTVChannel] {
        let ids = favoriteIDs
        guard !ids.isEmpty else { return [] }
        let snapshot = channels
        return (try? await Self.runDetached { snapshot.filter { ids.contains($0.id) } }) ?? []
    }

    func searchLivePrograms(query: String, limit: Int, now: Date = .now) async -> [LiveTVProgramMatch] {
        guard let providerID = selectedProviderID, let guide = guides[providerID], !guide.isEmpty else { return [] }
        let snapshot = channels
        let task = Task.detached(priority: .userInitiated) {
            guide.searchChannels(snapshot, providerID: providerID, query: query, now: now, limit: limit)
        }
        let results = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        return Task.isCancelled || selectedProviderID != providerID ? [] : results
    }

    var recentlyWatched: [IPTVChannel] {
        let lookup = Dictionary(visibleChannels.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return recentIDs.compactMap { lookup[$0] }
    }

    func selectProvider(id: UUID) {
        guard providers.contains(where: { $0.id == id }) else { return }
        selectedProviderID = id
    }

    func searchChannels(query: String, limit: Int) async -> [IPTVChannelSearchResult] {
        guard let providerID = selectedProviderID else { return [] }
        let documents: [IPTVChannelSearchDocument]
        if let cached = searchDocuments[providerID] {
            documents = cached
        } else {
            let indexTask: Task<[IPTVChannelSearchDocument], Never>
            let generation: UUID
            if let existing = searchIndexTasks[providerID],
               let existingGeneration = searchIndexGenerations[providerID] {
                indexTask = existing
                generation = existingGeneration
            } else {
                let source = channels.filter { $0.providerID == providerID }
                generation = UUID()
                indexTask = Task.detached(priority: .userInitiated) {
                    IPTVChannelSearchEngine.build(channels: source)
                }
                searchIndexTasks[providerID] = indexTask
                searchIndexGenerations[providerID] = generation
            }
            documents = await indexTask.value
            guard !Task.isCancelled else { return [] }
            if searchIndexGenerations[providerID] == generation, !indexTask.isCancelled {
                searchDocuments[providerID] = documents
                searchIndexTasks[providerID] = nil
                searchIndexGenerations[providerID] = nil
            }
        }
        let searchTask = Task.detached(priority: .userInitiated) {
            IPTVChannelSearchEngine.search(documents, query: query, limit: limit)
        }
        let results = await withTaskCancellationHandler {
            await searchTask.value
        } onCancel: {
            searchTask.cancel()
        }
        return Task.isCancelled ? [] : results
    }

    func channels(in category: String) -> [IPTVChannel] {
        visibleChannels.filter { $0.category == category }
    }

    func isFavorite(_ channel: IPTVChannel) -> Bool { favoriteIDs.contains(channel.id) }

    var liveFavoriteIDs: Set<String> {
        _ = homeActivityRevision
        return favoriteIDs
    }
    var liveRecentIDs: [String] {
        _ = homeActivityRevision
        return recentIDs
    }

    func toggleFavorite(_ channel: IPTVChannel) {
        var ids = favoriteIDs
        if ids.contains(channel.id) { ids.remove(channel.id) } else { ids.insert(channel.id) }
        defaults.set(Array(ids), forKey: Self.favoriteKey)
        homeActivityRevision &+= 1
    }

    func markWatched(_ channel: IPTVChannel) {
        var ids = recentIDs.filter { $0 != channel.id }
        ids.insert(channel.id, at: 0)
        defaults.set(Array(ids.prefix(30)), forKey: Self.recentKey)
        homeActivityRevision &+= 1
    }

    func addM3UURL(name: String, playlistURL: String, epgURL: String?) async throws {
        guard let url = URL(string: playlistURL), ["http", "https"].contains(url.scheme?.lowercased()) else {
            throw IPTVError.invalidSource
        }
        let id = UUID()
        let secret = IPTVProviderSecret(playlistURL: playlistURL, serverURL: nil, username: nil,
                                        password: nil, epgURL: epgURL?.nilIfBlank)
        try saveSecret(secret, providerID: id)
        let provider = IPTVProvider(id: id, name: name.nonempty ?? "IPTV", kind: .m3uURL,
                                    lastRefresh: nil, channelCount: 0)
        providers.append(provider)
        selectedProviderID = id
        beginImport(provider)
        saveProviders()
        startChannelImport(providerID: id)
    }

    func addM3UFile(name: String, data: Data) async throws {
        guard data.count <= Self.maxPlaylistBytes else { throw IPTVError.sourceTooLarge }
        let id = UUID()
        let channelLimit = Self.maxChannels
        // A 40,000-channel playlist is parsed off the main actor so the import sheet stays responsive.
        let playlist = try await Task.detached(priority: .userInitiated) {
            try M3UParser.parse(data: data, providerID: id, limit: channelLimit)
        }.value
        guard !playlist.channels.isEmpty else { throw IPTVError.noChannels }
        let secret = IPTVProviderSecret(playlistURL: nil, serverURL: nil, username: nil,
                                        password: nil, epgURL: playlist.epgURL?.absoluteString)
        try saveSecret(secret, providerID: id)
        let provider = IPTVProvider(id: id, name: name.nonempty ?? "Local Playlist", kind: .m3uFile,
                                    lastRefresh: .now, channelCount: playlist.channels.count,
                                    catalogTruncated: playlist.hitChannelLimit)
        providers.append(provider)
        selectedProviderID = id
        beginImport(provider)
        channels.append(contentsOf: playlist.channels)
        saveProviders()
        saveChannels(playlist.channels, providerID: id)
        markChannelsReady(id, count: playlist.channels.count)
        if let guideURL = playlist.epgURL {
            startOptionalLoads(providerID: id, guideURL: guideURL)
        } else {
            noteMissingGuideURL(id)
        }
    }

    func addXtream(name: String, serverURL: String, username: String, password: String) async throws {
        guard let base = IPTVXtream.normalizedServer(serverURL), !username.isEmpty, !password.isEmpty else {
            throw IPTVError.invalidSource
        }
        let id = UUID()
        let secret = IPTVProviderSecret(playlistURL: nil, serverURL: base.absoluteString,
                                        username: username, password: password, epgURL: nil)
        try saveSecret(secret, providerID: id)
        let provider = IPTVProvider(id: id, name: name.nonempty ?? "Xtream", kind: .xtream,
                                    lastRefresh: nil, channelCount: 0)
        providers.append(provider)
        selectedProviderID = id
        beginImport(provider)
        saveProviders()
        startChannelImport(providerID: id)
    }

    func refresh(providerID: UUID, includeGuide: Bool = true) async throws {
        guard let index = providers.firstIndex(where: { $0.id == providerID }),
              let secret = readSecret(providerID: providerID) else { throw IPTVError.invalidSource }
        guard refreshingProviderIDs.insert(providerID).inserted else { return }
        isLoading = true
        errorMessage = nil
        defer {
            refreshingProviderIDs.remove(providerID)
            isLoading = !refreshingProviderIDs.isEmpty
        }
        do {
            let loaded: [IPTVChannel]
            var hitLimit = false
            var guideURL: URL?
            var phaseMetrics = IPTVImportMetrics()
            switch providers[index].kind {
            case .m3uURL:
                guard let value = secret.playlistURL, let url = URL(string: value) else { throw IPTVError.invalidSource }
                let networkStart = Date.now
                let data = try await boundedData(from: url, maxBytes: Self.maxPlaylistBytes, what: "playlist")
                phaseMetrics.networkLatency = Date.now.timeIntervalSince(networkStart)
                let decodeStart = Date.now
                let channelLimit = Self.maxChannels
                let playlist = try await Task.detached(priority: .userInitiated) {
                    try M3UParser.parse(data: data, providerID: providerID, limit: channelLimit)
                }.value
                phaseMetrics.decodingLatency = Date.now.timeIntervalSince(decodeStart)
                loaded = playlist.channels
                hitLimit = playlist.hitChannelLimit
                guideURL = secret.epgURL.flatMap(URL.init(string:)) ?? playlist.epgURL
            case .m3uFile:
                loaded = cachedChannels(providerID: providerID)
                hitLimit = providers[index].catalogTruncated ?? false
                guideURL = secret.epgURL.flatMap(URL.init(string:))
            case .xtream:
                let result = try await loadXtream(providerID: providerID, secret: secret)
                loaded = result.channels
                hitLimit = result.hitChannelLimit
                guideURL = result.epgURL
                phaseMetrics.authenticationLatency = result.authenticationLatency
                phaseMetrics.networkLatency = result.networkLatency
                phaseMetrics.decodingLatency = result.decodingLatency
                phaseMetrics.normalizationLatency = result.normalizationLatency
            }
            guard !loaded.isEmpty else { throw IPTVError.noChannels }
            // The provider may have been removed while the network request was suspended.
            guard let index = providers.firstIndex(where: { $0.id == providerID }) else { throw CancellationError() }
            channels.removeAll { $0.providerID == providerID }
            channels.append(contentsOf: loaded)
            searchIndexTasks[providerID]?.cancel()
            searchIndexTasks[providerID] = nil
            searchIndexGenerations[providerID] = nil
            searchDocuments[providerID] = nil
            providers[index].lastRefresh = .now
            providers[index].channelCount = loaded.count
            providers[index].catalogTruncated = hitLimit
            saveProviders()
            if importProgress?.providerID == providerID {
                var metrics = lastImportMetrics ?? IPTVImportMetrics()
                metrics.authenticationLatency = phaseMetrics.authenticationLatency ?? phaseMetrics.networkLatency
                metrics.networkLatency = phaseMetrics.networkLatency
                metrics.decodingLatency = phaseMetrics.decodingLatency
                metrics.normalizationLatency = phaseMetrics.normalizationLatency
                lastImportMetrics = metrics
            }
            markChannelsReady(providerID, count: loaded.count)
            persistChannelsInBackground(loaded, providerID: providerID)
            if let guideURL, secret.epgURL == nil {
                var updatedSecret = secret
                updatedSecret.epgURL = guideURL.absoluteString
                try? saveSecret(updatedSecret, providerID: providerID)
            }
            if includeGuide, let guideURL {
                // A guide problem is reported through `guideStatuses`, not as a channel-refresh error.
                await importGuide(providerID: providerID, explicitURL: guideURL)
            } else if includeGuide {
                noteMissingGuideURL(providerID)
            }
        } catch {
            errorMessage = error.localizedDescription
            throw error
        }
    }

    func dismissImportProgress() {
        importProgress = nil
    }

    private func startChannelImport(providerID: UUID) {
        guard channelImportTasks[providerID] == nil else { return }
        channelImportTasks[providerID] = Task { [weak self] in
            guard let self else { return }
            defer { self.channelImportTasks[providerID] = nil }
            do {
                try await self.refresh(providerID: providerID, includeGuide: false)
                self.startOptionalLoads(providerID: providerID,
                                        guideURL: self.readSecret(providerID: providerID)?.epgURL.flatMap(URL.init(string:)))
            } catch is CancellationError {
                self.markImportFailure(providerID, stage: .channels, message: "Import cancelled.")
            } catch {
                self.markImportFailure(providerID, stage: .channels, message: error.localizedDescription)
            }
        }
    }

    private func beginImport(_ provider: IPTVProvider) {
        importStartedAt[provider.id] = .now
        importProgress = IPTVImportProgress(providerID: provider.id, providerName: provider.name)
        lastImportMetrics = IPTVImportMetrics()
    }

    private func markChannelsReady(_ id: UUID, count: Int) {
        guard var progress = importProgress, progress.providerID == id else { return }
        progress.channels = .ready
        progress.channelCount = count
        progress.channelsMessage = nil
        progress.movies = .loading
        progress.series = .loading
        progress.guide = .loading
        importProgress = progress
        if let started = importStartedAt[id] {
            let elapsed = Date.now.timeIntervalSince(started)
            var metrics = lastImportMetrics ?? IPTVImportMetrics()
            if metrics.authenticationLatency == nil { metrics.authenticationLatency = elapsed }
            metrics.firstChannelsLatency = elapsed
            lastImportMetrics = metrics
        }
    }

    private func markGuideReady(_ id: UUID, count: Int, message: String? = nil) {
        guard var progress = importProgress, progress.providerID == id else { return }
        progress.guide = .ready
        progress.guideCount = count
        progress.guideMessage = message
        importProgress = progress
    }

    private func noteMissingGuideURL(_ id: UUID) {
        let status = IPTVGuideStatus.failed(.noGuideURL, "This provider has no guide address. Add an XMLTV guide URL in provider settings.")
        setGuideStatus(id, status)
        markImportFailure(id, stage: .guide, message: "No guide URL was provided.")
    }

    private enum FailureStage { case channels, guide }

    private func markImportFailure(_ id: UUID, stage: FailureStage, message: String) {
        guard var progress = importProgress, progress.providerID == id else { return }
        switch stage {
        case .channels:
            progress.channels = .failed
            progress.channelsMessage = message
            progress.movies = .unavailable
            progress.moviesMessage = "Live TV import did not complete."
            progress.series = .unavailable
            progress.seriesMessage = "Live TV import did not complete."
            progress.guide = .unavailable
            progress.guideMessage = "Live TV import did not complete."
        case .guide:
            progress.guide = .failed
            progress.guideMessage = message
        }
        importProgress = progress
    }

    private func startOptionalLoads(providerID: UUID, guideURL: URL?) {
        guard optionalLoadTasks[providerID] == nil,
              let provider = providers.first(where: { $0.id == providerID }) else { return }
        let secret = readSecret(providerID: providerID)
        let started = importStartedAt[providerID] ?? .now
        optionalLoadTasks[providerID] = Task { [weak self] in
            guard let self else { return }
            defer { self.optionalLoadTasks[providerID] = nil }
            if provider.kind != .xtream {
                self.markStage(providerID, key: .movies, state: .unavailable, count: nil, message: "Not provided by this source.")
                self.markStage(providerID, key: .series, state: .unavailable, count: nil, message: "Not provided by this source.")
            }
            async let guideResult: Void = self.loadOptionalGuide(providerID: providerID, url: guideURL)
            async let catalogResult: Void = self.loadOptionalXtreamCatalogs(providerID: providerID, secret: secret)
            _ = await (guideResult, catalogResult)
            if var metrics = self.lastImportMetrics {
                metrics.totalLatency = Date.now.timeIntervalSince(started)
                self.lastImportMetrics = metrics
                self.logTimingsIfComplete(providerID: providerID)
            }
        }
    }

    private func logTimingsIfComplete(providerID: UUID) {
        guard importProgress?.providerID == providerID, let metrics = lastImportMetrics else { return }
        let auth = Int((metrics.authenticationLatency ?? 0) * 1_000)
        let network = Int((metrics.networkLatency ?? 0) * 1_000)
        let decode = Int((metrics.decodingLatency ?? 0) * 1_000)
        let normalize = Int((metrics.normalizationLatency ?? 0) * 1_000)
        let persist = Int((metrics.persistenceLatency ?? 0) * 1_000)
        let first = Int((metrics.firstChannelsLatency ?? 0) * 1_000)
        let total = Int((metrics.totalLatency ?? 0) * 1_000)
        timingLog.info("timing_ms auth=\(auth) network=\(network) decode=\(decode) normalize=\(normalize) persist=\(persist) first=\(first) total=\(total)")
    }

    private func loadOptionalGuide(providerID: UUID, url: URL?) async {
        guard let url else {
            setGuideStatus(providerID, .failed(.noGuideURL, "This provider has no guide address. Add an XMLTV guide URL in provider settings."))
            markStage(providerID, key: .guide, state: .unavailable, count: nil, message: "No guide URL was provided.")
            return
        }
        await importGuide(providerID: providerID, explicitURL: url)
    }

    private func loadOptionalXtreamCatalogs(providerID: UUID, secret: IPTVProviderSecret?) async {
        guard let secret, secret.serverURL != nil else { return }
        // Movies and series are independent: one failing never hides the other.
        await withTaskGroup(of: Void.self) { group in
            for kind in IPTVVODKind.allCases {
                group.addTask { @MainActor in await self.loadVODCatalog(providerID: providerID, secret: secret, kind: kind) }
            }
        }
    }

    private func vodStore(providerID: UUID, kind: IPTVVODKind) -> IPTVVODStore {
        let key = vodKey(providerID: providerID, kind: kind)
        if let store = vodStores[key] { return store }
        let store = IPTVVODStore(directory: cacheDirectory, providerID: providerID, kind: kind)
        vodStores[key] = store
        return store
    }

    private func vodKey(providerID: UUID, kind: IPTVVODKind) -> String {
        "\(providerID.uuidString)-\(kind.rawValue)"
    }

    func vodCatalogState(providerID: UUID, kind: IPTVVODKind) -> IPTVVODCatalogState {
        guard providers.contains(where: { $0.id == providerID }) else { return .notImported }
        if let state = vodCatalogStates[vodKey(providerID: providerID, kind: kind)] { return state }
        let store = vodStore(providerID: providerID, kind: kind)
        guard store.exists else { return .notImported }
        if let summary = store.summary() { return Self.vodState(for: summary) }
        return .ready
    }

    private static func vodState(for summary: IPTVVODBuildSummary) -> IPTVVODCatalogState {
        if summary.hitEntryLimit {
            return .partial("Showing the first \(IPTVCatalogLimits.maximumVODEntries.formatted()) entries.")
        }
        if !summary.sourceComplete { return .partial("The provider response was cut off; showing what was received.") }
        if summary.oversizedSkipped > 0 { return .partial("Some oversized entries were skipped.") }
        return .ready
    }

    /// Downloads the list to disk (network-side capped), then stream-scans it into the slim index.
    /// Nothing larger than one list entry is ever held in memory.
    private func loadVODCatalog(providerID: UUID, secret: IPTVProviderSecret, kind: IPTVVODKind) async {
        let key: ProgressKey = kind == .movie ? .movies : .series
        let label = kind == .movie ? "movie list" : "series list"
        guard let server = secret.serverURL, let username = secret.username, let password = secret.password,
              let listURL = IPTVXtream.apiURL(server: server, username: username, password: password, action: kind.action)
        else { return }
        let store = vodStore(providerID: providerID, kind: kind)
        let stateKey = vodKey(providerID: providerID, kind: kind)
        vodCatalogStates[stateKey] = .importing
        ArtworkDiagnostics.record(.providers, "xtream-migration medium=\(kind.rawValue) state=started retained=\(store.exists) savedTotal=\(store.summary()?.entries ?? 0)")
        do {
            let file = try await downloadFile(from: listURL, maxBytes: IPTVCatalogLimits.maximumCatalogListBytes, what: label)
            defer { try? FileManager.default.removeItem(at: file) }
            let categoryURL = IPTVXtream.apiURL(server: server, username: username, password: password, action: kind.categoryAction)
            if let categoryURL,
               let data = try? await boundedData(from: categoryURL, maxBytes: IPTVCatalogLimits.maximumCategoryBytes, what: "\(label) categories"),
               let names = try? IPTVXtream.categories(from: data) { store.saveCategories(names) }
            let summary = try await Self.runDetached { try store.build(from: file, kind: kind) }
            guard providers.contains(where: { $0.id == providerID }) else { throw CancellationError() }
            store.saveSummary(summary)
            ArtworkDiagnostics.record(.providers, "xtream-migration medium=\(kind.rawValue) revision=1 persisted=true total=\(summary.entries) tmdb=\(summary.tmdbCount ?? 0) imdb=\(summary.imdbCount ?? 0) unmatched=\(summary.entries - (summary.tmdbCount ?? 0))")
            var note: String?
            if summary.hitEntryLimit { note = "Showing the first \(IPTVCatalogLimits.maximumVODEntries.formatted()) entries." }
            else if !summary.sourceComplete { note = "The provider response was cut off; showing what was received." }
            let warning = note ?? (summary.oversizedSkipped > 0 ? "Some oversized entries were skipped." : nil)
            vodCatalogStates[stateKey] = Self.vodState(for: summary)
            markStage(providerID, key: key, state: .ready, count: summary.entries, message: warning)
        } catch is CancellationError {
            ArtworkDiagnostics.record(.providers, "xtream-migration medium=\(kind.rawValue) state=cancelled retained=\(store.exists)")
            vodCatalogStates[stateKey] = store.exists ? .partial("Refresh was cancelled; showing the saved catalog.") : .notImported
            return
        } catch {
            ArtworkDiagnostics.record(.providers, "xtream-migration medium=\(kind.rawValue) state=failed retained=\(store.exists)")
            vodCatalogStates[stateKey] = .failed(error.localizedDescription)
            markStage(providerID, key: key, state: .failed, count: nil, message: error.localizedDescription)
        }
    }

    /// Explicit user refresh, independent of the initial optional import task. A failed refresh
    /// leaves the last atomically written index browsable and exposes the failure for Retry.
    func refreshVODCatalog(providerID: UUID, kind: IPTVVODKind) async throws {
        guard let provider = providers.first(where: { $0.id == providerID }), provider.kind == .xtream,
              let secret = readSecret(providerID: providerID) else { throw IPTVError.invalidSource }
        if case .importing = vodCatalogState(providerID: providerID, kind: kind) {
            throw IPTVVODBrowsingError.importFailed("This catalog is already importing.")
        }
        await loadVODCatalog(providerID: providerID, secret: secret, kind: kind)
        if case .failed(let message) = vodCatalogState(providerID: providerID, kind: kind) {
            throw IPTVVODBrowsingError.importFailed(message)
        }
    }

    /// Runs blocking work off the main actor and forwards cancellation to it.
    private nonisolated static func runDetached<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        let task = Task.detached(priority: .utility) { try work() }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    // MARK: VOD (provider-neutral pages)

    /// Movies or series for one provider as a `MediaServerPage`. `limit` is clamped to 1...200.
    /// Item IDs are stable: `iptv-vod:<providerUUID>:movie|series:<xtream id>`.
    func vodPage(providerID: UUID, kind: IPTVVODKind, startIndex: Int, limit: Int = 60,
                 query: String? = nil, categoryID: String? = nil) async throws -> MediaServerPage {
        let store = vodStore(providerID: providerID, kind: kind)
        let size = max(1, min(200, limit))
        let start = max(0, startIndex)
        let page = try await Self.runDetached { try store.page(startIndex: start, limit: size, query: query, categoryID: categoryID) }
        let names = store.categories()
        let items = page.records.map {
            IPTVVODMapper.mediaItem($0, providerID: providerID, kind: kind, categoryName: $0.categoryID.flatMap { names[$0] })
        }
        return MediaServerPage(items: items, totalCount: page.total)
    }

    func vodCategories(providerID: UUID, kind: IPTVVODKind) -> [IPTVCategory] {
        vodStore(providerID: providerID, kind: kind).categories()
            .map { IPTVCategory(id: $0.key, name: $0.value, channelCount: 0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func vodCount(providerID: UUID, kind: IPTVVODKind) -> Int {
        (try? vodStore(providerID: providerID, kind: kind).count()) ?? 0
    }

    func needsVODMetadataMigration(providerID: UUID, kind: IPTVVODKind) -> Bool {
        vodStore(providerID: providerID, kind: kind).needsMetadataMigration
    }

    /// Only a selected detail requests get_vod_info; never used by poster grids/imports.
    func movieMetadata(itemID: String) async -> MediaItem? {
        if let expires = movieMetadataReads[itemID], expires > Date() { return await vodItem(id: itemID) }
        guard let parsed = IPTVVODItemID.parse(itemID), parsed.part == .movie,
              let numeric = Int(parsed.key), let secret = readSecret(providerID: parsed.providerID),
              let server = secret.serverURL, let username = secret.username, let password = secret.password,
              var parts = IPTVXtream.apiURL(server: server, username: username, password: password,
                  action: "get_vod_info").flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: false) }) else {
            return await vodItem(id: itemID)
        }
        parts.queryItems = (parts.queryItems ?? []) + [URLQueryItem(name: "vod_id", value: String(numeric))]
        if let url = parts.url,
           let data = try? await boundedData(from: url, maxBytes: 2 * 1024 * 1024, what: "movie metadata"),
           providers.contains(where: { $0.id == parsed.providerID }), !Task.isCancelled {
            let store = vodStore(providerID: parsed.providerID, kind: .movie)
            do {
                let persisted = try await Self.runDetached { try store.saveMetadata(id: numeric, data: data) }
                if movieMetadataReads.count >= 1000 { movieMetadataReads.removeAll() }
                movieMetadataReads[itemID] = Date().addingTimeInterval(300)
                ArtworkDiagnostics.record(.providers, "xtream-detail metadata-persisted=\(persisted)")
            } catch { ArtworkDiagnostics.record(.providers, "xtream-detail metadata-persisted=false") }
        }
        return await vodItem(id: itemID)
    }

    /// Manual, read-only diagnostics. The normal import caches slim records, not raw list
    /// bodies. Reuse sanitized evidence from recent probe runs, otherwise request only the
    /// sampled categories. Never fall back to an unfiltered list.
    func probeVODMetadata() async -> [String] {
        let accounts = providers.filter { $0.kind == .xtream }
        guard let account = accounts.first(where: { $0.id == selectedProviderID }) ?? accounts.first,
              let secret = readSecret(providerID: account.id), let server = secret.serverURL,
              let username = secret.username, let password = secret.password else {
            return ["No authenticated Xtream connection available."]
        }
        if probeProvider != account.id {
            probeLists.removeAll()
            probeProvider = account.id
        }
        let endpoint = URLComponents(string: server)
        let redactor = XtreamVODMetadataProbe.Redactor(secrets: [server, username, password, endpoint?.host, endpoint?.user, endpoint?.password].compactMap { $0 }
            + (endpoint?.queryItems?.compactMap(\.value) ?? []))
        var lines = ["Manual sample of up to three local entries per kind. Not a catalog-wide coverage estimate.",
                     "Only metadata presence and types are shown. Episode metadata inspection is bounded."]
        for kind in IPTVVODKind.allCases {
            guard !Task.isCancelled, providers.contains(where: { $0.id == account.id }) else { return [] }
            let store = vodStore(providerID: account.id, kind: kind)
            let sample = (try? await Self.runDetached { try store.metadataProbeSample() }) ?? []
            let medium = kind == .movie ? "Movies" : "Series"
            let detailAction = kind == .movie ? "get_vod_info" : "get_series_info"
            let detailParameter = kind == .movie ? "vod_id" : "series_id"
            lines += ["", "\(medium): \(sample.count) local samples"]
            guard !sample.isEmpty else { continue }
            var lists: [Int: (label: String, evidence: XtreamVODMetadataProbe.Evidence?)] = [:]
            var details: [Int: XtreamVODMetadataProbe.Evidence] = [:]
            let categories = Set(sample.compactMap(\.categoryID)).sorted()
            for category in categories where !category.isEmpty {
                guard !Task.isCancelled, providers.contains(where: { $0.id == account.id }) else { return [] }
                let sortedIDs = sample.filter { $0.categoryID == category }.map(\.id).sorted()
                let key = ProbeListKey(kind: kind, category: category, ids: sortedIDs)
                do {
                    let rows: [Int: XtreamVODMetadataProbe.Evidence]
                    let source: String
                    if let cached = probeLists[key], cached.expires > .now {
                        rows = cached.rows
                        source = "cached category response evidence"
                    } else {
                        let data = try await probeVODResponse(server: server, username: username, password: password,
                                                              action: kind.action, parameter: .init(name: "category_id", value: category),
                                                              limit: XtreamVODMetadataProbe.listBytes)
                        rows = try await Self.runDetached {
                            try XtreamVODMetadataProbe.list(data, kind: kind, ids: Set(sortedIDs), redactor: redactor)
                        }
                        guard !Task.isCancelled, providers.contains(where: { $0.id == account.id }) else { return [] }
                        if probeLists.count >= 12 { probeLists.removeAll() }
                        probeLists[key] = (.now.addingTimeInterval(300), rows)
                        source = "category response"
                    }
                    for id in sortedIDs { lists[id] = (rows[id] == nil ? "sample not returned by \(source)" : source, rows[id]) }
                } catch {
                    for id in sortedIDs { lists[id] = (Self.probeFailure(error), nil) }
                }
            }
            for (index, row) in sample.enumerated() {
                guard !Task.isCancelled, providers.contains(where: { $0.id == account.id }) else { return [] }
                let list = lists[row.id]
                lines += ["", "\(medium) sample \(index + 1)",
                          "Local list record: \(redactor.title(row.name)); year: \(row.year.map(String.init) ?? "not recorded"); artwork: \(row.artwork == nil ? "not recorded" : "reference present"); \(XtreamVODMetadataProbe.recognized(tmdb: row.tmdbID, imdb: row.imdbID))",
                          "\(kind.action): \(list?.label ?? "no category filter available; not requested")"]
                if let evidence = list?.evidence { lines += evidence.lines }
                do {
                    let data = try await probeVODResponse(server: server, username: username, password: password,
                                                          action: detailAction, parameter: .init(name: detailParameter, value: String(row.id)),
                                                          limit: kind == .movie ? XtreamVODMetadataProbe.movieBytes : XtreamVODMetadataProbe.seriesBytes)
                    let evidence = try await Self.runDetached { try XtreamVODMetadataProbe.detail(data, kind: kind, redactor: redactor) }
                    details[row.id] = evidence
                    lines += ["\(detailAction): response inspected"] + evidence.lines
                } catch {
                    lines.append("\(detailAction): \(Self.probeFailure(error))")
                }
            }
            func coverage(_ evidence: [XtreamVODMetadataProbe.Evidence]) -> String {
                "\(evidence.count)/\(sample.count) responses inspected; TMDB \(evidence.filter(\.tmdb).count), IMDb \(evidence.filter(\.imdb).count)"
            }
            lines += ["", "\(medium) coverage — list: \(coverage(lists.values.compactMap(\.evidence))); detail: \(coverage(Array(details.values)))."]
        }
        guard !Task.isCancelled, providers.contains(where: { $0.id == account.id }) else { return [] }
        return lines
    }

    private func probeVODResponse(server: String, username: String, password: String, action: String,
                                  parameter: URLQueryItem, limit: Int) async throws -> Data {
        guard let base = IPTVXtream.apiURL(server: server, username: username, password: password, action: action),
              var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else { throw IPTVError.invalidSource }
        components.queryItems = (components.queryItems ?? []) + [parameter]
        guard let url = components.url else { throw IPTVError.invalidSource }
        let file = try await IPTVFileDownloader.download(session: session, url: url, maxBytes: Int64(limit),
                                                         what: "metadata probe", retryDelays: [], request: {
            var request = IPTVRequestPolicy.request(for: $0, timeout: 12, accept: "application/json")
            request.cachePolicy = .reloadIgnoringLocalCacheData
            return request
        })
        defer { try? FileManager.default.removeItem(at: file) }
        return try await Self.runDetached { try Data(contentsOf: file) }
    }

    private static func probeFailure(_ error: Error) -> String {
        switch error {
        case IPTVError.sourceExceedsLimit: "response exceeded the probe size limit"
        case IPTVError.requestFailed(let status): "HTTP \(status)"
        case IPTVError.unsupportedResponse, is DecodingError: "unexpected response format"
        case is CancellationError: "cancelled"
        default: "request or response could not be read"
        }
    }

    func vodItem(id: String) async -> MediaItem? {
        guard let parsed = IPTVVODItemID.parse(id), parsed.part != .episode, let numeric = Int(parsed.key) else { return nil }
        let kind: IPTVVODKind = parsed.part == .movie ? .movie : .series
        let store = vodStore(providerID: parsed.providerID, kind: kind)
        guard let record = try? await Self.runDetached({ try store.record(id: numeric) }) else { return nil }
        return applyingProgress(IPTVVODMapper.mediaItem(record, providerID: parsed.providerID, kind: kind,
                                       categoryName: record.categoryID.flatMap { store.categories()[$0] }), provider: parsed.providerID)
    }

    /// Episodes of a series item (`get_series_info`, bounded to 8 MiB), ordered by season/episode.
    func seriesEpisodes(itemID: String) async throws -> [MediaItem] {
        guard let parsed = IPTVVODItemID.parse(itemID), parsed.part == .series, let numeric = Int(parsed.key),
              let secret = readSecret(providerID: parsed.providerID), let server = secret.serverURL,
              let username = secret.username, let password = secret.password,
              var components = IPTVXtream.apiURL(server: server, username: username, password: password,
                                                 action: "get_series_info").flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: false) })
        else { throw IPTVError.invalidSource }
        components.queryItems = (components.queryItems ?? []) + [URLQueryItem(name: "series_id", value: String(numeric))]
        guard let url = components.url else { throw IPTVError.invalidSource }
        let data = try await boundedData(from: url, maxBytes: 8 * 1024 * 1024, what: "series details")
        let name = (await vodItem(id: itemID))?.title ?? "Series"
        let providerID = parsed.providerID
        let items = try await Self.runDetached {
            try IPTVVODMapper.episodes(from: data, providerID: providerID, seriesItemID: itemID, seriesName: name)
        }
        if episodeItems.count > 2000 { episodeItems.removeAll() }
        for item in items { episodeItems[item.id] = item }
        return items.map { applyingProgress($0, provider: providerID) }
    }

    /// Resolves a movie or episode item to a source for the shared `PlaybackCoordinator.start(source:...)`.
    func vodPlaybackSource(itemID: String) async throws -> PlaybackSource {
        guard let parsed = IPTVVODItemID.parse(itemID), parsed.part != .series,
              let secret = readSecret(providerID: parsed.providerID), let server = secret.serverURL,
              let username = secret.username, let password = secret.password else { throw IPTVError.invalidSource }
        var key = parsed.key
        if parsed.part == .movie {
            guard let numeric = Int(key) else { throw IPTVError.invalidSource }
            let store = vodStore(providerID: parsed.providerID, kind: .movie)
            let record = try? await Self.runDetached { try store.record(id: numeric) }
            let ext = record?.ext ?? "mp4"
            key = "\(numeric).\(ext)"
        }
        guard let url = IPTVXtream.vodURL(server: server, username: username, password: password,
                                          part: parsed.part, key: key) else { throw IPTVError.invalidSource }
        let ext = url.pathExtension.lowercased()
        let item = parsed.part == .movie ? await vodItem(id: itemID) :
            (episodeItems[itemID] ?? progressRecords(parsed.providerID)[itemID]?.item)
        return PlaybackSource(url: url, httpHeaders: [:], mode: .directPlay, container: ext.isEmpty ? "VOD" : ext,
                              videoCodec: "—", audioCodec: "—", resolution: "—", isLive: false,
                              reporting: item.map { IPTVVODProgressReporter(service: self, item: $0) })
    }

    /// Re-runs one optional stage after a failure (the setup card's Retry).
    func retryImportStage(providerID: UUID, movies: Bool = false, series: Bool = false, guide: Bool = false) {
        guard providers.contains(where: { $0.id == providerID }) else { return }
        // The guide has its own single-flight task, so Retry works while Movies or Series are still
        // loading (it used to be dropped silently when any optional stage was running).
        if guide { Task { [weak self] in await self?.importGuide(providerID: providerID) } }
        guard (movies || series), optionalLoadTasks[providerID] == nil else { return }
        let secret = readSecret(providerID: providerID)
        optionalLoadTasks[providerID] = Task { [weak self] in
            guard let self else { return }
            defer { self.optionalLoadTasks[providerID] = nil }
            if movies, let secret { self.markStage(providerID, key: .movies, state: .loading, count: nil, message: nil)
                await self.loadVODCatalog(providerID: providerID, secret: secret, kind: .movie) }
            if series, let secret { self.markStage(providerID, key: .series, state: .loading, count: nil, message: nil)
                await self.loadVODCatalog(providerID: providerID, secret: secret, kind: .series) }
        }
    }

    private enum ProgressKey { case movies, series, guide }

    private func markStage(_ id: UUID, key: ProgressKey, state: IPTVStageState,
                           count: Int?, message: String?) {
        guard var progress = importProgress, progress.providerID == id else { return }
        switch key {
        case .movies:
            progress.movies = state; progress.movieCount = count; progress.moviesMessage = message
        case .series:
            progress.series = state; progress.seriesCount = count; progress.seriesMessage = message
        case .guide:
            progress.guide = state; progress.guideCount = count; progress.guideMessage = message
        }
        importProgress = progress
    }

    /// Re-imports the selected provider's guide. The outcome (including a specific failure reason) is
    /// in `guideStatuses`; this never throws and never sets the channel-refresh `errorMessage`.
    func refreshSelectedGuide() async {
        guard let id = selectedProviderID else { return }
        await importGuide(providerID: id)
    }

    func guideStatus(for providerID: UUID?) -> IPTVGuideStatus? {
        providerID.flatMap { guideStatuses[$0] }
    }

    /// True when guide data for the provider is loaded (the grid has something to show).
    func hasGuide(for providerID: UUID?) -> Bool {
        providerID.flatMap { guides[$0] }.map { !$0.isEmpty } ?? false
    }

    func removeProvider(id: UUID) {
        channelImportTasks[id]?.cancel()
        optionalLoadTasks[id]?.cancel()
        persistenceTasks[id]?.cancel()
        searchIndexTasks[id]?.cancel()
        guideImportTasks[id]?.cancel()
        guideImportTasks[id] = nil
        guides[id] = nil
        shortGuides = shortGuides.filter { !$0.key.hasPrefix(id.uuidString + ":") }
        guideStatuses[id] = nil
        lastGuideSummary[id] = nil
        autoGuideAttempted.remove(id)
        saveGuideStatuses()
        providers.removeAll { $0.id == id }
        channels.removeAll { $0.providerID == id }
        searchDocuments[id] = nil
        searchIndexTasks[id] = nil
        searchIndexGenerations[id] = nil
        channelImportTasks[id] = nil
        optionalLoadTasks[id] = nil
        persistenceTasks[id] = nil
        keychain.delete(account: secretAccount(id))
        try? FileManager.default.removeItem(at: channelCacheURL(id))
        try? FileManager.default.removeItem(at: guideCacheURL(id))
        for kind in IPTVVODKind.allCases { vodStore(providerID: id, kind: kind).remove() }
        for kind in IPTVVODKind.allCases { vodCatalogStates[vodKey(providerID: id, kind: kind)] = nil }
        if selectedProviderID == id { selectedProviderID = providers.first?.id }
        saveProviders()
        publishGuides()
    }

    func programs(for channel: IPTVChannel, from date: Date = .now) -> [EPGProgram] {
        // Reading the revision registers the caller (a SwiftUI body) for re-evaluation when guide data
        // changes; the indexes themselves are deliberately not observed.
        _ = guideRevision
        var matched = guides[channel.providerID]?.programs(for: channel) ?? []
        if matched.isEmpty { matched = shortGuides[channel.id] ?? [] }
        let cutoff = date.addingTimeInterval(-6 * 3600)
        return matched.filter { $0.endDate > cutoff }.sorted { $0.startDate < $1.startDate }
    }

    /// Xtream `get_short_epg` for one channel, used by the channel screen when the XMLTV guide has no
    /// listings for it (a panel with no or a mismatched XMLTV export often still answers this). The
    /// result is kept for the session; a failure or empty answer is not retried until the next refresh.
    func loadShortGuide(for channel: IPTVChannel) async {
        guard shortGuides[channel.id] == nil,
              providers.first(where: { $0.id == channel.providerID })?.kind == .xtream,
              (guides[channel.providerID]?.programs(for: channel) ?? []).isEmpty,
              let streamID = channel.id.split(separator: ":").last.flatMap({ Int($0) }),
              let secret = readSecret(providerID: channel.providerID),
              let server = secret.serverURL, let username = secret.username, let password = secret.password,
              let base = IPTVXtream.apiURL(server: server, username: username, password: password, action: "get_short_epg"),
              var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return }
        shortGuides[channel.id] = []
        components.queryItems = (components.queryItems ?? []) + [URLQueryItem(name: "stream_id", value: String(streamID)),
                                                                 URLQueryItem(name: "limit", value: "16")]
        guard let url = components.url else { return }
        do {
            let data = try await boundedData(from: url, maxBytes: 2 * 1024 * 1024, what: "channel guide")
            let channelID = channel.id
            let found = try await Self.runDetached { IPTVXtream.shortEPG(from: data, channelID: channelID) }
            guard !found.isEmpty, providers.contains(where: { $0.id == channel.providerID }) else { return }
            shortGuides[channel.id] = found
            guideRevision &+= 1
        } catch {
            // Best effort: the XMLTV status already explains the missing guide.
        }
    }

    func currentProgram(for channel: IPTVChannel, at date: Date = .now) -> EPGProgram? {
        programs(for: channel, from: date).first { $0.isCurrent(at: date) }
    }

    private var favoriteIDs: Set<String> {
        Set(defaults.stringArray(forKey: Self.favoriteKey) ?? [])
    }

    private var recentIDs: [String] {
        defaults.stringArray(forKey: Self.recentKey) ?? []
    }

    private struct XtreamLoadResult {
        let channels: [IPTVChannel]
        let hitChannelLimit: Bool
        let epgURL: URL?
        let authenticationLatency: TimeInterval
        let networkLatency: TimeInterval
        let decodingLatency: TimeInterval
        let normalizationLatency: TimeInterval
    }

    private func loadXtream(providerID: UUID, secret: IPTVProviderSecret) async throws -> XtreamLoadResult {
        guard let server = secret.serverURL,
              let username = secret.username, let password = secret.password,
              let accountURL = IPTVXtream.apiURL(server: server, username: username, password: password),
              let categoryURL = IPTVXtream.apiURL(server: server, username: username, password: password,
                                                  action: "get_live_categories"),
              let streamURL = IPTVXtream.apiURL(server: server, username: username, password: password,
                                                action: "get_live_streams") else { throw IPTVError.invalidSource }
        let networkStart = Date.now
        // Authenticate first so bad credentials or an expired account report themselves instead of
        // surfacing as an empty or undecodable channel list. Panels that answer in a non-standard
        // shape are not rejected here; the stream list decides.
        let accountData = try await boundedData(from: accountURL, maxBytes: IPTVCatalogLimits.maximumAccountBytes, what: "account response")
        let outputFormats = try IPTVXtream.account(from: accountData)
        let authenticationLatency = Date.now.timeIntervalSince(networkStart)
        // Categories only label channels; a failure there must not block the catalog.
        async let categoryData = try? boundedData(from: categoryURL, maxBytes: IPTVCatalogLimits.maximumCategoryBytes, what: "channel categories")
        async let streamData = boundedData(from: streamURL, maxBytes: Self.maxPlaylistBytes, what: "live channel list")
        let streamPayload = try await streamData
        let categoryPayload = await categoryData
        let networkLatency = Date.now.timeIntervalSince(networkStart)
        let decodingStart = Date.now
        let decoded = try await Task.detached(priority: .userInitiated) {
            let categories = categoryPayload.flatMap { try? IPTVXtream.categories(from: $0) } ?? [:]
            return (categories, try IPTVXtream.streams(from: streamPayload))
        }.value
        let decodingLatency = Date.now.timeIntervalSince(decodingStart)
        let normalizationStart = Date.now
        let channelLimit = Self.maxChannels
        let built = await Task.detached(priority: .userInitiated) {
            IPTVXtream.channels(from: decoded.1, categories: decoded.0, providerID: providerID,
                                server: server, username: username, password: password,
                                allowedOutputFormats: outputFormats, limit: channelLimit)
        }.value
        let normalizationLatency = Date.now.timeIntervalSince(normalizationStart)
        let epg = IPTVXtream.apiURL(server: server, username: username, password: password, file: "xmltv.php")
        return XtreamLoadResult(channels: built.channels, hitChannelLimit: built.hitLimit, epgURL: epg,
                                authenticationLatency: authenticationLatency,
                                networkLatency: networkLatency,
                                decodingLatency: decodingLatency,
                                normalizationLatency: normalizationLatency)
    }

    // MARK: Guide import (Build 4)

    /// The guide address for a provider: its explicit XMLTV URL, else the Xtream panel's `xmltv.php`.
    private func guideURL(for providerID: UUID) -> URL? {
        guard let secret = readSecret(providerID: providerID) else { return nil }
        if let explicit = secret.epgURL?.nilIfBlank { return IPTVXtream.webURL(explicit) }
        if let server = secret.serverURL, let username = secret.username, let password = secret.password {
            return IPTVXtream.apiURL(server: server, username: username, password: password, file: "xmltv.php")
        }
        return nil
    }

    /// Imports (or re-imports) one provider's guide and returns how it ended.
    ///
    /// Single-flight per provider: a second call while one is running joins it. The work runs in a
    /// service-owned task, so cancelling the caller (a SwiftUI `.task` that is torn down when the
    /// viewer leaves the screen) does not cancel the import. Only removing the provider does.
    @discardableResult
    func importGuide(providerID: UUID, explicitURL: URL? = nil) async -> IPTVGuideStatus {
        if let running = guideImportTasks[providerID] { return await running.value }
        guard providers.contains(where: { $0.id == providerID }) else { return .notLoaded }
        let task = Task { [weak self] () -> IPTVGuideStatus in
            guard let self else { return .notLoaded }
            let status = await self.performGuideImport(providerID: providerID, explicitURL: explicitURL)
            self.guideImportTasks[providerID] = nil
            return status
        }
        guideImportTasks[providerID] = task
        return await task.value
    }

    /// Starts a guide import when the provider's guide is missing, stale or never loaded, at most once
    /// per app session per provider (Retry and Refresh are the explicit controls after that).
    func ensureGuide(providerID: UUID, now: Date = .now) {
        guard providers.contains(where: { $0.id == providerID }),
              guideImportTasks[providerID] == nil, channelImportTasks[providerID] == nil,
              optionalLoadTasks[providerID] == nil, !autoGuideAttempted.contains(providerID),
              channels.contains(where: { $0.providerID == providerID }) else { return }
        if let guide = guides[providerID], !guide.isEmpty,
           now.timeIntervalSince(guide.fetchedAt) < 6 * 3600, guide.covers(now, horizon: 60 * 60) { return }
        autoGuideAttempted.insert(providerID)
        Task { [weak self] in await self?.importGuide(providerID: providerID) }
    }

    private func performGuideImport(providerID: UUID, explicitURL: URL?) async -> IPTVGuideStatus {
        guard let url = explicitURL ?? guideURL(for: providerID) else {
            let status = IPTVGuideStatus.failed(.noGuideURL, "This provider has no guide address. Add an XMLTV guide URL in provider settings.")
            return finishGuideImport(providerID, status)
        }
        setGuideStatus(providerID, .importing())
        markStage(providerID, key: .guide, state: .loading, count: nil, message: nil)
        do {
            return finishGuideImport(providerID, try await runGuideImport(providerID: providerID, url: url))
        } catch {
            guard providers.contains(where: { $0.id == providerID }) else { return .notLoaded }
            return finishGuideImport(providerID, IPTVGuideFailure.status(for: error))
        }
    }

    /// Records the outcome and mirrors it into the setup card. Logs only counts and a reason code.
    private func finishGuideImport(_ providerID: UUID, _ status: IPTVGuideStatus) -> IPTVGuideStatus {
        guard providers.contains(where: { $0.id == providerID }) else { return .notLoaded }
        setGuideStatus(providerID, status)
        switch status.state {
        case .ready, .partial:
            markGuideReady(providerID, count: status.programmeCount, message: status.state == .partial ? status.message : nil)
        case .failed:
            markStage(providerID, key: .guide, state: .failed, count: nil, message: status.message)
        case .importing, .notLoaded:
            break
        }
        guideLog.info("guide import provider=\(providerID.uuidString.prefix(8), privacy: .public) state=\(status.state.rawValue, privacy: .public) reason=\(status.reason.rawValue, privacy: .public) programmes=\(status.programmeCount) feedChannels=\(status.feedChannelCount) matched=\(status.matchedChannelCount) http=\(status.httpStatus ?? 0)")
        return status
    }

    private func setGuideStatus(_ providerID: UUID, _ status: IPTVGuideStatus) {
        guideStatuses[providerID] = status
        // `importing` is transient and never persisted as a final answer.
        saveGuideStatuses()
    }

    private func saveGuideStatuses() {
        if let data = try? JSONEncoder().encode(guideStatuses) { defaults.set(data, forKey: Self.guideStatusKey) }
    }

    private func runGuideImport(providerID: UUID, url: URL) async throws -> IPTVGuideStatus {
        let file = try await downloadFile(from: url, maxBytes: Self.maxGuideBytes, what: "program guide", isGuide: true)
        defer { try? FileManager.default.removeItem(at: file) }
        let prefix = providerID.uuidString + ":"
        let mine = channels.filter { $0.providerID == providerID }
        let work = cacheDirectory.appendingPathComponent("guide-work", isDirectory: true)
        let now = Date.now
        // Matching keys, the parse and the index are built off the main actor: 40,000 channel names
        // and a guide of hundreds of MB must not run on it.
        let built = try await Self.runDetached { () -> (IPTVGuideResult, IPTVProviderGuide) in
            let ids = Set(mine.compactMap { IPTVGuideMatching.key($0.guideID) })
            let names = Set(mine.flatMap { IPTVGuideMatching.nameKeys(for: $0.name) })
            let options = IPTVGuideOptions.catalog(now: now, guideIDs: ids, names: names)
            let result = try IPTVGuideImporter.run(file: file, options: options, workDirectory: work,
                                                   maximumExpandedBytes: IPTVCatalogLimits.maximumGuideExpandedBytes)
            let tagged = result.programs.map {
                EPGProgram(id: prefix + $0.id, channelID: $0.channelID, title: $0.title,
                           startDate: $0.startDate, endDate: $0.endDate, synopsis: $0.synopsis)
            }
            return (result, IPTVProviderGuide(programs: tagged, aliases: result.aliases, fetchedAt: now))
        }
        guard providers.contains(where: { $0.id == providerID }) else { throw CancellationError() }
        let result = built.0
        lastGuideSummary[providerID] = IPTVGuideSummary(kept: result.programs.count, seen: result.programmesSeen,
                                                        hitProgramLimit: result.hitProgramLimit,
                                                        sourceTruncated: result.sourceTruncated)
        let status = IPTVGuideOutcome.status(for: result, channelCount: mine.count, now: now)
        // An import that finds nothing never replaces a guide that has something.
        guard !built.1.isEmpty else { return status }
        guides[providerID] = built.1
        shortGuides = shortGuides.filter { $0.key.hasPrefix(prefix) == false }
        publishGuides()
        persistGuide(built.1, providerID: providerID)
        return status
    }

    /// Re-flattens `programs` and bumps `guideRevision` after any guide change.
    private func publishGuides() {
        programs = guides.values.flatMap(\.programs)
        guideRevision &+= 1
    }

    private func persistGuide(_ guide: IPTVProviderGuide, providerID: UUID) {
        let cache = GuideCache(fetchedAt: guide.fetchedAt, programs: guide.programs, aliases: guide.aliases)
        let cacheURL = guideCacheURL(providerID)
        let directory = cacheDirectory
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? JSONEncoder().encode(cache).write(to: cacheURL, options: .atomic)
        }
    }

    private func downloadFile(from url: URL, maxBytes: Int, what: String, isGuide: Bool = false) async throws -> URL {
        try await IPTVFileDownloader.download(session: session, url: url, maxBytes: Int64(maxBytes), what: what,
                                              retryDelays: retryDelays,
                                              request: isGuide ? { IPTVRequestPolicy.guideRequest(for: $0) }
                                                               : { IPTVRequestPolicy.request(for: $0) }) { [weak self] diagnostics in
            Task { @MainActor in self?.downloadDiagnostics[diagnostics.what] = diagnostics }
        }
    }

    /// Small bodies (account, categories, M3U, series details): downloaded to disk with the same
    /// network-side cap and retry, then read.
    private func boundedData(from url: URL, maxBytes: Int, what: String = "provider response") async throws -> Data {
        let file = try await downloadFile(from: url, maxBytes: maxBytes, what: what)
        defer { try? FileManager.default.removeItem(at: file) }
        return try await Task.detached(priority: .userInitiated) { try Data(contentsOf: file) }.value
    }

    private func saveProviders() {
        if let data = try? JSONEncoder().encode(providers) { defaults.set(data, forKey: Self.providerKey) }
    }

    private func saveSecret(_ secret: IPTVProviderSecret, providerID: UUID) throws {
        let data = try JSONEncoder().encode(secret)
        try keychain.save(String(decoding: data, as: UTF8.self), account: secretAccount(providerID))
    }

    private func readSecret(providerID: UUID) -> IPTVProviderSecret? {
        keychain.read(account: secretAccount(providerID))
            .flatMap { try? JSONDecoder().decode(IPTVProviderSecret.self, from: Data($0.utf8)) }
    }

    private func secretAccount(_ id: UUID) -> String { "iptv-provider-\(id.uuidString)" }

    private struct CachedCatalogSnapshot {
        let channels: [IPTVChannel]
        let guides: [UUID: IPTVProviderGuide]
        let searchDocuments: [UUID: [IPTVChannelSearchDocument]]
    }

    private nonisolated static func readCachedCatalogs(providers: [IPTVProvider], directory: URL)
        -> CachedCatalogSnapshot {
        var channels: [IPTVChannel] = []
        var guides: [UUID: IPTVProviderGuide] = [:]
        var documents: [UUID: [IPTVChannelSearchDocument]] = [:]
        let cutoff = Date.now.addingTimeInterval(-7 * 24 * 3600)
        // Programmes that ended long ago are the bulk of a day-old cache and can never be shown.
        let pruneBefore = Date.now.addingTimeInterval(-6 * 3600)
        var keptPrograms = 0
        for provider in providers {
            let channelURL = directory.appendingPathComponent("channels-\(provider.id.uuidString).json")
            if let data = try? Data(contentsOf: channelURL),
               let cached = try? JSONDecoder().decode([IPTVChannel].self, from: data) {
                let bounded = Array(cached.prefix(IPTVCatalogLimits.maximumChannels))
                channels.append(contentsOf: bounded)
                documents[provider.id] = IPTVChannelSearchEngine.build(channels: bounded)
            }
            let guideURL = directory.appendingPathComponent("guide-\(provider.id.uuidString).json")
            if let data = try? Data(contentsOf: guideURL),
               let cache = try? JSONDecoder().decode(GuideCache.self, from: data),
               cache.fetchedAt >= cutoff {
                let room = max(0, IPTVCatalogLimits.maximumPrograms - keptPrograms)
                let live = cache.programs.filter { $0.endDate > pruneBefore }.prefix(room)
                keptPrograms += live.count
                guides[provider.id] = IPTVProviderGuide(programs: Array(live), aliases: cache.aliases, fetchedAt: cache.fetchedAt)
            }
        }
        return CachedCatalogSnapshot(channels: channels, guides: guides, searchDocuments: documents)
    }

    private func saveChannels(_ value: [IPTVChannel], providerID: UUID) {
        try? writeCache(Array(value.prefix(Self.maxChannels)), to: channelCacheURL(providerID))
    }

    private func persistChannelsInBackground(_ value: [IPTVChannel], providerID: UUID) {
        persistenceTasks[providerID]?.cancel()
        let bounded = Array(value.prefix(Self.maxChannels))
        let url = channelCacheURL(providerID)
        persistenceTasks[providerID] = Task { [weak self] in
            let started = Date.now
            do {
                try await Task.detached(priority: .utility) {
                    try Task.checkCancellation()
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                            withIntermediateDirectories: true)
                    try JSONEncoder().encode(bounded).write(to: url, options: .atomic)
                }.value
                guard let self else { return }
                if var metrics = self.lastImportMetrics, self.importProgress?.providerID == providerID {
                    metrics.persistenceLatency = Date.now.timeIntervalSince(started)
                    self.lastImportMetrics = metrics
                    self.logTimingsIfComplete(providerID: providerID)
                }
            } catch { }
            self?.persistenceTasks[providerID] = nil
        }
    }

    private func cachedChannels(providerID: UUID) -> [IPTVChannel] {
        (try? Data(contentsOf: channelCacheURL(providerID)))
            .flatMap { try? JSONDecoder().decode([IPTVChannel].self, from: $0) } ?? []
    }

    private func writeCache<T: Encodable>(_ value: T, to url: URL) throws {
        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
    }

    private func channelCacheURL(_ id: UUID) -> URL {
        cacheDirectory.appendingPathComponent("channels-\(id.uuidString).json")
    }

    private func guideCacheURL(_ id: UUID) -> URL {
        cacheDirectory.appendingPathComponent("guide-\(id.uuidString).json")
    }
}

@MainActor
private final class IPTVVODProgressReporter: PlaybackReportTransport {
    private weak var service: IPTVService?
    private let item: MediaItem
    init(service: IPTVService, item: MediaItem) { self.service = service; self.item = item }
    func send(_ event: PlaybackReportEvent) async throws { service?.recordVODProgress(event, item: item) }
}

/// Single-pass M3U parser. Behavior carried over from the donor's streaming scanner:
/// quote-aware display names, attribute parsing that tolerates repeated keys, http(s)-only stream
/// URLs, a limit flag, and duplicate handling. Channel IDs keep the existing
/// `<providerID>:<tvg-id or name>` form so saved favorites and recents keep resolving; only a
/// later entry that reuses an ID with a different name gets a name-qualified ID, and an exact
/// repeat of the same id and name is dropped.
enum M3UParser {
    static func parse(data: Data, providerID: UUID, limit: Int) throws -> M3UPlaylist {
        guard limit > 0 else { throw IPTVError.invalidSource }
        var channels: [IPTVChannel] = []
        var pending: (name: String, attributes: [String: String])?
        var epgURL: URL?
        var seenIDs = Set<String>()
        var seenEntries = Set<String>()
        var hitLimit = false
        var cursor = data.startIndex
        var lineCount = 0
        while let raw = nextLine(in: data, cursor: &cursor) {
            lineCount += 1
            if lineCount.isMultiple(of: 512), Task.isCancelled { throw CancellationError() }
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
            if line.hasPrefix("#EXTM3U") {
                let attributes = parseAttributes(line)
                // `url-tvg` may list several guides separated by commas; the first is used.
                epgURL = (attributes["url-tvg"] ?? attributes["x-tvg-url"])
                    .flatMap { $0.split(separator: ",").first.map(String.init) }.flatMap(IPTVXtream.webURL)
            } else if line.hasPrefix("#EXTINF:") {
                let name = displayName(in: line)?.trimmingCharacters(in: .whitespacesAndNewlines)
                pending = name.flatMap { $0.isEmpty ? nil : ($0, parseAttributes(line)) }
            } else if !line.isEmpty, !line.hasPrefix("#"), let item = pending {
                pending = nil
                guard let url = IPTVXtream.webURL(line) else { continue }
                let guideID = item.attributes["tvg-id"]?.nilIfBlank
                let folded = item.name.folding(options: [.caseInsensitive, .diacriticInsensitive],
                                               locale: Locale(identifier: "en_US_POSIX")).lowercased()
                let stable = guideID ?? item.name
                guard seenEntries.insert("\(stable)\u{1F}\(folded)").inserted else { continue }
                var id = providerID.uuidString + ":" + stable
                if !seenIDs.insert(id).inserted {
                    id += "#" + folded
                    guard seenIDs.insert(id).inserted else { continue }
                }
                if channels.count >= limit { hitLimit = true; break }
                channels.append(IPTVChannel(
                    id: id, providerID: providerID, guideID: guideID, name: item.name,
                    streamURL: url, logoURL: item.attributes["tvg-logo"].flatMap(IPTVXtream.webURL),
                    category: item.attributes["group-title"]?.nonempty ?? "Other",
                    number: item.attributes["tvg-chno"]?.nilIfBlank
                ))
            }
        }
        guard !channels.isEmpty || lineCount > 0 else { throw IPTVError.invalidSource }
        return M3UPlaylist(channels: channels, epgURL: epgURL, hitChannelLimit: hitLimit)
    }

    /// One line at a time from the raw bytes, so a 40 MB playlist is never held as a second
    /// full-size `String` plus a split-line array. Each line decodes as UTF-8, falling back to Latin-1.
    private static func nextLine(in data: Data, cursor: inout Data.Index) -> String? {
        guard cursor < data.endIndex else { return nil }
        let start = cursor
        while cursor < data.endIndex, data[cursor] != 0x0A, data[cursor] != 0x0D {
            cursor = data.index(after: cursor)
        }
        let line = data[start..<cursor]
        if cursor < data.endIndex {
            let first = data[cursor]
            cursor = data.index(after: cursor)
            if first == 0x0D, cursor < data.endIndex, data[cursor] == 0x0A { cursor = data.index(after: cursor) }
        }
        return String(data: line, encoding: .utf8) ?? String(data: line, encoding: .isoLatin1) ?? ""
    }

    /// The channel name follows the first comma that is not inside a quoted attribute value.
    private static func displayName(in line: String) -> String? {
        var quoted = false
        for index in line.indices {
            if line[index] == "\"" { quoted.toggle() }
            if line[index] == ",", !quoted { return String(line[line.index(after: index)...]) }
        }
        return nil
    }

    /// Compiled once: a 40,000-channel playlist would otherwise compile it 40,000+ times.
    private static let attributePattern = try? NSRegularExpression(pattern: #"([A-Za-z0-9_-]+)="([^"]*)""#)

    /// Repeated keys keep the first value; `Dictionary(uniqueKeysWithValues:)` would trap on them.
    private static func parseAttributes(_ line: String) -> [String: String] {
        guard let regex = attributePattern else { return [:] }
        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        var result: [String: String] = [:]
        for match in regex.matches(in: line, range: range) {
            guard let keyRange = Range(match.range(at: 1), in: line),
                  let valueRange = Range(match.range(at: 2), in: line) else { continue }
            let key = String(line[keyRange]).lowercased()
            if result[key] == nil { result[key] = String(line[valueRange]) }
        }
        return result
    }
}

struct IPTVGuideSummary: Equatable, Sendable {
    let kept: Int
    let seen: Int
    let hitProgramLimit: Bool
    let sourceTruncated: Bool
}

private struct GuideCache: Codable {
    let fetchedAt: Date
    let programs: [EPGProgram]
    let aliases: [String: String]
}

private extension String {
    var nilIfBlank: String? {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
    var nonempty: String? { nilIfBlank }
}
