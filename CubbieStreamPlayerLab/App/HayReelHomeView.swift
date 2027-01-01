import SwiftUI
import OSLog

// HayReel Universal Home: provider-owned shelves, floating chrome, resume-first feed.
// Product behavior: Kyro X Universal Home row plan + Live TV / Sports shelves; original HayReel layout.

private let homeLog = Logger(subsystem: "com.cubbiestream.app", category: "Home")

struct HomeView: View {
    let model: AppViewModel
    let iptv: IPTVService
    @Binding var path: [HomeSelection]
    @Environment(PlaybackCoordinator.self) private var playback
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.locale) private var locale
    @Environment(ProfileSession.self) private var profiles
    @AppStorage(UniversalHomePreferences.key) private var preferencesData = Data()
    @State private var scrolled = false
    @State private var playError: String?
    @State private var rows: [UniversalHomeRow: [UnifiedLibraryItem]] = [:]
    @State private var streaming: [Int: HomeServiceLibrary] = [:]
    @State private var channels: [UniversalHomeRow: [IPTVChannel]] = [:]
    @State private var restoredKey: SnapshotKey?
    @State private var metadataRegion: String?
    @State private var snapshotRevision = 0
    @State private var firstFeedRecorded = false
    @State private var firstMediaRecorded = false
    @State private var homeMountedAt = ContinuousClock.now
    @State private var refreshingHome = false
    @State private var restoredMedia = false
    @State private var audits: [UniversalHomeRow: HomeRowAudit] = [:]
    @State private var loadingRows: Set<UniversalHomeRow> = []
    @State private var contentFailed = false
    @State private var contentLoading = true
    @State private var refreshFailed = false
    @State private var metadataFailed = false
    @State private var metadataLoading = false
    @State private var selectedUnified: UnifiedLibraryItem?
    @State private var selectedService: HomeStreamingService?
    @State private var customizesHome = false
    @State private var managesRooms = false
    private var revision: Int { model.homeActivityRevision }
    private var service: LibraryService { model.libraryService }
    private var runtime: UnifiedLibraryRuntime { model.unifiedLibrary }
    private var preferences: UniversalHomePreferences { .init(data: preferencesData) }

    private struct Scope: Hashable {
        let snapshot: SnapshotKey
        let providers: [UnifiedProviderID]
        let ready: Bool
        let generation: Int
        let revision: Int

        var activity: ActivityScope { .init(snapshot: snapshot, providers: providers, ready: ready, revision: revision) }
    }

    private struct ActivityScope: Hashable {
        let snapshot: SnapshotKey
        let providers: [UnifiedProviderID]
        let ready: Bool
        let revision: Int
    }

    private struct RecentBasis {
        let activity: ActivityScope
        let fresh: [UnifiedLibraryItem]
        let ranked: [UnifiedLibraryItem]
        let unavailable: [UniversalHomeRow: String]
    }

    @State private var recentBasis: RecentBasis?
    @State private var completedRecent: Scope?
    @State private var completedMetadata: MetadataScope?

    private struct SnapshotKey: Hashable {
        let profile: String
        let scope: String
    }

    private var snapshotKey: SnapshotKey {
        return SnapshotKey(profile: profiles.activeProfile?.id.description ?? "fixture",
            scope: UnifiedLibraryRuntime.homeScope(connections: model.signedInConnections, native: model.nativeSilo.session,
                                                   iptvIDs: iptv.providers.map(\.id)))
    }

    private struct MetadataScope: Hashable {
        let content: Scope
        let region: String?
        let enabled: [UniversalHomeRow]
    }

    private var scope: Scope {
        .init(snapshot: snapshotKey, providers: runtime.providers.map(\.id),
              ready: runtime.homeSourcesMatch(connections: model.signedInConnections, native: model.nativeSilo.session,
                                              iptvIDs: iptv.providers.map(\.id)),
              generation: runtime.catalogGeneration, revision: revision)
    }

    private var currentRows: [UniversalHomeRow: [UnifiedLibraryItem]] {
        guard restoredKey == snapshotKey else { return [:] }
        return rows
    }

    private var metadataKey: MetadataScope {
        let relevant: [UniversalHomeRow] = [.streamingServices, .trendingMovies, .trendingShows]
        let roomHidden = model.rooms.effectiveHidden(globalHidden: preferences.hidden)
        return .init(content: scope, region: locale.region?.identifier,
                     enabled: relevant.filter { !roomHidden.contains($0) })
    }

    var body: some View {
        let current = currentRows
        let sports = model.homeSports.rows
        let media = current
        let services = restoredKey == snapshotKey && metadataRegion == metadataKey.region ? streaming : [:]
        let live = currentChannels
        let populated = Set(media.filter { !$0.value.isEmpty }.keys)
            .union(live.filter { !$0.value.isEmpty }.keys)
            .union(sports.filter { !$0.value.isEmpty }.keys)
            .union(services.isEmpty ? [] : [.streamingServices])
        let roomHidden = model.rooms.effectiveHidden(globalHidden: preferences.hidden)
        let visible = model.rooms.visibleRows(preferences: preferences, populated: populated)
        let hasMedia = visible.contains { media[$0]?.isEmpty == false || $0 == .streamingServices }
        let awaitingSources = !scope.ready || restoredKey != snapshotKey || contentLoading
        let requiresMedia = metadataKey.content.providers.contains { !$0.rawValue.hasPrefix("xtream:") }
            || model.nativeSilo.session != nil || !model.signedInConnections.isEmpty
        let initialLoading = !hasMedia && awaitingSources && (requiresMedia || visible.isEmpty)
        let displayed = initialLoading ? [] : visible
        let report = homeReport(displayed, media: media, services: services, sports: sports)
        ZStack(alignment: .top) {
            HayReelColor.background.ignoresSafeArea()
            Group {
                if !displayed.isEmpty {
                    feed(displayed, media: media, services: services, sports: sports)
                } else if initialLoading || runtime.isPreparing || metadataLoading
                            || (liveLoading && (!roomHidden.contains(.recentLive) || !roomHidden.contains(.favoriteLive))) {
                    ScrollView { HayReelPosterRowsSkeleton().padding(.top, Self.runway) }
                        .scrollDisabled(true)
                } else if runtime.preparationError != nil || contentFailed || refreshFailed || metadataFailed
                            || iptv.errorMessage != nil || !unavailableRows.isEmpty {
                    HayReelErrorView(message: "Some Home content couldn’t be loaded.",
                                  onRetry: { Task { await refreshHome() } })
                        .frame(maxHeight: .infinity)
                } else {
                    VStack(spacing: 18) {
                        HayReelEmptyStateView(icon: "play.rectangle.on.rectangle", title: "Nothing to watch yet",
                                           subtitle: "Add media, start watching, or customize the rows shown here.")
                        Button("Refresh library") { Task { await refreshHome() } }
                            .buttonStyle(HayReelSecondaryButtonStyle()).frame(width: 220)
                    }
                    .frame(maxHeight: .infinity)
                }
            }
            header
        }
        .toolbar(.hidden, for: .navigationBar)
        .task(id: snapshotKey) { await restoreHome(snapshotKey) }
        .task(id: HomeTaskKey(scope.activity, restoredKey)) { await loadHome(scope.activity) }
        .task(id: HomeTaskKey(scope, recentBasis?.activity == scope.activity ? restoredKey : nil)) { await loadRecent(scope) }
        .task(id: HomeTaskKey(metadataKey, restoredKey)) { await loadMetadata(metadataKey) }
        .task(id: snapshotRevision) { await persistHome() }
        .task(id: liveKey) { await loadChannels() }
        .onChange(of: report, initial: true) { previous, lines in
            for line in lines where !previous.contains(line) || previous == lines {
                recordHome(line)
            }
            if !displayed.isEmpty && !firstFeedRecorded {
                firstFeedRecorded = true
                recordHomeTiming(.usable)
            }
            if hasMedia && !firstMediaRecorded {
                firstMediaRecorded = true
                recordHomeTiming(.media)
            }
        }
        .sheet(isPresented: $customizesHome) {
            NavigationStack {
                UniversalHomeCustomization()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { customizesHome = false }
                        }
                    }
            }
            .haySheetChrome()
        }
        .sheet(isPresented: $managesRooms) {
            NavigationStack {
                HayReelRoomsHubView(store: model.rooms)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { managesRooms = false }
                        }
                    }
            }
            .haySheetChrome()
        }
        .sheet(item: $selectedService) { service in
            if let region = metadataKey.region?.uppercased(), region.utf8.count == 2,
               region.utf8.allSatisfy({ (65...90).contains($0) }) {
                HomeServiceBrowse(service: service, region: region, items: services[service.id]?.items ?? [],
                                  runtime: runtime, cache: model.homeAvailability)
                    .id(HomeTaskKey(metadataKey.region, snapshotKey))
                    .haySheetChrome()
            }
        }
        .navigationDestination(item: $selectedUnified) { item in
            HayReelUnifiedDetail(item: item, runtime: runtime)
        }
        .alert("Couldn’t start playback", isPresented: Binding(get: { playError != nil },
                                                             set: { if !$0 { playError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(playError ?? "") }
        .navigationDestination(for: HomeSelection.self) { selected in
            switch selected {
            case .library(let item): MediaDetailView(item: item, service: service)
            case .confirmedSeries(let item, let scope):
                MediaDetailView(item: item, service: service, requiredSessionScope: scope)
            case .trending(let title):
                TrendingRouteDestination(title: title, service: service, path: $path)
            case .ranking: EmptyView()
            }
        }
    }

    private static let runway: CGFloat = HayReelMetrics.topBarIconHitSize + HayReelMetrics.smallPadding * 2 + 8

    private struct HomeTaskKey<Key: Hashable>: Hashable {
        let key: Key
        let restored: SnapshotKey?
        init(_ key: Key, _ restored: SnapshotKey?) { self.key = key; self.restored = restored }
    }

    private func recordHomeTiming(_ metric: HomeTiming.Metric) {
        let measurement = model.homeTiming.record(metric, visit: homeMountedAt)
        recordHome("\(measurement.label) ms=\(measurement.milliseconds) restored=\(restoredMedia)")
    }

    private func restoreHome(_ key: SnapshotKey) async {
        guard restoredKey != key else { return }
        let start = ContinuousClock.now
        let value = await runtime.homeSnapshot(profile: key.profile, scope: key.scope)
        guard !Task.isCancelled, key == snapshotKey else { return }
        rows = value?.rows ?? [:]
        metadataRegion = value?.region
        streaming = value?.streaming ?? [:]
        restoredMedia = rows.values.contains { !$0.isEmpty } || !streaming.isEmpty
        contentLoading = true
        contentFailed = false
        recentBasis = nil
        completedRecent = nil
        completedMetadata = nil
        metadataLoading = false
        metadataFailed = false
        audits = audits.filter { $0.key == .favoriteLive || $0.key == .recentLive }
        loadingRows = []
        restoredKey = key
        let elapsed = start.duration(to: .now).components
        recordHome("snapshot hit=\(value != nil) ms=\(elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000) media=\(restoredMedia)")
        if value == nil { await runtime.invalidateHomeSnapshot(profile: key.profile, unlessScope: key.scope) }
    }

    private func persistHome() async {
        guard snapshotRevision > 0, restoredKey == snapshotKey else { return }
        let key = snapshotKey
        let value = UniversalHomeSnapshot(scope: key.scope, rows: rows, streaming: streaming,
                                          region: metadataRegion, savedAt: .now)
        do { try await runtime.saveHomeSnapshot(value, profile: key.profile) }
        catch is CancellationError {}
        catch { recordHome("snapshot-write-failed") }
    }

    private func recordHome(_ line: String) {
        homeLog.info("\(line, privacy: .public)")
        ArtworkDiagnostics.record(.home, line)
    }

    private var liveKey: String {
        "\(iptv.homeActivityRevision)|\(liveLoading)|\(iptv.providers.map(\.id))"
    }

    private var liveLoading: Bool { iptv.isLoading || iptv.isRestoringLiveCache }

    private var currentChannels: [UniversalHomeRow: [IPTVChannel]] {
        let connected = Set(iptv.providers.map(\.id))
        return channels.mapValues { $0.filter { connected.contains($0.providerID) } }
    }

    private func loadChannels() async {
        let key = liveKey
        let favorites = await iptv.liveFavoritesAcrossProviders()
        let recentIDs = iptv.liveRecentIDs
        let connected = Set(iptv.providers.map(\.id))
        let lookup = Dictionary(iptv.channels.lazy.filter { recentIDs.contains($0.id) }.map { ($0.id, $0) },
                                uniquingKeysWith: { first, _ in first })
        guard !Task.isCancelled, key == liveKey else { return }
        let recent = recentIDs.compactMap { lookup[$0] }.filter { connected.contains($0.providerID) && $0.streamURL != nil }
        var seen = Set<String>()
        let favorite = favorites.filter {
            connected.contains($0.providerID) && $0.streamURL != nil && seen.insert($0.id).inserted
        }
        channels = [.recentLive: recent, .favoriteLive: Array(favorite.prefix(40))]
        for (row, count, matches) in [(UniversalHomeRow.recentLive, recentIDs.count, recent.count),
                                      (.favoriteLive, iptv.liveFavoriteIDs.count, favorite.count)] {
            audits[row] = .init(candidates: count, matched: matches,
                failure: iptv.errorMessage != nil ? "iptv-catalog-failed" :
                    (!liveLoading && count > 0 && matches == 0 ? "saved-channels-not-in-connected-catalog" : "none"))
        }
    }

    private func loadHome(_ key: ActivityScope) async {
        guard restoredKey == key.snapshot, key.ready, recentBasis?.activity != key else { return }
        let coreRows = UniversalHomeSignals.activityRows + [.recentMovies, .recentShows]
        contentLoading = true
        loadingRows.formUnion(coreRows)
        let activityKey = HomeActivityReadKey(profile: key.snapshot.profile, sourceScope: key.snapshot.scope,
                                             providers: key.providers, revision: key.revision)
        let result = await runtime.homeActivity(for: activityKey, onPartial: { partial in
            guard restoredKey == key.snapshot, scope.activity == key else { return }
            // Independent native progression can take longer than the other activity reads.
            // Fill blank shelves without replacing scoped snapshot rows or saving partial data.
            for (row, items) in partial.rows() where row != .nextUp && !items.isEmpty && rows[row]?.isEmpty != false {
                rows[row] = items
            }
        })
        let (signals, newest) = (result.signals, result.latest)
        guard !Task.isCancelled, scope.activity == key else { return }
        let missingServers = runtime.homeMissingServerCount(connections: model.signedInConnections)

        // Publish the first coherent set before decoding a large catalog. No provider/layout rows
        // are consumed: only scoped activity and verified added dates.
        for (row, items) in signals.rows() {
            let failure = signals.unavailable[row] ?? (missingServers > 0 ? "provider-session-unavailable" : "none")
            if failure == "none" || rows[row]?.isEmpty != false { rows[row] = items }
            audits[row] = .init(candidates: signals.candidates(for: row).count, matched: items.count, failure: failure)
        }
        let providerRanked = signals.orderedRecent + newest.orderedRecent
        let fresh = signals.recent + providerRanked
        let initialRecent = UniversalHomeSignals.recentRows(fresh, providerRanked: providerRanked)
        for (row, items) in initialRecent where !items.isEmpty && rows[row]?.isEmpty != false { rows[row] = items }
        loadingRows.subtract(UniversalHomeSignals.activityRows)
        contentLoading = false
        contentFailed = signals.unavailable.values.contains { $0.hasSuffix("failed") }
        recentBasis = RecentBasis(activity: key, fresh: fresh, ranked: providerRanked, unavailable: newest.unavailable)
        snapshotRevision &+= 1
    }

    private func loadRecent(_ key: Scope) async {
        guard restoredKey == key.snapshot, completedRecent != key,
              let basis = recentBasis, basis.activity == key.activity else { return }
        let missingServers = runtime.homeMissingServerCount(connections: model.signedInConnections)
        do {
            let catalog = try await runtime.universalHomeCatalog()
            guard !Task.isCancelled, scope == key else { return }
            let all = basis.fresh + catalog
            let (recent, movieCount) = await Task.detached(priority: .utility) {
                (UniversalHomeSignals.recentRows(all, providerRanked: basis.ranked),
                 all.reduce(into: 0) { if $1.kind == .movie { $0 += 1 } })
            }.value
            guard !Task.isCancelled, scope == key else { return }
            for (row, items) in recent {
                let count = row == .recentMovies ? movieCount : all.count - movieCount
                let failure = basis.unavailable[row] ?? (missingServers > 0 ? "provider-session-unavailable" : nil) ??
                    (runtime.preparationError != nil ? "catalog-import-failed" :
                        (count > 0 && items.isEmpty ? "added-date-unavailable" : "none"))
                if !items.isEmpty || (!runtime.isPreparing && failure == "none") { rows[row] = items }
                audits[row] = .init(candidates: count, matched: items.count, failure: failure)
            }
            completedRecent = key
        } catch {
            guard !Task.isCancelled, scope == key else { return }
            contentFailed = true
            for row in [UniversalHomeRow.recentMovies, .recentShows] {
                audits[row] = .init(failure: "catalog-read-failed")
            }
        }
        loadingRows.subtract([.recentMovies, .recentShows])
        snapshotRevision &+= 1
    }

    private func loadMetadata(_ key: MetadataScope) async {
        let metadataRows: [UniversalHomeRow] = [.streamingServices, .trendingMovies, .trendingShows]
        guard restoredKey == key.content.snapshot, key.content.ready, completedMetadata != key else { return }
        loadingRows.subtract(metadataRows)
        metadataLoading = false
        metadataFailed = false
        guard !key.enabled.isEmpty, !key.content.providers.isEmpty else { return }
        if metadataRegion != key.region {
            streaming = [:]
            metadataRegion = key.region
        }
        let client = TMDBTrendingClient()
        recordHome("metadata revision=\(key.content.revision) region=\(ArtworkDiagnostics.safeRegion(key.region)) tmdbConfigured=\(client.isConfigured)")
        guard client.isConfigured else {
            for row in key.enabled { audits[row] = .init(failure: "tmdb-not-configured") }
            metadataFailed = true
            return
        }
        metadataLoading = true
        loadingRows.formUnion(key.enabled)
        defer {
            if !Task.isCancelled, metadataKey == key {
                loadingRows.subtract(metadataRows)
                metadataLoading = false
                if !metadataFailed { completedMetadata = key }
                snapshotRevision &+= 1
            }
        }
        do {
            let catalog = try await runtime.homeMetadataIndex()
            guard !Task.isCancelled, metadataKey == key else { return }
            recordHome("metadata-catalog total=\(catalog.count) eligible=\(catalog.eligibleCount) uniqueIDs=\(catalog.uniqueIDCount)")
            for (source, counts) in catalog.countsBySource.sorted(by: { $0.key < $1.key }) {
                recordHome("metadata-source provider=\(source) total=\(counts.total) tmdb=\(counts.tmdb) imdb=\(counts.imdb)")
            }
            var matchedTrending: [UnifiedLibraryItem] = []
            var trendingCandidates: [TrendingTitle] = []
            for (row, kind) in [(UniversalHomeRow.trendingMovies, TrendingKind.movie), (.trendingShows, .tv)]
                where key.enabled.contains(row) {
                do {
                    let titles = try await model.homeAvailability.candidates(client: client, kind: kind)
                    guard !Task.isCancelled, metadataKey == key else { return }
                    let ranked = catalog.matches(titles)
                    matchedTrending += ranked
                    trendingCandidates += titles
                    if !ranked.isEmpty || (!runtime.isPreparing && catalog.count > 0) {
                        rows[row] = UniversalHomeSignals.shelf(ranked)
                    }
                    audits[row] = .init(candidates: titles.count, matched: Set(ranked.map(Self.metadataID)).count,
                        failure: "none")
                } catch {
                    guard !Task.isCancelled, metadataKey == key else { return }
                    metadataFailed = true
                    audits[row] = .init(failure: Self.metadataFailure(error))
                }
                loadingRows.remove(row)
            }
            snapshotRevision &+= 1
            if key.enabled.contains(.streamingServices) {
                guard let region = key.region?.uppercased(), region.utf8.count == 2,
                      region.utf8.allSatisfy({ (65...90).contains($0) }) else {
                    audits[.streamingServices] = .init(failure: "region-unavailable")
                    metadataFailed = true
                    return
                }
                var regional: [TrendingTitle] = []
                var regionalError: Error?
                for kind in [TrendingKind.movie, .tv] {
                    do { regional += try await model.homeAvailability.candidates(client: client, kind: kind, region: region) }
                    catch { regionalError = error }
                    guard !Task.isCancelled, metadataKey == key else { return }
                }
                if regionalError != nil { metadataFailed = true }
                let prioritized = catalog.matches(regional, corroborating: trendingCandidates) + matchedTrending + catalog.recentVerified
                await loadStreaming(prioritized, region: region, client: client, key: key, regionalError: regionalError)
            }
        } catch {
            guard !Task.isCancelled, metadataKey == key else { return }
            metadataFailed = true
            for row in key.enabled { audits[row] = .init(failure: "catalog-read-failed") }
        }
    }

    private static func metadataID(_ item: UnifiedLibraryItem) -> String {
        "\(item.kind == .movie ? "movie" : "tv"):\(item.externalIDs.tmdb.flatMap(Int.init) ?? 0)"
    }

    private static func metadataFailure(_ error: Error) -> String {
        switch error as? TMDBError {
        case .notConfigured: "tmdb-not-configured"
        case .unauthorized: "tmdb-unauthorized"
        case .rateLimited: "tmdb-rate-limited"
        case .network: "tmdb-network"
        default: "tmdb-response-failed"
        }
    }

    private func loadStreaming(_ items: [UnifiedLibraryItem], region: String,
                               client: TMDBTrendingClient, key: MetadataScope, regionalError: Error?) async {
        let grouped = Dictionary(grouping: items, by: Self.metadataID)
        let ordered = HomeMetadataIndex.streamingVerificationOrder(items)
        var libraries: [Int: HomeServiceLibrary] = [:]
        var audit = HomeRowAudit(candidates: ordered.count, matched: 0,
                                 failure: regionalError.map(Self.metadataFailure) ?? "none")
        defer {
            model.homeAvailability.persistServiceResults()
            if !Task.isCancelled, metadataKey == key {
                if audit.failure == "none" && (!ordered.isEmpty || !runtime.isPreparing) { streaming = libraries }
                audits[.streamingServices] = audit
            }
        }
        for (offset, item) in ordered.enumerated() {
            guard !Task.isCancelled, metadataKey == key, let id = item.externalIDs.tmdb.flatMap(Int.init) else { return }
            do {
                let kind: TrendingKind = item.kind == .movie ? .movie : .tv
                let matches = try await model.homeAvailability.services(client: client, kind: kind, id: id, region: region)
                guard !Task.isCancelled, metadataKey == key else { return }
                if !matches.isEmpty { audit.matched += 1 }
                let copies = grouped[Self.metadataID(item)] ?? []
                for service in matches {
                    var bucket = libraries[service.id, default: HomeServiceLibrary(service: service)]
                    var ids = Set(bucket.items.map(\.id))
                    bucket.items += copies.filter { ids.insert($0.id).inserted }.prefix(max(0, 120 - bucket.items.count))
                    libraries[service.id] = bucket
                }
                if offset % 24 == 23 || (streaming.isEmpty && !libraries.isEmpty) {
                    // Keep already restored buckets until the refresh is authoritative.
                    streaming.merge(libraries) { old, new in
                        old.items.count > new.items.count ? old : new
                    }
                    audits[.streamingServices] = audit
                    snapshotRevision &+= 1
                }
                if HomeStreamingService.order.allSatisfy({ libraries[$0]?.items.count ?? 0 >= 120 }) { break }
            } catch {
                guard !Task.isCancelled, metadataKey == key else { return }
                audit.failure = Self.metadataFailure(error)
                metadataFailed = true
                if (error as? TMDBError) != .badResponse { break }
            }
        }
        if audit.failure != "none" {
            streaming.merge(libraries) { old, new in old.items.count > new.items.count ? old : new }
        }
    }

    private func homeReport(_ visible: [UniversalHomeRow], media: [UniversalHomeRow: [UnifiedLibraryItem]],
                            services: [Int: HomeServiceLibrary],
                            sports: [UniversalHomeRow: [UniversalHomeSportsSnapshot.Entry]]) -> [String] {
        UniversalHomeRow.allCases.map { row in
            let count = media[row]?.count ?? currentChannels[row]?.count ?? sports[row]?.count ??
                (row == .streamingServices ? services.count : 0)
            let audit = audits[row] ?? HomeRowAudit(candidates: count, matched: count,
                failure: sports[row]?.isEmpty == true ? "sports-hub-data-unavailable" : "none")
            let roomHidden = model.rooms.effectiveHidden(globalHidden: preferences.hidden)
            let enabled = !roomHidden.contains(row)
            let live = row == .recentLive || row == .favoriteLive
            let loading = enabled && (live ? liveLoading :
                (sports[row] == nil && (!scope.ready || restoredKey != snapshotKey || loadingRows.contains(row))))
            return "row=\(row.rawValue) enabled=\(enabled) loading=\(loading) candidates=\(audit.candidates) matched=\(audit.matched) displayed=\(visible.contains(row) ? count : 0) reason=\(audit.failure)"
        }
    }


    private func cards(_ items: [UnifiedLibraryItem]) -> [MediaItem] {
        items.map { source in
            runtime.seededMediaItem(source) ?? runtime.mediaItem(source)
        }
    }

    private func artworkKey(_ item: UnifiedLibraryItem) -> String {
        let source = runtime.displayAvailability(for: item)
        return runtime.artworkSourceKey(for: source)
    }

    private func feed(_ visible: [UniversalHomeRow], media: [UniversalHomeRow: [UnifiedLibraryItem]],
                      services: [Int: HomeServiceLibrary], sports: [UniversalHomeRow: [UniversalHomeSportsSnapshot.Entry]]) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: HomeFeedMetrics.sectionSpacing) {
                Color.clear.frame(height: Self.runway - HomeFeedMetrics.sectionSpacing)
                ForEach(visible) { row in
                    if let items = media[row], !items.isEmpty {
                        mediaShelf(row, items: items)
                    } else if row == .streamingServices {
                        UniversalHomeRail(title: row.title) {
                            ForEach(HomeStreamingService.order.compactMap { services[$0]?.service }) { service in
                                Button { selectedService = service } label: { HomeServiceLogo(service: service) }
                                    .buttonStyle(.plain)
                            }
                        }
                    } else if let items = currentChannels[row], !items.isEmpty {
                        UniversalHomeRail(title: row.title) {
                            ForEach(items) { channel in
                                Build111LiveTVContinueCard(card: .init(channel: channel),
                                    epg: .init { iptv.currentProgram(for: $0, at: $1) }) { playLive(channel) }
                            }
                        }
                    } else if let entries = sports[row], !entries.isEmpty {
                        UniversalHomeRail(title: row.title) {
                            ForEach(entries) { entry in
                                Button { model.openSports(gameID: entry.id) } label: {
                                    homeSportsCard(entry)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(entry.isLive
                                    ? "\(entry.title), live"
                                    : "\(entry.title), \(entry.subtitle)")
                            }
                        }
                    }
                }
                if !unavailableRows.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Some Home sections are unavailable").font(.subheadline.weight(.semibold))
                        Text(unavailableRows.map(\.title).joined(separator: ", "))
                            .font(.footnote).foregroundStyle(.secondary)
                        Button("Retry") {
                            model.homeActivityRevision &+= 1
                            Task { await model.sports.loadHomeFeed() }
                        }.font(.footnote)
                    }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.bottom, HomeFeedMetrics.bottomRunway)
            .kyroBottomClearance(base: 0)
        }
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 6 } action: { _, value in
            withAnimation(.easeOut(duration: HayReelMetrics.normalDuration)) { scrolled = value }
        }
        .refreshable { await refreshHome() }
    }

    private var unavailableRows: [UniversalHomeRow] {
        let roomHidden = model.rooms.effectiveHidden(globalHidden: preferences.hidden)
        return preferences.orderedRows.filter { row in
            if model.sports.homeUnavailable,
               [.sportsToday, .myTeams, .myLeagues, .upcomingSports].contains(row),
               !roomHidden.contains(row) { return true }
            guard !roomHidden.contains(row), !loadingRows.contains(row),
                  let reason = audits[row]?.failure else { return false }
            return reason != "none" && reason != "saved-channels-not-in-connected-catalog"
        }
    }

    private func homeSportsCard(_ entry: UniversalHomeSportsSnapshot.Entry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(entry.subtitle)
                    .font(.hayCaption)
                    .foregroundStyle(HayReelColor.secondaryText)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if entry.isLive {
                    Text("LIVE")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.red))
                }
            }
            Text(entry.title)
                .font(.hayHeadline)
                .foregroundStyle(HayReelColor.onSurface)
                .lineLimit(2)
            if entry.awayScore != nil || entry.homeScore != nil {
                HStack {
                    Text(entry.awayScore ?? "—")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                    Text("–")
                        .foregroundStyle(HayReelColor.secondaryText)
                    Text(entry.homeScore ?? "—")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                    if let status = entry.status, entry.isLive {
                        Spacer(minLength: 6)
                        Text(status)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.red.opacity(0.9))
                            .lineLimit(1)
                    }
                }
                .foregroundStyle(HayReelColor.onSurface)
            }
        }
        .padding(14)
        .frame(width: HomeFeedMetrics.stillWidth, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: HomeFeedMetrics.stillRadius, style: .continuous)
                .fill(HayReelColor.surfaceElevated)
        )
        .overlay(
            RoundedRectangle(cornerRadius: HomeFeedMetrics.stillRadius, style: .continuous)
                .stroke(entry.isLive ? Color.red.opacity(0.45) : HayReelColor.outline, lineWidth: 1)
        )
    }

    private func mediaShelf(_ row: UniversalHomeRow, items: [UnifiedLibraryItem]) -> some View {
        let sources = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let stills = row == .continueWatching || row == .nextUp
        let snapshotNativeProvider = model.nativeSilo.session.map(nativeSiloProviderID)
        return HayReelFeedRow(title: row.title, icon: row == .continueWatching ? "play.circle.fill" : nil,
                           items: cards(items), usesStills: stills, loader: .library(service),
                           loaderForItem: { card in
                               sources[card.id].map {
                                   .home(runtime, item: $0, snapshotNativeProvider: snapshotNativeProvider)
                               } ?? .library(service)
                           }, showsProgress: row == .continueWatching,
                           itemTaskID: { card in sources[card.id].map(artworkKey) },
                           resolveItemArtwork: { card in
                               guard let item = sources[card.id] else { return nil }
                               return await runtime.displayMediaItem(item)
                           },
                           onSelect: { selectedUnified = sources[$0.id] },
                           onPlay: stills ? { card in
                               guard let item = sources[card.id] else { return }
                               Task { await play(item) }
                           } : nil)
    }

    private func refreshHome() async {
        guard !refreshingHome else { return }
        refreshingHome = true
        defer { refreshingHome = false }
        let start = ProcessInfo.processInfo.systemUptime
        recordHome("retry-start revision=\(revision)")
        refreshFailed = !(await runtime.refreshAll())
        model.homeActivityRevision &+= 1
        recordHome("retry-catalog revision=\(revision) success=\(!refreshFailed) ms=\(ArtworkDiagnostics.milliseconds(since: start))")
    }

    private func playLive(_ channel: IPTVChannel) {
        iptv.markWatched(channel)
        let context = iptv.channels.filter { $0.providerID == channel.providerID }
        playback.startLive(channel: channel, channels: context, inline: false, autoFailover: true)
    }


    /// Wordmark + utility chips; frosted bar appears after the feed scrolls under the chrome.
    private var header: some View {
        HStack(alignment: .center, spacing: 6) {
            KyroWordmark(height: 26)
                .frame(height: HayReelMetrics.topBarIconHitSize)
            Spacer(minLength: 8)
            roomMenuChip
            headerChip(systemName: "slider.horizontal.3", label: "Customize Home") {
                customizesHome = true
            }
            headerChip(systemName: "magnifyingglass",
                       label: "Discover movies and TV shows",
                       hint: "Opens Discover to search and browse trending titles") {
                model.selectedTab = .discover
            }
            headerChip(systemName: "gearshape",
                       label: "Settings",
                       hint: "Opens appearance and app settings") {
                model.selectedTab = .settings
            }
        }
        .foregroundStyle(HayReelColor.onSurface)
        .padding(.horizontal, HayReelMetrics.padding - 4)
        .padding(.top, HayReelMetrics.smallPadding)
        .padding(.bottom, HayReelMetrics.smallPadding)
        .background {
            ZStack {
                LinearGradient(colors: [HayReelColor.background.opacity(0.92), .clear],
                               startPoint: .top, endPoint: .bottom)
                Rectangle().fill(.ultraThinMaterial).opacity(scrolled ? 1 : 0)
            }
            .ignoresSafeArea(edges: .top)
        }
    }

    private var roomMenuChip: some View {
        Menu {
            ForEach(model.rooms.rooms) { room in
                Button {
                    model.rooms.select(room.id)
                } label: {
                    if model.rooms.activeRoom?.id == room.id {
                        Label(room.name, systemImage: "checkmark")
                    } else {
                        Label(room.name, systemImage: room.systemImage)
                    }
                }
            }
            Divider()
            Button("Manage Rooms…") { managesRooms = true }
        } label: {
            Image(systemName: model.rooms.activeRoom?.systemImage ?? "sofa.fill")
                .font(.system(size: 17, weight: .semibold))
                .frame(width: HayReelMetrics.topBarIconHitSize, height: HayReelMetrics.topBarIconHitSize)
                .background(Circle().fill(HayReelColor.chromeRestingFill))
                .overlay(Circle().stroke(HayReelColor.chromeRestingBorder, lineWidth: 1))
                .contentShape(Circle())
        }
        .accessibilityLabel("Room \(model.rooms.activeRoom?.name ?? "Home")")
        .accessibilityHint("Switch Home room layout")
    }

    private func headerChip(systemName: String, label: String, hint: String = "",
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: HayReelMetrics.topBarIconHitSize, height: HayReelMetrics.topBarIconHitSize)
                .background(Circle().fill(HayReelColor.chromeRestingFill))
                .overlay(Circle().stroke(HayReelColor.chromeRestingBorder, lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityHint(hint)
    }

    private func play(_ item: UnifiedLibraryItem) async {
        guard let availability = runtime.displayAvailability(for: item) else { return }
        let media = runtime.mediaItem(item, availability: availability)
        do {
            // Same loader as the Home cards, so restored snapshot artwork resolves too.
            let source = try await playback.prepareSource(
                for: media, artwork: runtime.seededMediaItem(item, availability: availability),
                loader: .home(runtime, item: item,
                              snapshotNativeProvider: model.nativeSilo.session.map(nativeSiloProviderID)),
                resolveArtwork: { await runtime.displayMediaItem(item, availability: availability) }) {
                try await runtime.playbackSource(for: availability)
            }
            playback.start(source: source, itemID: media.id, title: media.title, item: media) {
                playError = $0
            }
        } catch { playError = error.localizedDescription }
    }
}
