import Foundation
import Observation
import OSLog

@MainActor
@Observable
final class IPTVService {
    private(set) var providers: [IPTVProvider] = []
    private(set) var channels: [IPTVChannel] = []
    private(set) var programs: [EPGProgram] = []
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var importProgress: IPTVImportProgress?
    /// Last guide import per provider: programmes kept versus seen, and whether it was cut short.
    private(set) var lastGuideSummary: [UUID: IPTVGuideSummary] = [:]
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
    private(set) var vodCatalogStates: [String: IPTVVODCatalogState] = [:]
    private var guideAliases: [String: String] = [:]
    private var channelImportTasks: [UUID: Task<Void, Never>] = [:]
    private var optionalLoadTasks: [UUID: Task<Void, Never>] = [:]
    private var persistenceTasks: [UUID: Task<Void, Never>] = [:]
    private var refreshingProviderIDs: Set<UUID> = []
    private var importStartedAt: [UUID: Date] = [:]
    private var searchDocuments: [UUID: [IPTVChannelSearchDocument]] = [:]
    @ObservationIgnored private var searchIndexTasks: [UUID: Task<[IPTVChannelSearchDocument], Never>] = [:]
    @ObservationIgnored private var searchIndexGenerations: [UUID: UUID] = [:]
    @ObservationIgnored private var programsByChannelID: [String: [EPGProgram]] = [:]
    @ObservationIgnored private var guideIDsByNormalizedName: [String: [String]] = [:]
    private let timingLog = Logger(subsystem: "com.cubbiestream.app", category: "IPTVImport")

