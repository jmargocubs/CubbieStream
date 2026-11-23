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
    private(set) var lastImportMetrics: IPTVImportMetrics?
    var selectedProviderID: UUID?

    private let keychain: any SessionStorage
    private let session: URLSession
    private let defaults: UserDefaults
    private let cacheDirectory: URL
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
    private static let maxPlaylistBytes = 25 * 1024 * 1024
    private static let maxGuideBytes = 50 * 1024 * 1024
    private static let maxChannels = 20_000
    private static let maxPrograms = 100_000

    init(keychain: any SessionStorage = KeychainStore(), session: URLSession = .shared,
         defaults: UserDefaults = .standard, cacheDirectory: URL? = nil) {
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
        let lookup = Dictionary(uniqueKeysWithValues: visibleChannels.map { ($0.id, $0) })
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

    func addM3UFile(name: String, data: Data) throws {
        guard data.count <= Self.maxPlaylistBytes else { throw IPTVError.sourceTooLarge }
        let id = UUID()
        let playlist = try M3UParser.parse(data: data, providerID: id, limit: Self.maxChannels)
        guard !playlist.channels.isEmpty else { throw IPTVError.noChannels }
        let secret = IPTVProviderSecret(playlistURL: nil, serverURL: nil, username: nil,
                                        password: nil, epgURL: playlist.epgURL?.absoluteString)
        try saveSecret(secret, providerID: id)
        let provider = IPTVProvider(id: id, name: name.nonempty ?? "Local Playlist", kind: .m3uFile,
                                    lastRefresh: .now, channelCount: playlist.channels.count)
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
        guard let base = normalizedServerURL(serverURL), !username.isEmpty, !password.isEmpty else {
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
            var guideURL: URL?
            var phaseMetrics = IPTVImportMetrics()
            switch providers[index].kind {
            case .m3uURL:
                guard let value = secret.playlistURL, let url = URL(string: value) else { throw IPTVError.invalidSource }
                let networkStart = Date.now
                let data = try await boundedData(from: url, maxBytes: Self.maxPlaylistBytes)
                phaseMetrics.networkLatency = Date.now.timeIntervalSince(networkStart)
                let decodeStart = Date.now
                let channelLimit = Self.maxChannels
                let playlist = try await Task.detached(priority: .userInitiated) {
                    try M3UParser.parse(data: data, providerID: providerID, limit: channelLimit)
                }.value
                phaseMetrics.decodingLatency = Date.now.timeIntervalSince(decodeStart)
                loaded = playlist.channels
                guideURL = secret.epgURL.flatMap(URL.init(string:)) ?? playlist.epgURL
            case .m3uFile:
                loaded = cachedChannels(providerID: providerID)
                guideURL = secret.epgURL.flatMap(URL.init(string:))
            case .xtream:
                let result = try await loadXtream(providerID: providerID, secret: secret)
                loaded = result.channels
                guideURL = result.epgURL
                phaseMetrics.authenticationLatency = result.networkLatency
                phaseMetrics.networkLatency = result.networkLatency
                phaseMetrics.decodingLatency = result.decodingLatency
                phaseMetrics.normalizationLatency = result.normalizationLatency
            }
            guard !loaded.isEmpty else { throw IPTVError.noChannels }
            channels.removeAll { $0.providerID == providerID }
            channels.append(contentsOf: loaded)
            searchIndexTasks[providerID]?.cancel()
            searchIndexTasks[providerID] = nil
            searchIndexGenerations[providerID] = nil
            searchDocuments[providerID] = nil
            providers[index].lastRefresh = .now
            providers[index].channelCount = loaded.count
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
        guard let secret, let server = secret.serverURL, let base = URL(string: server),
              let username = secret.username, let password = secret.password else { return }
        guard let moviesURL = xtreamURL(base: base, path: "player_api.php", username: username,
                                        password: password, action: "get_vod_streams"),
              let seriesURL = xtreamURL(base: base, path: "player_api.php", username: username,
                                        password: password, action: "get_series") else { return }
        async let moviesData = boundedData(from: moviesURL, maxBytes: Self.maxPlaylistBytes)
        async let seriesData = boundedData(from: seriesURL, maxBytes: Self.maxPlaylistBytes)
        do {
            let moviePayload = try await moviesData
            let movieCount = try await Task.detached(priority: .utility) {
                try Self.jsonArrayCount(data: moviePayload)
            }.value
            markStage(providerID, key: .movies, state: .ready, count: movieCount, message: nil)
        } catch is CancellationError {
            return
        } catch {
            markStage(providerID, key: .movies, state: .failed, count: nil, message: error.localizedDescription)
        }
        do {
            let seriesPayload = try await seriesData
            let seriesCount = try await Task.detached(priority: .utility) {
                try Self.jsonArrayCount(data: seriesPayload)
            }.value
            markStage(providerID, key: .series, state: .ready, count: seriesCount, message: nil)
        } catch is CancellationError {
            return
        } catch {
            markStage(providerID, key: .series, state: .failed, count: nil, message: error.localizedDescription)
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

    private nonisolated static func jsonArrayCount(data: Data) throws -> Int {
        guard let array = try JSONSerialization.jsonObject(with: data) as? [Any] else {
            throw IPTVError.invalidCredentials
        }
        return array.count
    }

    func refreshSelectedGuide() async {
        guard let id = selectedProviderID, let secret = readSecret(providerID: id) else { return }
        let url: URL?
        if let explicit = secret.epgURL { url = URL(string: explicit) }
        else if let server = secret.serverURL, let username = secret.username, let password = secret.password,
                let base = URL(string: server) {
            url = xtreamURL(base: base, path: "xmltv.php", username: username, password: password)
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
        let epgURL: URL?
        let networkLatency: TimeInterval
        let decodingLatency: TimeInterval
        let normalizationLatency: TimeInterval
    }

    private func loadXtream(providerID: UUID, secret: IPTVProviderSecret) async throws -> XtreamLoadResult {
        guard let server = secret.serverURL, let base = URL(string: server),
              let username = secret.username, let password = secret.password else { throw IPTVError.invalidSource }
        let categoryURL = xtreamURL(base: base, path: "player_api.php", username: username,
                                    password: password, action: "get_live_categories")!
        let streamURL = xtreamURL(base: base, path: "player_api.php", username: username,
                                  password: password, action: "get_live_streams")!
        let networkStart = Date.now
        async let categoryData = boundedData(from: categoryURL, maxBytes: 5 * 1024 * 1024)
        async let streamData = boundedData(from: streamURL, maxBytes: Self.maxPlaylistBytes)
        let payloads = try await (categoryData, streamData)
        let networkLatency = Date.now.timeIntervalSince(networkStart)
        let decodingStart = Date.now
        let decoded = try await Task.detached(priority: .userInitiated) {
            let decoder = JSONDecoder()
            do {
                return (try decoder.decode([XtreamCategory].self, from: payloads.0),
                        try decoder.decode([XtreamStream].self, from: payloads.1))
            } catch { throw IPTVError.invalidCredentials }
        }.value
        let decodingLatency = Date.now.timeIntervalSince(decodingStart)
        let normalizationStart = Date.now
        let channelLimit = Self.maxChannels
        let channels = await Task.detached(priority: .userInitiated) {
            let categories = Dictionary(uniqueKeysWithValues: decoded.0.map { ($0.categoryID, $0.categoryName) })
            return decoded.1.prefix(channelLimit).compactMap { item -> IPTVChannel? in
                guard let streamID = item.streamID else { return nil }
                let url = base.appendingPathComponent("live")
                    .appendingPathComponent(username).appendingPathComponent(password)
                    .appendingPathComponent("\(streamID).ts")
                return IPTVChannel(id: "\(providerID.uuidString):\(streamID)", providerID: providerID,
                                   guideID: item.epgChannelID?.nilIfBlank, name: item.name,
                                   streamURL: url, logoURL: item.streamIcon.flatMap(URL.init(string:)),
                                   category: item.categoryID.flatMap { categories[$0] } ?? "Other",
                                   number: item.num.map(String.init))
            }
        }.value
        let normalizationLatency = Date.now.timeIntervalSince(normalizationStart)
        let epg = xtreamURL(base: base, path: "xmltv.php", username: username, password: password)
        return XtreamLoadResult(channels: channels, epgURL: epg,
                                networkLatency: networkLatency,
                                decodingLatency: decodingLatency,
                                normalizationLatency: normalizationLatency)
    }

    private func refreshGuide(providerID: UUID, url: URL) async throws {
        let data = try await boundedData(from: url, maxBytes: Self.maxGuideBytes)
        let result = try XMLTVParser.parse(data: data, limit: Self.maxPrograms)
        programs.removeAll { $0.id.hasPrefix(providerID.uuidString + ":") }
        let tagged = result.programs.map {
            EPGProgram(id: providerID.uuidString + ":" + $0.id, channelID: $0.channelID,
                       title: $0.title, startDate: $0.startDate, endDate: $0.endDate, synopsis: $0.synopsis)
        }
        programs.append(contentsOf: tagged)
        guideAliases.merge(result.aliases) { _, new in new }
        rebuildGuideIndex()
        let cache = GuideCache(fetchedAt: .now, programs: tagged, aliases: result.aliases)
        try? writeCache(cache, to: guideCacheURL(providerID))
    }

    private func boundedData(from url: URL, maxBytes: Int) async throws -> Data {
        let request = IPTVRequestPolicy.request(for: url)
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw IPTVError.invalidSource }
        guard (200..<300).contains(http.statusCode) else { throw IPTVError.requestFailed(http.statusCode) }
        if response.expectedContentLength > Int64(maxBytes) { throw IPTVError.sourceTooLarge }
        var data = Data()
        data.reserveCapacity(min(maxBytes, max(0, Int(response.expectedContentLength))))
        for try await byte in bytes {
            if data.count >= maxBytes { throw IPTVError.sourceTooLarge }
            data.append(byte)
        }
        return data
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
                let bounded = Array(cached.prefix(20_000))
                channels.append(contentsOf: bounded)
                documents[provider.id] = IPTVChannelSearchEngine.build(channels: bounded)
            }
            let guideURL = directory.appendingPathComponent("guide-\(provider.id.uuidString).json")
            if let data = try? Data(contentsOf: guideURL),
               let cache = try? JSONDecoder().decode(GuideCache.self, from: data),
               cache.fetchedAt >= cutoff {
                programs.append(contentsOf: cache.programs.prefix(100_000 - programs.count))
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
            programs.append(contentsOf: cache.programs.prefix(Self.maxPrograms - programs.count))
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

    private func normalizedServerURL(_ value: String) -> URL? {
        guard var components = URLComponents(string: value.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        if components.scheme == nil { components.scheme = "https" }
        guard ["http", "https"].contains(components.scheme?.lowercased()), components.host != nil else { return nil }
        components.path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return components.url
    }

    private func xtreamURL(base: URL, path: String, username: String, password: String,
                           action: String? = nil) -> URL? {
        var components = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        var query = [URLQueryItem(name: "username", value: username), URLQueryItem(name: "password", value: password)]
        if let action { query.append(URLQueryItem(name: "action", value: action)) }
        components?.queryItems = query
        return components?.url
    }

    private func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .filter { $0.isLetter || $0.isNumber }
    }
}

enum M3UParser {
    static func parse(data: Data, providerID: UUID, limit: Int) throws -> M3UPlaylist {
        guard let text = String(data: data, encoding: .utf8) ??
                String(data: data, encoding: .isoLatin1) else { throw IPTVError.invalidSource }
        var channels: [IPTVChannel] = []
        var pending: (name: String, attributes: [String: String])?
        var epgURL: URL?
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("#EXTM3U") {
                let attributes = parseAttributes(line)
                epgURL = (attributes["url-tvg"] ?? attributes["x-tvg-url"]).flatMap(URL.init(string:))
            } else if line.hasPrefix("#EXTINF:") {
                let attributes = parseAttributes(line)
                let name = line.split(separator: ",", maxSplits: 1).last.map(String.init)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? "Channel"
                pending = (name, attributes)
            } else if !line.hasPrefix("#"), let url = URL(string: line), let item = pending {
                let stable = item.attributes["tvg-id"]?.nilIfBlank ?? item.name
                channels.append(IPTVChannel(
                    id: providerID.uuidString + ":" + stable, providerID: providerID,
                    guideID: item.attributes["tvg-id"]?.nilIfBlank, name: item.name,
                    streamURL: url, logoURL: item.attributes["tvg-logo"].flatMap(URL.init(string:)),
                    category: item.attributes["group-title"]?.nonempty ?? "Other",
                    number: item.attributes["tvg-chno"]?.nilIfBlank
                ))
                pending = nil
                if channels.count >= limit { break }
            }
        }
        return M3UPlaylist(channels: channels, epgURL: epgURL)
    }

    private static func parseAttributes(_ line: String) -> [String: String] {
        let pattern = #"([A-Za-z0-9_-]+)="([^"]*)""#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [:] }
        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        return Dictionary(uniqueKeysWithValues: regex.matches(in: line, range: range).compactMap { match in
            guard let keyRange = Range(match.range(at: 1), in: line),
                  let valueRange = Range(match.range(at: 2), in: line) else { return nil }
            return (String(line[keyRange]).lowercased(), String(line[valueRange]))
        })
    }
}

final class XMLTVParser: NSObject, XMLParserDelegate {
    private(set) var programs: [EPGProgram] = []
    private(set) var aliases: [String: String] = [:]
    private let limit: Int
    private var currentChannelID: String?
    private var currentProgram: (channel: String, start: Date, end: Date, title: String?, synopsis: String?)?
    private var text = ""
    private var currentElement = ""

    init(limit: Int) { self.limit = limit }

    static func parse(data: Data, limit: Int) throws -> (programs: [EPGProgram], aliases: [String: String]) {
        let delegate = XMLTVParser(limit: limit)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else { throw parser.parserError ?? IPTVError.invalidSource }
        return (delegate.programs, delegate.aliases)
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        currentElement = elementName
        text = ""
        if elementName == "channel" { currentChannelID = attributeDict["id"] }
        if elementName == "programme", programs.count < limit,
           let channel = attributeDict["channel"],
           let start = Self.date(attributeDict["start"]),
           let end = Self.date(attributeDict["stop"]) {
            currentProgram = (channel, start, end, nil, nil)
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if elementName == "display-name", let id = currentChannelID, aliases[id] == nil { aliases[id] = value }
        if elementName == "title", currentProgram != nil { currentProgram?.title = value }
        if elementName == "desc", currentProgram != nil { currentProgram?.synopsis = value.nilIfBlank }
        if elementName == "programme", let item = currentProgram, let title = item.title?.nonempty {
            programs.append(EPGProgram(id: "\(item.channel):\(item.start.timeIntervalSince1970)",
                                       channelID: item.channel, title: title,
                                       startDate: item.start, endDate: item.end, synopsis: item.synopsis))
            currentProgram = nil
        }
        if elementName == "channel" { currentChannelID = nil }
        currentElement = ""
        text = ""
    }

    private static func date(_ value: String?) -> Date? {
        guard let value else { return nil }
        let formats = ["yyyyMMddHHmmss Z", "yyyyMMddHHmm Z", "yyyyMMddHHmmss", "yyyyMMddHHmm"]
        for format in formats {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = format
            if let date = formatter.date(from: value) { return date }
        }
        return nil
    }
}

private struct GuideCache: Codable {
    let fetchedAt: Date
    let programs: [EPGProgram]
    let aliases: [String: String]
}

private struct XtreamCategory: Decodable, Sendable {
    let categoryID: String
    let categoryName: String
    enum CodingKeys: String, CodingKey { case categoryID = "category_id", categoryName = "category_name" }
}

private struct XtreamStream: Decodable, Sendable {
    let num: Int?
    let name: String
    let streamID: Int?
    let streamIcon: String?
    let epgChannelID: String?
    let categoryID: String?
    enum CodingKeys: String, CodingKey {
        case num, name
        case streamID = "stream_id"
        case streamIcon = "stream_icon"
        case epgChannelID = "epg_channel_id"
        case categoryID = "category_id"
    }
}

private extension String {
    var nilIfBlank: String? {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
    var nonempty: String? { nilIfBlank }
}