    private static let providerKey = "iptv.providers.v1"
    private static let favoriteKey = "iptv.favorites.v1"
    private static let recentKey = "iptv.recents.v1"
    private static let maxPlaylistBytes = IPTVCatalogLimits.maximumPlaylistBytes
    private static let maxGuideBytes = IPTVCatalogLimits.maximumGuideDownloadBytes
    private static let maxChannels = IPTVCatalogLimits.maximumChannels
    private static let maxPrograms = IPTVCatalogLimits.maximumPrograms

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
        if let data = defaults.data(forKey: Self.providerKey),
           let saved = try? JSONDecoder().decode([IPTVProvider].self, from: data) {
            providers = saved
            selectedProviderID = saved.first?.id
            let directory = self.cacheDirectory
            Task { [weak self] in
                let snapshot = await Task.detached(priority: .utility) {
                    Self.readCachedCatalogs(providers: saved, directory: directory)
                }.value
                guard let self else { return }
                self.channels = snapshot.channels
                self.programs = snapshot.programs
                self.guideAliases = snapshot.aliases
                self.searchDocuments = snapshot.searchDocuments
                self.rebuildGuideIndex()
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

    func toggleFavorite(_ channel: IPTVChannel) {
        var ids = favoriteIDs
        if ids.contains(channel.id) { ids.remove(channel.id) } else { ids.insert(channel.id) }
        defaults.set(Array(ids), forKey: Self.favoriteKey)
    }

    func markWatched(_ channel: IPTVChannel) {
        var ids = recentIDs.filter { $0 != channel.id }
        ids.insert(channel.id, at: 0)
        defaults.set(Array(ids.prefix(30)), forKey: Self.recentKey)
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
            markImportFailure(id, stage: .guide, message: "No guide URL was provided.")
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
                do {
                    try await refreshGuide(providerID: providerID, url: guideURL)
                    markGuideReady(providerID, count: programs.filter { $0.id.hasPrefix(providerID.uuidString + ":") }.count)
                } catch {
                    errorMessage = "Channels refreshed. Guide unavailable: \(error.localizedDescription)"
                    markImportFailure(providerID, stage: .guide, message: error.localizedDescription)
                }
            } else if includeGuide {
                markImportFailure(providerID, stage: .guide, message: "No guide URL was provided.")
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

    private func markGuideReady(_ id: UUID, count: Int) {
        guard var progress = importProgress, progress.providerID == id else { return }
        progress.guide = .ready
        progress.guideCount = count
        progress.guideMessage = nil
        importProgress = progress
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
            markStage(providerID, key: .guide, state: .unavailable, count: nil, message: "No guide URL was provided.")
            return
        }
        do {
            try await refreshGuide(providerID: providerID, url: url)
            markGuideReady(providerID, count: programs.filter { $0.id.hasPrefix(providerID.uuidString + ":") }.count)
        } catch is CancellationError {
            return
        } catch {
            markStage(providerID, key: .guide, state: .failed, count: nil, message: error.localizedDescription)
        }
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
            var note: String?
            if summary.hitEntryLimit { note = "Showing the first \(IPTVCatalogLimits.maximumVODEntries.formatted()) entries." }
            else if !summary.sourceComplete { note = "The provider response was cut off; showing what was received." }
            let warning = note ?? (summary.oversizedSkipped > 0 ? "Some oversized entries were skipped." : nil)
            vodCatalogStates[stateKey] = Self.vodState(for: summary)
            markStage(providerID, key: key, state: .ready, count: summary.entries, message: warning)
        } catch is CancellationError {
            vodCatalogStates[stateKey] = store.exists ? .partial("Refresh was cancelled; showing the saved catalog.") : .notImported
            return
        } catch {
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

    func vodItem(id: String) async -> MediaItem? {
        guard let parsed = IPTVVODItemID.parse(id), parsed.part != .episode, let numeric = Int(parsed.key) else { return nil }
        let kind: IPTVVODKind = parsed.part == .movie ? .movie : .series
        let store = vodStore(providerID: parsed.providerID, kind: kind)
        guard let record = try? await Self.runDetached({ try store.record(id: numeric) }) else { return nil }
        return IPTVVODMapper.mediaItem(record, providerID: parsed.providerID, kind: kind,
                                       categoryName: record.categoryID.flatMap { store.categories()[$0] })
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
        return try await Self.runDetached {
            try IPTVVODMapper.episodes(from: data, providerID: providerID, seriesItemID: itemID, seriesName: name)
        }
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
        return PlaybackSource(url: url, httpHeaders: [:], mode: .directPlay, container: ext.isEmpty ? "VOD" : ext,
                              videoCodec: "—", audioCodec: "—", resolution: "—", isLive: false)
    }

    /// Re-runs one optional stage after a failure (the setup card's Retry).
    func retryImportStage(providerID: UUID, movies: Bool = false, series: Bool = false, guide: Bool = false) {
        guard providers.contains(where: { $0.id == providerID }), optionalLoadTasks[providerID] == nil else { return }
        let secret = readSecret(providerID: providerID)
        optionalLoadTasks[providerID] = Task { [weak self] in
            guard let self else { return }
            defer { self.optionalLoadTasks[providerID] = nil }
            if movies, let secret { self.markStage(providerID, key: .movies, state: .loading, count: nil, message: nil)
                await self.loadVODCatalog(providerID: providerID, secret: secret, kind: .movie) }
            if series, let secret { self.markStage(providerID, key: .series, state: .loading, count: nil, message: nil)
                await self.loadVODCatalog(providerID: providerID, secret: secret, kind: .series) }
            if guide {
                self.markStage(providerID, key: .guide, state: .loading, count: nil, message: nil)
                let url = secret?.epgURL.flatMap(URL.init(string:)) ?? secret.flatMap { s in
                    s.serverURL.flatMap { server in
                        IPTVXtream.apiURL(server: server, username: s.username ?? "", password: s.password ?? "", file: "xmltv.php")
                    }
                }
                await self.loadOptionalGuide(providerID: providerID, url: url)
            }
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

    func refreshSelectedGuide() async {
        guard let id = selectedProviderID, let secret = readSecret(providerID: id) else { return }
        let url: URL?
        if let explicit = secret.epgURL { url = URL(string: explicit) }
        else if let server = secret.serverURL, let username = secret.username, let password = secret.password {
            url = IPTVXtream.apiURL(server: server, username: username, password: password, file: "xmltv.php")
        } else { url = nil }
        guard let url else {
            errorMessage = "This provider has no guide URL."
            return
        }
        isLoading = true
        defer { isLoading = false }
        do { try await refreshGuide(providerID: id, url: url); errorMessage = nil }
        catch { errorMessage = error.localizedDescription }
    }

    func removeProvider(id: UUID) {
        channelImportTasks[id]?.cancel()
        optionalLoadTasks[id]?.cancel()
        persistenceTasks[id]?.cancel()
        searchIndexTasks[id]?.cancel()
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
        loadCachedGuides()
    }

    func programs(for channel: IPTVChannel, from date: Date = .now) -> [EPGProgram] {
        let exact = channel.guideID.flatMap { programsByChannelID[$0] } ?? []
        let matched: [EPGProgram]
        if exact.isEmpty {
            let normalized = normalize(channel.name)
            matched = (guideIDsByNormalizedName[normalized] ?? [])
                .flatMap { programsByChannelID[$0] ?? [] }
        } else {
            matched = exact
        }
        return matched.filter { $0.endDate > date.addingTimeInterval(-6 * 3600) }
            .sorted { $0.startDate < $1.startDate }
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

    private func refreshGuide(providerID: UUID, url: URL) async throws {
        let file = try await downloadFile(from: url, maxBytes: Self.maxGuideBytes, what: "program guide")
        defer { try? FileManager.default.removeItem(at: file) }
        let prefix = providerID.uuidString + ":"
        // Only this provider's channels matter; matching by XMLTV id, then by normalized name.
        let mine = channels.filter { $0.providerID == providerID }
        let ids = Set(mine.compactMap(\.guideID))
        let names = Set(mine.map { IPTVGuideMatching.normalize($0.name) })
        let options = IPTVGuideOptions.catalog(guideIDs: ids, names: names)
        let parsed = try await Self.runDetached { () -> ([EPGProgram], [String: String], IPTVGuideResult) in
            let result = try XMLTVParser.parse(fileURL: file, options: options)
            let tagged = result.programs.map {
                EPGProgram(id: prefix + $0.id, channelID: $0.channelID, title: $0.title,
                           startDate: $0.startDate, endDate: $0.endDate, synopsis: $0.synopsis)
            }
            return (tagged, result.aliases, result)
        }
        guard providers.contains(where: { $0.id == providerID }) else { throw CancellationError() }
        lastGuideSummary[providerID] = IPTVGuideSummary(kept: parsed.0.count, seen: parsed.2.programmesSeen,
                                                        hitProgramLimit: parsed.2.hitProgramLimit,
                                                        sourceTruncated: parsed.2.sourceTruncated)
        programs.removeAll { $0.id.hasPrefix(prefix) }
        programs.append(contentsOf: parsed.0)
        guideAliases.merge(parsed.1) { _, new in new }
        rebuildGuideIndex()
        let cache = GuideCache(fetchedAt: .now, programs: parsed.0, aliases: parsed.1)
        let cacheURL = guideCacheURL(providerID)
        let directory = cacheDirectory
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? JSONEncoder().encode(cache).write(to: cacheURL, options: .atomic)
        }
    }

    private func downloadFile(from url: URL, maxBytes: Int, what: String) async throws -> URL {
        try await IPTVFileDownloader.download(session: session, url: url, maxBytes: Int64(maxBytes), what: what,
                                              retryDelays: retryDelays) { [weak self] diagnostics in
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
        let programs: [EPGProgram]
        let aliases: [String: String]
        let searchDocuments: [UUID: [IPTVChannelSearchDocument]]
    }

    private nonisolated static func readCachedCatalogs(providers: [IPTVProvider], directory: URL)
        -> CachedCatalogSnapshot {
        var channels: [IPTVChannel] = []
        var programs: [EPGProgram] = []
        var aliases: [String: String] = [:]
        var documents: [UUID: [IPTVChannelSearchDocument]] = [:]
        let cutoff = Date.now.addingTimeInterval(-7 * 24 * 3600)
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
                programs.append(contentsOf: cache.programs.prefix(max(0, IPTVCatalogLimits.maximumPrograms - programs.count)))
                aliases.merge(cache.aliases) { _, new in new }
            }
        }
        return CachedCatalogSnapshot(channels: channels, programs: programs, aliases: aliases,
                                     searchDocuments: documents)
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

    private func loadCachedCatalogs() {
        channels = providers.flatMap { cachedChannels(providerID: $0.id) }
        loadCachedGuides()
    }

    private func loadCachedGuides() {
        programs = []
        guideAliases = [:]
        let cutoff = Date.now.addingTimeInterval(-7 * 24 * 3600)
        for provider in providers {
            guard let data = try? Data(contentsOf: guideCacheURL(provider.id)),
                  let cache = try? JSONDecoder().decode(GuideCache.self, from: data),
                  cache.fetchedAt >= cutoff else { continue }
            programs.append(contentsOf: cache.programs.prefix(max(0, Self.maxPrograms - programs.count)))
            guideAliases.merge(cache.aliases) { _, new in new }
        }
        rebuildGuideIndex()
    }

    private func rebuildGuideIndex() {
        programsByChannelID = Dictionary(grouping: programs, by: \.channelID)
        guideIDsByNormalizedName = Dictionary(grouping: guideAliases, by: { normalize($0.value) })
            .mapValues { $0.map(\.key) }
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

    private func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .filter { $0.isLetter || $0.isNumber }
    }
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
                epgURL = (attributes["url-tvg"] ?? attributes["x-tvg-url"]).flatMap(IPTVXtream.webURL)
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
