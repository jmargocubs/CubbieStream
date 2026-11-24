import SwiftUI
import AVKit
import UIKit
import Observation
import OSLog

// Adapted from Silo (AGPL-3.0-or-later), Copyright (C) 2026 Silo Media L.L.C. and contributors.
// Only `HomeView` in this file contains donor-derived code (jmargocubs/Kyro @ ae62d49,
// iosApp/iosApp/Screens/Home/HomeView.swift and Feed/HomeFeedRow.swift; modified 2026-11-23).
// The player views (FullScreenPlaybackView, PlayerScrubberView, UpNextOverlay, PlaybackSettingsPanel)
// are Kyro X's own. See docs/silo-agpl-compliance.md.

private let movieAutoplayLog = Logger(subsystem: "com.cubbiestream.app", category: "MovieAutoplay")
private let homeLog = Logger(subsystem: "com.cubbiestream.app", category: "Home")

struct CubbieStreamRootView: View {
    @Bindable var model: AppViewModel
    /// The first-run "add a media source" prompt is offered once, never forced.
    @AppStorage("kyrox.onboarding.sourcePrompted") private var sourcePrompted = false
    @State private var playback = PlaybackCoordinator()
    @State private var iptv = IPTVService()
    @State private var miniPlayerCenter: CGPoint?
    @State private var startupFinished = false
    @State private var homePath: [HomeSelection] = []
    @State private var discoverPath: [HomeSelection] = []
    @State private var moviesMode = MoviesMode.initial
    @State private var moviesRootVisible = false
    @State private var moviesCanMinimize = false
    @State private var showsMode = MoviesMode.initial
    @State private var showsRootVisible = false
    @State private var showsCanMinimize = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var hasHomeContent: Bool {
        let service = model.libraryService
        return !service.featuredItems.isEmpty || !service.discoveryRows.isEmpty ||
               !service.movies.isEmpty || !service.shows.isEmpty
    }

    private var showsStartup: Bool {
        model.selectedTab != .home && model.libraryService.isAuthenticated && !startupFinished && !hasHomeContent
    }

    private var unifiedSourcesKey: String {
        let sources = UnifiedLibraryRuntime.homeScope(connections: model.signedInConnections,
            native: nil, iptvIDs: iptv.providers.filter { $0.kind == .xtream }.map(\.id))
        return "\(sources)|\(model.serviceGeneration)"
    }

    var body: some View {
        Group {
        TabView(selection: $model.selectedTab) {
            ForEach(AppTab.allCases) { tab in
                Group {
                    if tab.needsMediaServer && !model.libraryService.isAuthenticated {
                        NavigationStack { SourceRequiredView(model: model, tab: tab) }
                    } else if tab == .home {
                        NavigationStack(path: $homePath) {
                            HomeView(model: model, iptv: iptv, path: $homePath)
                                .navigationTitle(tab.rawValue).toolbarTitleDisplayMode(.large)
                        }
                    } else if tab == .discover {
                        NavigationStack(path: $discoverPath) {
                            DiscoverView(model: model, path: $discoverPath)
                        }
                    } else {
                        NavigationStack { destination(for: tab).navigationTitle(tab.rawValue).toolbarTitleDisplayMode(.large) }
                    }
                }
                    .tabItem { Label(tab.rawValue, systemImage: tab.icon) }.tag(tab)
            }
        }
        .collapsibleTabDock(
            isPresented: (model.selectedTab == .movies && moviesRootVisible)
                || (model.selectedTab == .shows && showsRootVisible),
            canMinimize: model.selectedTab == .shows ? showsCanMinimize : moviesCanMinimize
        ) {
            if model.selectedTab == .shows {
                MoviesModeSelector(mode: $showsMode, usesAccessoryGlass: true, libraryTitle: AppTab.shows.rawValue)
            } else {
                MoviesModeSelector(mode: $moviesMode, usesAccessoryGlass: true)
            }
        }
        .toolbarBackground(AppPalette.background, for: .tabBar)
        .overlay {
            if playback.mountsVideo(.mini), let session = playback.session {
                GeometryReader { geo in
                    let frame = MiniPlayerLayout.frame(
                        container: geo.size, topSafeArea: geo.safeAreaInsets.top,
                        bottomSafeArea: geo.safeAreaInsets.bottom,
                        leadingSafeArea: geo.safeAreaInsets.leading,
                        trailingSafeArea: geo.safeAreaInsets.trailing,
                        center: miniPlayerCenter)
                    MiniPlayerView(model: session, playback: playback, center: $miniPlayerCenter,
                                   container: geo.size, topSafeArea: geo.safeAreaInsets.top,
                                   bottomSafeArea: geo.safeAreaInsets.bottom,
                                   leadingSafeArea: geo.safeAreaInsets.leading,
                                   trailingSafeArea: geo.safeAreaInsets.trailing)
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY)
                }
                .ignoresSafeArea()
            }
            if playback.mountsVideo(.pictureInPictureHost), let session = playback.session {
                session.engine?.surface
                    .frame(width: 2, height: 2)
                    .opacity(0.01)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            if let preparingItem = playback.preparingItem {
                CinematicLoadingOverlay(style: .splash, item: preparingItem)
                    .ignoresSafeArea()
                    .zIndex(2)
                    .accessibilityLabel("Preparing \(preparingItem.title) for playback")
            }
        }
        }
        .sheet(isPresented: $model.isPresentingSourcePicker) { ProviderSelectionView(model: model) }
        .onChange(of: model.serviceGeneration) { _, _ in
            playback.close()
            homePath = []
            discoverPath = []
        }
        .environment(playback)
        .fullScreenCover(isPresented: Binding(
            get: { playback.presentation == .fullscreen },
            set: { if !$0 { playback.dismissFullscreen() } }
        )) {
            if let session = playback.session {
                // `FullScreenPlaybackView` keeps its session in @State, which SwiftUI
                // preserves across re-inits. A new episode is a new session, so the
                // view must take a new identity or it keeps the stopped engine's surface.
                FullScreenPlaybackView(model: session, playback: playback, service: model.libraryService)
                    .id(ObjectIdentifier(session))
            }
        }
        .onChange(of: model.libraryService.isAuthenticated) { _, authenticated in
            if !authenticated && !playback.isLive { playback.close() }
        }
        .onChange(of: playback.session == nil) { wasIdle, idle in
            if !wasIdle && idle { model.homeActivityRevision &+= 1 }
        }
        .onChange(of: model.libraryService.artworkScope) { old, new in
#if DEBUG || ARTWORK_DIAGNOSTICS
            ArtworkDiagnostics.recordFlash("scope-changed from=\(ArtworkDiagnostics.token(old)) to=\(ArtworkDiagnostics.token(new))")
#endif
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .inactive { playback.prepareForAutomaticPictureInPicture() }
            if phase == .background { playback.checkpointProgress() }
#if DEBUG || ARTWORK_DIAGNOSTICS
            ArtworkDiagnostics.recordFlash("scene phase=\(String(describing: phase)) \(ArtworkCacheMonitor.summary())")
#endif
        }
        .task(id: model.serviceGeneration) {
            await model.libraryService.restoreSavedSessionIfNeeded()
        }
        .task(id: model.selectedTab) {
            if model.selectedTab == .home { await model.sports.loadHomeFeed() }
        }
        .task(id: unifiedSourcesKey) {
            await model.unifiedLibrary.prepare(iptv: iptv)
            startupFinished = true
            if !model.hasConnections && model.nativeSilo.session == nil && !sourcePrompted {
                sourcePrompted = true
                model.isPresentingSourcePicker = true
            }
        }
        .task { try? await model.restoreNativeSilo() }
        .overlay {
            if showsStartup {
                KyroStartupView()
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        .animation(reduceMotion ? nil : KyroTheme.Motion.reveal, value: showsStartup)
        .tint(KyroTheme.highlight)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder private func destination(for tab: AppTab) -> some View {
        switch tab {
        case .home: HomeView(model: model, iptv: iptv, path: $homePath)
        case .movies: MoviesTabView(runtime: model.unifiedLibrary,
                                    onAddSource: { model.isPresentingSourcePicker = true },
                                    mode: $moviesMode,
                                    onDockVisibility: { moviesRootVisible = $0 },
                                    onScrollRange: { moviesCanMinimize = $0.permitsMinimizing(previous: moviesCanMinimize) })
        case .shows: MoviesTabView(runtime: model.unifiedLibrary,
                                    onAddSource: { model.isPresentingSourcePicker = true },
                                    mode: $showsMode,
                                    onDockVisibility: { showsRootVisible = $0 },
                                    onScrollRange: { showsCanMinimize = $0.permitsMinimizing(previous: showsCanMinimize) },
                                    isTelevision: true)
        case .live: LiveTVView(service: iptv)
        case .sports: SportsHubView(service: iptv, store: model.sports)
        case .discover: DiscoverView(model: model, path: $discoverPath)
        case .settings: SettingsView(model: model, iptv: iptv)
        }
    }
}

// Home adapted from Silo (AGPL-3.0-or-later), Copyright (C) 2026 Silo Media L.L.C. and contributors.
// Donor: jmargocubs/Kyro @ ae62d49 iosApp/iosApp/Screens/Home/HomeView.swift (floating header over a
// clear runway, resume-first LazyVStack feed, PosterRowsSkeleton / ErrorView / EmptyStateView states,
// pull to refresh) and Feed/HomeFeedRow.swift. Modified for Kyro X: rows come from Kyro X's
// provider-neutral discovery rows; Kyro X wordmark; Silo router, profile menu and requests omitted.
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
        return .init(content: scope, region: locale.region?.identifier,
                     enabled: relevant.filter { !preferences.hidden.contains($0) })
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
        let visible = preferences.visibleRows(populated: populated)
        let hasMedia = visible.contains { media[$0]?.isEmpty == false || $0 == .streamingServices }
        let awaitingSources = !scope.ready || restoredKey != snapshotKey || contentLoading
        let requiresMedia = metadataKey.content.providers.contains { !$0.rawValue.hasPrefix("xtream:") }
            || model.nativeSilo.session != nil || !model.signedInConnections.isEmpty
        let initialLoading = !hasMedia && awaitingSources && (requiresMedia || visible.isEmpty)
        let displayed = initialLoading ? [] : visible
        let report = homeReport(displayed, media: media, services: services, sports: sports)
        ZStack(alignment: .top) {
            SiloColor.background.ignoresSafeArea()
            Group {
                if !displayed.isEmpty {
                    feed(displayed, media: media, services: services, sports: sports)
                } else if initialLoading || runtime.isPreparing || metadataLoading
                            || (liveLoading && (!preferences.hidden.contains(.recentLive) || !preferences.hidden.contains(.favoriteLive))) {
                    ScrollView { SiloPosterRowsSkeleton().padding(.top, Self.runway) }
                        .scrollDisabled(true)
                } else if runtime.preparationError != nil || contentFailed || refreshFailed || metadataFailed
                            || iptv.errorMessage != nil || !unavailableRows.isEmpty {
                    SiloErrorView(message: "Some Home content couldn’t be loaded.",
                                  onRetry: { Task { await refreshHome() } })
                        .frame(maxHeight: .infinity)
                } else {
                    VStack(spacing: 18) {
                        SiloEmptyStateView(icon: "play.rectangle.on.rectangle", title: "Nothing to watch yet",
                                           subtitle: "Add media, start watching, or customize the rows shown here.")
                        Button("Refresh library") { Task { await refreshHome() } }
                            .buttonStyle(SiloSecondaryButtonStyle()).frame(width: 220)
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
        }
        .sheet(item: $selectedService) { service in
            if let region = metadataKey.region?.uppercased(), region.utf8.count == 2,
               region.utf8.allSatisfy({ (65...90).contains($0) }) {
                HomeServiceBrowse(service: service, region: region, items: services[service.id]?.items ?? [],
                                  runtime: runtime, cache: model.homeAvailability)
                    .id(HomeTaskKey(metadataKey.region, snapshotKey))
            }
        }
        .sheet(item: $selectedUnified) { item in
            UnifiedMediaDetailView(item: item, runtime: runtime)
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

    private static let runway: CGFloat = SiloMetrics.topBarIconHitSize + SiloMetrics.smallPadding * 2 + 8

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
            let enabled = !preferences.hidden.contains(row)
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
                                Button { model.selectedTab = .sports } label: { VStack(alignment: .leading) {
                                    Text(entry.title).font(.headline)
                                    Text(entry.subtitle).font(.subheadline).foregroundStyle(.secondary)
                                }
                                .padding(16).frame(width: HomeFeedMetrics.stillWidth, alignment: .leading)
                                .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: HomeFeedMetrics.stillRadius))
                                }.buttonStyle(.plain)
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
            withAnimation(.easeOut(duration: SiloMetrics.normalDuration)) { scrolled = value }
        }
        .refreshable { await refreshHome() }
    }

    private var unavailableRows: [UniversalHomeRow] {
        preferences.orderedRows.filter { row in
            if model.sports.homeUnavailable,
               [.sportsToday, .myTeams, .myLeagues, .upcomingSports].contains(row),
               !preferences.hidden.contains(row) { return true }
            guard !preferences.hidden.contains(row), !loadingRows.contains(row),
                  let reason = audits[row]?.failure else { return false }
            return reason != "none" && reason != "saved-channels-not-in-connected-catalog"
        }
    }

    private func mediaShelf(_ row: UniversalHomeRow, items: [UnifiedLibraryItem]) -> some View {
        let sources = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let stills = row == .continueWatching || row == .nextUp
        let snapshotNativeProvider = model.nativeSilo.session.map(nativeSiloProviderID)
        return SiloFeedRow(title: row.title, icon: row == .continueWatching ? "play.circle.fill" : nil,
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
        playback.startLive(channel: channel, channels: context, inline: false)
    }


    /// Wordmark pinned with the utilities; a glass strip appears once rows scroll underneath.
    private var header: some View {
        HStack(alignment: .center, spacing: SiloMetrics.topBarIconSpacing) {
            KyroWordmark(height: 26)
                .frame(height: SiloMetrics.topBarIconHitSize)
            Spacer(minLength: 8)
            Button { customizesHome = true } label: {
                Image(systemName: "slider.horizontal.3").font(.system(size: 19, weight: .semibold))
                    .frame(width: SiloMetrics.topBarIconHitSize, height: SiloMetrics.topBarIconHitSize)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Customize Home")
            Button { model.selectedTab = .discover } label: {
                Image(systemName: "magnifyingglass").font(.system(size: 19, weight: .semibold))
                    .frame(width: SiloMetrics.topBarIconHitSize, height: SiloMetrics.topBarIconHitSize)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Discover movies and TV shows")
            .accessibilityHint("Opens Discover to search and browse trending titles")
            Button { model.selectedTab = .settings } label: {
                Image(systemName: "gearshape").font(.system(size: 19, weight: .semibold))
                    .frame(width: SiloMetrics.topBarIconHitSize, height: SiloMetrics.topBarIconHitSize)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Settings")
            .accessibilityHint("Opens appearance and app settings")
        }
        .foregroundStyle(SiloColor.onSurface)
        .padding(.horizontal, SiloMetrics.padding - 6)
        .padding(.top, SiloMetrics.smallPadding)
        .padding(.bottom, SiloMetrics.smallPadding)
        .background {
            ZStack {
                LinearGradient(colors: [.black.opacity(0.7), .clear], startPoint: .top, endPoint: .bottom)
                Rectangle().fill(.ultraThinMaterial).opacity(scrolled ? 1 : 0)
            }
            .ignoresSafeArea(edges: .top)
        }
    }

    private func play(_ item: UnifiedLibraryItem) async {
        guard let availability = runtime.displayAvailability(for: item) else { return }
        let media = runtime.mediaItem(item, availability: availability)
        do {
            let source = try await playback.prepareSource(for: media) {
                try await runtime.playbackSource(for: availability)
            }
            playback.start(source: source, itemID: media.id, title: media.title, item: media) {
                playError = $0
            }
        } catch { playError = error.localizedDescription }
    }
}

/// TMDB details pushed onto a stack. A series confirmed on this session while the details are on
/// top is replaced by its library screen, only when the details were opened from a stack's root
/// or a ranked list (see `HomeNavigation.canPushConfirmedSeries`).
struct TrendingRouteDestination: View {
    let title: TrendingTitle
    let service: LibraryService
    @Binding var path: [HomeSelection]

    var body: some View {
        TrendingDetailView(title: title, service: service) { item in
            guard HomeNavigation.canPushConfirmedSeries(for: title, on: path), item.kind == .series,
                  let confirmed = service.knownTrendingAvailability(for: title),
                  let destination = HomeNavigation.confirmedSeries(for: title, availability: confirmed,
                                                                   currentScope: service.artworkScope) else { return }
            ArtworkPrefetch.warmHero(for: item, service: service)
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { path.append(destination) }
        }
    }
}

/// Movies / TV Shows "Library" tab. Provider-neutral browsing lives in `LibraryBrowseScreen`;
/// this wrapper only binds it to the signed-in `LibraryService` and opens library detail.
struct MediaGridView: View {
    let title: String
    let kind: MediaKind
    let service: LibraryService
    var pageControls: AnyView? = nil

    var body: some View {
        LibraryBrowseScreen(title: title, kind: kind, source: service,
                            emptyIcon: kind == .movie ? "film" : "tv", pageControls: pageControls,
                            onRefresh: { await service.refreshLibraries() }) { item, index in
            NavigationLink(value: HomeSelection.library(item)) {
                SiloGridPosterCard(item: item, loader: .library(service))
            }
            .buttonStyle(.plain)
            .onAppear {
                ArtworkPrefetch.prefetch(items: service.loadedItems(for: kind), around: index,
                                         service: service, wide: false, targetPixelWidth: 480)
            }
        }
    }
}

/// TMDB discovery: search plus the weekly trending lists. Titles here may be outside the library;
/// each one's details check availability on demand once opened. Nothing here warms whole shelves.
struct DiscoverView: View {
    let model: AppViewModel
    @Binding var path: [HomeSelection]
    @State private var trending = TrendingModel()
    @State private var query = ""
    @State private var filter: TMDBSearchFilter = .all
    @State private var results: [TrendingTitle] = []
    @State private var availability: [String: TrendingAvailability] = [:]
    @State private var isSearching = false
    @State private var searchError: String?
    @State private var isOffline = false
    @State private var recentSearches = SearchRecents.load()
    @Environment(PlaybackCoordinator.self) private var playback
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("kyro.search.recent") private var recentSearchData = ""
    private let client = TMDBTrendingClient()

    private var normalizedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var searchKey: String { "\(filter.rawValue)|\(normalizedQuery)" }
    /// With no query, Discover's body is the trending lists instead of search results.
    private var showsTrending: Bool {
        normalizedQuery.isEmpty && !(trending.movies.isEmpty && trending.shows.isEmpty)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                searchControls.padding(.horizontal, 20)
                if showsTrending {
                    VStack(alignment: .leading, spacing: 38) {
                        TopTenRow(kind: .movie, titles: trending.movies, onSelect: select)
                        TopTenRow(kind: .tv, titles: trending.shows, onSelect: select)
                    }
                    .padding(.top, 8)
                } else {
                    searchResults.padding(.horizontal, 20)
                }
            }.padding(.top, 12).padding(.bottom, 30)
        }
        .background(AppPalette.background)
        .scrollIndicators(.hidden)
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(for: HomeSelection.self) { selected in
            let service = model.libraryService
            switch selected {
            case .library(let item): MediaDetailView(item: item, service: service)
            case .confirmedSeries(let item, let scope):
                MediaDetailView(item: item, service: service, requiredSessionScope: scope)
            case .trending(let title):
                TrendingRouteDestination(title: title, service: service, path: $path)
            case .ranking(let kind):
                // The lists Discover already holds; opening the ranking never refetches them.
                RankedTitleListView(heading: kind.heading,
                                    titles: kind == .movie ? trending.movies : trending.shows,
                                    isLoading: trending.phase == .loading || trending.phase == .idle,
                                    isConfigured: trending.phase != .notConfigured) { title in
                    select(.trending(title), base: [.ranking(kind)])
                }
            }
        }
        // Trending is global, so it loads once per foreground; the model refreshes only when its
        // cached lists are older than six hours. This contacts TMDB only: availability is checked
        // per title when its details open, never for a whole trending shelf.
        .task(id: "\(model.libraryService.isAuthenticated)|\(scenePhase == .active)") {
            guard model.libraryService.isAuthenticated, scenePhase == .active else { return }
            await trending.load()
            for title in trending.movies + trending.shows { TMDBArtworkCatalog.shared.seed(title) }
        }
        .task(id: searchKey) {
            results = []; availability = [:]; searchError = nil; isOffline = false
            guard !normalizedQuery.isEmpty else { isSearching = false; return }
            isSearching = true
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            do {
                let titles = try await client.search(query: normalizedQuery, filter: filter)
                guard !Task.isCancelled else { return }
                results = titles
                for title in titles { TMDBArtworkCatalog.shared.seed(title) }
            } catch {
                guard !Task.isCancelled else { return }
                searchError = searchMessage(for: error)
                if case TMDBError.network = error { isOffline = true }
            }
            isSearching = false
        }
        .task(id: results.map(\.id).joined(separator: ",")) {
            guard !results.isEmpty else { return }
            let scope = model.libraryService.artworkScope
            await model.libraryService.warmTrendingAvailability(for: results)
            guard !Task.isCancelled, scope == model.libraryService.artworkScope else { return }
            availability = Dictionary(uniqueKeysWithValues: results.compactMap { title in
                model.libraryService.knownTrendingAvailability(for: title).map { (title.id, $0) }
            })
        }
        .onChange(of: recentSearchData) { _, value in recentSearches = SearchRecents.decode(value) }
    }

    private var searchControls: some View {
        VStack(alignment: .leading, spacing: 22) {
            LibraryHeading(title: "Discover", count: normalizedQuery.isEmpty ? nil : results.count,
                           eyebrow: "MOVIES & TV")
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").foregroundStyle(KyroTheme.highlight)
                TextField("Search movies and shows", text: $query)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit { remember(normalizedQuery) }
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .accessibilityLabel("Clear search")
                }
            }
            .padding(16).background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 16))
            Picker("Search filter", selection: $filter) {
                ForEach(TMDBSearchFilter.allCases) { option in Text(option.rawValue).tag(option) }
            }
            .pickerStyle(.segmented)

            if normalizedQuery.isEmpty, !recentSearches.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Recent Searches").font(.headline)
                        Spacer()
                        Button("Clear") {
                            recentSearches = []
                            recentSearchData = "[]"
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(KyroTheme.highlight)
                        .accessibilityLabel("Clear recent searches")
                    }
                    ForEach(recentSearches, id: \.self) { term in
                        Button {
                            query = term
                            remember(term)
                        } label: {
                            Label(term, systemImage: "clock")
                                .foregroundStyle(KyroTheme.textPrimary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 5)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    @ViewBuilder private var searchResults: some View {
        if isSearching && results.isEmpty {
            ProgressView("Searching TMDB…").frame(maxWidth: .infinity, minHeight: 220)
        } else if results.isEmpty {
            if let searchError {
                EmptyState(title: isOffline ? "You're offline" : "Search unavailable",
                           message: searchError, icon: isOffline ? "wifi.slash" : "exclamationmark.magnifyingglass")
            } else {
                EmptyState(title: normalizedQuery.isEmpty ? "Find your next watch" : "No matches",
                           message: normalizedQuery.isEmpty ? "Search movies and TV shows from TMDB." : "Try another title or change the filter.",
                           icon: "magnifyingglass")
            }
        } else {
            LazyVStack(spacing: 12) {
                ForEach(results) { title in
                    SearchResultRow(title: title, availability: availability[title.id],
                                    service: model.libraryService,
                                    onOpen: { open(title) },
                                    onPlay: { confirmed in Task { await play(confirmed) } })
                }
            }
        }
    }

    private func remember(_ term: String) {
        guard !term.isEmpty else { return }
        recentSearches = SearchRecents.add(term, to: recentSearches)
        recentSearchData = SearchRecents.encode(recentSearches)
    }

    private func select(_ new: HomeSelection) { select(new, base: []) }

    /// Opens a title from Discover's root (`base` empty) or from a ranking list (`base == [.ranking]`).
    private func select(_ new: HomeSelection, base: [HomeSelection]) {
        let service = model.libraryService
        var known: TrendingAvailability?
        if case .trending(let title) = new { known = service.knownTrendingAvailability(for: title) }
        guard let next = DiscoverNavigation.select(new, on: path, base: base, known: known,
                                                   currentScope: service.artworkScope) else { return }
        if case .confirmedSeries(let item, _) = next { ArtworkPrefetch.warmHero(for: item, service: service) }
        path.append(next)
    }

    private func open(_ title: TrendingTitle) {
        guard let next = DiscoverNavigation.select(.trending(title), on: path, base: [],
                                                   known: availability[title.id],
                                                   currentScope: model.libraryService.artworkScope) else { return }
        remember(normalizedQuery)
        path.append(next)
    }

    @MainActor private func play(_ confirmed: ConfirmedLibraryTitle) async {
        guard confirmed.item.kind == .movie,
              confirmed.scope == model.libraryService.artworkScope else { return }
        if playback.isCurrent(itemID: confirmed.item.id) { playback.expand(); return }
        do {
            let source = try await playback.prepareSource(for: confirmed.item) {
                try await model.libraryService.playbackSource(for: confirmed.item)
            }
            defer { playback.cancelSourcePreparation(itemID: confirmed.item.id) }
            guard confirmed.scope == model.libraryService.artworkScope else { return }
            playback.start(source: source, itemID: confirmed.item.id, title: confirmed.item.title,
                           item: confirmed.item)
        } catch {
            searchError = error.localizedDescription
        }
    }

    private func searchMessage(for error: Error) -> String {
        if case TMDBError.notConfigured = error { return "TMDB search isn't configured in this build." }
        if case TMDBError.unauthorized = error { return "TMDB rejected this search. Check the TMDB access configuration." }
        if case TMDBError.network = error { return "Connect to the internet and try again." }
        if case TMDBError.rateLimited = error { return "TMDB is receiving too many requests. Try again shortly." }
        return "TMDB couldn't complete the search. Try again."
    }
}

private struct SearchResultRow: View {
    let title: TrendingTitle
    let availability: TrendingAvailability?
    let service: LibraryService
    let onOpen: () -> Void
    let onPlay: (ConfirmedLibraryTitle) -> Void

    private var mediaItem: MediaItem {
        MediaItem(id: title.id, title: title.title, subtitle: title.year.map(String.init) ?? "",
                  kind: title.kind == .movie ? .movie : .series, imageURL: nil,
                  accent: title.kind == .movie ? "purple" : "orange", overview: title.overview,
                  year: title.year, tmdbID: title.tmdbID)
    }

    var body: some View {
        HStack(spacing: 14) {
            Button(action: onOpen) {
                HStack(spacing: 14) {
                    TMDBMediaArtworkView(item: mediaItem, service: service, wide: false, cornerRadius: 10)
                        .frame(width: 76, height: 112)
                        .clipped()
                    VStack(alignment: .leading, spacing: 6) {
                        Text(title.title).font(.subheadline.weight(.semibold)).lineLimit(3)
                        Text([title.kind == .movie ? "Movie" : "TV Show", title.year.map(String.init)]
                            .compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(KyroTheme.textSecondary)
                        if case .available(let confirmed) = availability,
                           confirmed.scope == service.artworkScope,
                           confirmed.item.kind == title.kind.libraryKind {
                            Label("In your library", systemImage: "checkmark.circle.fill")
                                .font(.caption.weight(.semibold)).foregroundStyle(KyroTheme.highlight)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if case .available(let confirmed) = availability,
               confirmed.scope == service.artworkScope,
               title.kind == .movie, confirmed.item.kind == .movie {
                Button { onPlay(confirmed) } label: {
                    Image(systemName: "play.fill")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(KyroTheme.textPrimary)
                        .frame(width: 46, height: 46)
                        .background(KyroTheme.accent, in: Circle())
                }
                .accessibilityLabel("Play \(title.title)")
                .accessibilityHint("Plays the confirmed movie from your library")
            }
        }
        .padding(10)
        .background(AppPalette.surface.opacity(0.62), in: RoundedRectangle(cornerRadius: 16))
    }
}

enum SearchRecents {
    static func decode(_ value: String) -> [String] {
        guard let data = value.data(using: .utf8),
              let terms = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Array(terms.prefix(8))
    }

    static func encode(_ terms: [String]) -> String {
        guard let data = try? JSONEncoder().encode(Array(terms.prefix(8))) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
    }

    static func load(defaults: UserDefaults = .standard) -> [String] {
        decode(defaults.string(forKey: "kyro.search.recent") ?? "[]")
    }

    static func add(_ term: String, to existing: [String]) -> [String] {
        let normalized = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return existing }
        return Array(([normalized] + existing.filter { $0.caseInsensitiveCompare(normalized) != .orderedSame }).prefix(8))
    }
}

struct SettingsView: View {
    @Bindable var model: AppViewModel
    let iptv: IPTVService
    @Environment(PlaybackCoordinator.self) private var playback
    @State private var simkl = SimklSettings()
    @State private var sourceSettings = UnifiedSourceSettingsModel()
    @AppStorage(AutoplayPreferences.nextEpisodeKey) private var autoplayNextEpisode = true
    @AppStorage(AutoplayPreferences.recommendedMoviesKey) private var autoplayRecommendedMovies = true
    @AppStorage(AutoplayPreferences.countdownSecondsKey) private var autoplayCountdownSeconds = AutoplayPreferences.defaultCountdownSeconds
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                LibraryHeading(title: "Settings", count: nil)
                ProfileSettingsSection()
                NavigationLink { UniversalHomeCustomization() } label: {
                    Label("Customize Home", systemImage: "slider.horizontal.3")
                }
                .buttonStyle(.bordered)
                MediaSourcesSettingsSection(model: model)
                NavigationLink("Connect native Silo") { NativeSiloConnectView(model: model) }
                    .buttonStyle(.bordered)
                if let native = model.nativeSilo.session {
                    Label("Native Silo · \(native.profileName)", systemImage: "checkmark.circle.fill")
                    Button("Disconnect native Silo", role: .destructive) {
                        model.nativeSilo.disconnect()
                        Task { await model.unifiedLibrary.unregisterNativeSilo() }
                    }
                }
                unifiedPlaybackSourcesSection
                appearanceSection
                if model.libraryService.isAuthenticated {
            VStack(alignment: .leading, spacing: 14) {
                    Label("CONNECTED TO \(model.libraryService.provider.displayName.uppercased())", systemImage: "checkmark.circle.fill")
                        .font(.caption.bold()).foregroundStyle(KyroTheme.highlight)
                    Text(model.activeConnection?.displayName ?? model.libraryService.serverInfo?.serverName ?? model.libraryService.provider.displayName).font(.title2.bold())
                    Text(model.libraryService.serverURL.absoluteString)
                        .font(.caption).foregroundStyle(.white.opacity(0.6)).textSelection(.enabled)
                    HStack(spacing: 18) {
                        Label("\(model.libraryService.movieTotal) movies", systemImage: "film")
                        Label("\(model.libraryService.showTotal) shows", systemImage: "tv")
                    }.font(.caption).foregroundStyle(.white.opacity(0.75))
                    Button(action: model.connect) {
                        Label(model.libraryService.isLoading ? "Refreshing…" : "Refresh library", systemImage: "arrow.clockwise")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).tint(AppPalette.accent)
                    .disabled(model.libraryService.isLoading)
                }
                .padding(20).frame(maxWidth: .infinity, alignment: .leading)
                .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 22))
                }
                VStack(alignment: .leading, spacing: 10) {
                    Label("PLAYBACK", systemImage: "play.rectangle.fill")
                        .font(.caption.bold()).foregroundStyle(KyroTheme.highlight)
                    Text("Powered by AetherEngine").font(.headline)
                    Text("One playback session follows you between fullscreen, the mini-player, and Picture in Picture.")
                        .font(.subheadline).foregroundStyle(.white.opacity(0.65))
                }
                .padding(20).frame(maxWidth: .infinity, alignment: .leading)
                .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 22))
                autoplaySection
                simklSection
                availabilityDiagnosticsSection
                aboutSection
                NavigationLink {
                    DiagnosticsView(iptv: iptv)
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Diagnostics", systemImage: "waveform.badge.magnifyingglass")
                            .font(.caption.bold()).foregroundStyle(KyroTheme.highlight)
                        Text("Capture and export Home, artwork, collections, and provider connection activity.")
                            .font(.subheadline).foregroundStyle(.white.opacity(0.65))
                            .multilineTextAlignment(.leading)
                    }
                    .padding(20).frame(maxWidth: .infinity, alignment: .leading)
                    .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 22))
                }
                .buttonStyle(.plain)
                if let error = model.libraryService.errorMessage {
                    Text(error).font(.subheadline).foregroundStyle(.red)
                }
                if model.libraryService.isAuthenticated, let active = model.activeConnection {
                    Button(role: .destructive) { playback.close(); model.signOut(active) } label: {
                        Label("Sign Out of \(active.displayName)", systemImage: "rectangle.portrait.and.arrow.right")
                            .frame(maxWidth: .infinity)
                    }.buttonStyle(.bordered)
                }
            }.padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 30)
        }
        .background(AppPalette.background)
        .scrollIndicators(.hidden)
        .toolbar(.hidden, for: .navigationBar)
    }

    private var unifiedPlaybackSourcesSection: some View {
        NavigationLink {
            UnifiedSourceSettingsView(model: sourceSettings, providers: availablePlaybackProviders)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Label("PLAYBACK SOURCE SELECTION", systemImage: "arrow.left.arrow.right")
                    .font(.caption.bold()).foregroundStyle(KyroTheme.highlight)
                Text("Choose how Kyro selects among connected sources.")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.65))
                Text("Current mode: \(sourceSettings.preferences.mode.title)")
                    .font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
            }
            .padding(20).frame(maxWidth: .infinity, alignment: .leading)
            .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 22))
        }
        .buttonStyle(.plain)
    }

    private var availablePlaybackProviders: [(id: UnifiedProviderID, name: String)] {
        let servers = model.connections.filter(model.isSignedIn).map {
            (id: UnifiedProviderID("server:\($0.id)"), name: $0.displayName)
        }
        let vod = iptv.providers.filter { $0.kind == .xtream }.map {
            (id: UnifiedProviderID("iptv:\($0.id.uuidString)"), name: $0.name)
        }
        return servers + vod
    }

    private var autoplaySection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("AUTOPLAY", systemImage: "forward.end.fill")
                .font(.caption.bold()).foregroundStyle(KyroTheme.highlight)
            Toggle("Autoplay Next TV Episode", isOn: $autoplayNextEpisode)
            Toggle("Autoplay Recommended Movies", isOn: $autoplayRecommendedMovies)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Countdown").font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("\(autoplayCountdownSeconds) seconds")
                        .font(.subheadline.monospacedDigit()).foregroundStyle(.white.opacity(0.7))
                }
                Slider(value: Binding(get: { Double(autoplayCountdownSeconds) },
                                      set: { autoplayCountdownSeconds = Int($0.rounded()) }),
                       in: 5...20, step: 1)
                    .tint(KyroTheme.highlight)
            }
            .disabled(!autoplayNextEpisode && !autoplayRecommendedMovies)
        }
        .tint(KyroTheme.highlight)
        .padding(20).frame(maxWidth: .infinity, alignment: .leading)
        .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 22))
    }
}

extension SettingsView {
    fileprivate var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("APPEARANCE", systemImage: "paintpalette.fill")
                .font(.caption.bold()).foregroundStyle(KyroTheme.highlight)
            Text("App Theme").font(.headline).foregroundStyle(KyroTheme.textPrimary)
            Text("Choose Kyro X’s color identity. Your selection stays on this device.")
                .font(.subheadline).foregroundStyle(KyroTheme.textSecondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(KyroThemeID.allCases) { theme in
                    let palette = KyroThemePalette.forTheme(theme)
                    let selected = KyroThemeSelection.shared.selectedTheme == theme
                    Button {
                        withAnimation(KyroTheme.Motion.selection) {
                            KyroThemeSelection.shared.selectedTheme = theme
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 6) {
                                ForEach([palette.background, palette.surface, palette.accent, palette.highlight], id: \.self) { hex in
                                    Circle().fill(KyroTheme.color(hex)).frame(height: 22)
                                }
                                Spacer(minLength: 0)
                                if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(KyroTheme.color(palette.progress)) }
                            }
                            Text(theme.title).font(.subheadline.weight(.semibold))
                                .foregroundStyle(KyroTheme.color(palette.textPrimary)).lineLimit(1)
                            RoundedRectangle(cornerRadius: 3).fill(KyroTheme.color(palette.progress))
                                .frame(width: 42, height: 4)
                        }
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(KyroTheme.color(palette.surface), in: RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(
                            KyroTheme.color(palette.border).opacity(selected ? 0.9 : 0.28), lineWidth: selected ? 2 : 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(theme.title) theme\(selected ? ", selected" : "")")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .padding(20).frame(maxWidth: .infinity, alignment: .leading)
        .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 22))
    }
}

extension SettingsView {
    /// Optional Simkl integration. Off by default; Home never depends on it. Account sign-in
    /// and the opt-in lists both need a Simkl app registration that this build does not have.
    fileprivate var simklSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("SIMKL (OPTIONAL)", systemImage: "chart.line.uptrend.xyaxis")
                .font(.caption.bold()).foregroundStyle(KyroTheme.highlight)
            Text("Not connected").font(.headline)
            Text("Optional and off by default. The trending rows on Home come from TMDB, not Simkl.")
                .font(.subheadline).foregroundStyle(.white.opacity(0.65))
            Toggle(isOn: $simkl.discoveryListsEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Most Watched lists from Simkl").font(.subheadline.weight(.semibold))
                    Text("Weekly public rankings, matched to your library on this device.")
                        .font(.caption).foregroundStyle(.white.opacity(0.6))
                }
            }
            .disabled(simkl.availability != .available)
            .tint(KyroTheme.highlight)
            if simkl.availability == .requiresAppRegistration {
                Text("Unavailable in this build. Simkl requires a registered app for sign-in and for its lists, and Kyro X has not been registered yet.")
                    .font(.caption).foregroundStyle(.white.opacity(0.6))
            }
            Text("Kyro X does not sync your viewing history or send your library to Simkl.")
                .font(.caption).foregroundStyle(.white.opacity(0.6))
        }
        .padding(20).frame(maxWidth: .infinity, alignment: .leading)
        .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 22))
    }
}

extension SettingsView {
    /// Read-only on-device timings for discovery titles stuck on "Checking your library…".
    fileprivate var availabilityDiagnosticsSection: some View {
        NavigationLink {
            AvailabilityDiagnosticsView()
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Label("DIAGNOSTICS", systemImage: "stopwatch")
                    .font(.caption.bold()).foregroundStyle(KyroTheme.highlight)
                Text("Library availability timings")
                    .font(.headline).foregroundStyle(KyroTheme.textPrimary)
                Text("Last 20 discovery checks with exact, control, and catalog fallback timings. Stays on this device.")
                    .font(.subheadline).foregroundStyle(KyroTheme.textSecondary)
                    .multilineTextAlignment(.leading)
            }
            .padding(20).frame(maxWidth: .infinity, alignment: .leading)
            .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 22))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings.availabilityDiagnostics")
    }
}

extension SettingsView {
    /// TMDB's required attribution notice. The text is TMDB's own wording from its API terms.
    fileprivate var aboutSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("ABOUT", systemImage: "info.circle")
                .font(.caption.bold()).foregroundStyle(KyroTheme.highlight)
            Text("Kyro X \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""))")
                .font(.headline)
            Text("An independent media player. Silo, Jellyfin and IPTV are optional sources.")
                .font(.subheadline).foregroundStyle(.white.opacity(0.65))
            Text("Trending titles")
                .font(.headline)
            Text("This product uses TMDB and the TMDB APIs but is not endorsed, certified, or otherwise approved by TMDB.")
                .font(.subheadline).foregroundStyle(.white.opacity(0.65))
            Text("Trending rows on Home show what is popular this week, whether or not a title is on your server.")
                .font(.caption).foregroundStyle(.white.opacity(0.6))
        }
        .padding(20).frame(maxWidth: .infinity, alignment: .leading)
        .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 22))
        .accessibilityElement(children: .combine)
    }
}

enum AppPalette {
    static var background: Color { KyroTheme.background }
    static var surface: Color { KyroTheme.surface }
    static var accent: Color { KyroTheme.accent }
}

private struct LibraryHeading: View {
    let title: String
    let count: Int?
    var eyebrow = "YOUR LIBRARY"
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(eyebrow).font(KyroTheme.TypeScale.eyebrow).tracking(2).foregroundStyle(KyroTheme.highlight)
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.largeTitle.bold())
                Spacer()
                if let count { Text("\(count) titles").font(.caption).foregroundStyle(.white.opacity(0.55)) }
            }
        }
    }
}

struct ArtworkView: View {
    let item: MediaItem
    let service: LibraryService
    var wide: Bool = false
    var targetPixelWidth: CGFloat = 480

    var body: some View {
        TMDBMediaArtworkView(item: item, service: service, wide: wide, targetPixelWidth: targetPixelWidth)
            .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

struct FullScreenPlaybackView: View {
    @State private var model: PlaybackViewModel
    let playback: PlaybackCoordinator
    let service: LibraryService?
    @Environment(\.scenePhase) private var scenePhase
#if DEBUG
    @State private var controls = PlayerControlState(delay: KyroFixtureMode.isEnabled ? .seconds(30) : .seconds(3))
#else
    @State private var controls = PlayerControlState()
#endif
    @State private var selectedSettingsCategory: PlaybackSettingsCategory = .info
    @State private var showSettings = false
    @State private var isScrubbing = false
    @State private var scrubPosition: Double = 0
    @State private var indicatorSide: AdjustmentSide?
    @State private var indicatorTask: Task<Void, Never>?
    @State private var adjustmentSide: AdjustmentSide?
    @State private var adjustmentStart: Double?
    @State private var adjustmentRejected = false
    @State private var brightnessSession = BrightnessSession()
    @State private var brightnessLevel = 1.0
    @State private var nextEpisodeItem: MediaItem?
    @State private var nextEpisodeLookupFailed = false
    @State private var nextEpisodeTriggerRetryUsed = false
    @State private var nextEpisodeLookupInFlight = false
    @State private var isPreparingNextEpisode = false
    @State private var nextEpisodeError: String?
    @State private var showEpisodePicker = false
    @State private var isPreparingEpisodeSelection = false
    @State private var toolbarExpanded = false
    @State private var mediaSegments: [MediaSegment] = []
    @State private var dismissedSegmentIDs = Set<String>()
    @State private var segmentLoadCompletedKey: String?
    @State private var segmentDismissalSessionKey: String?
    @State private var segmentLoad: MediaSegmentLoad?
    @State private var nextUpDiagnostic = "Waiting"

    private var activeSkipAction: MediaSegmentPlaybackPolicy.SkipAction? {
        guard segmentLoadCompletedKey == segmentLoadKey else { return nil }
        return MediaSegmentPlaybackPolicy.visibleSkipAction(
            segments: mediaSegments, position: model.diagnostics.currentTime,
            duration: model.diagnostics.duration, isPlaying: model.diagnostics.state == .playing,
            isScrubbing: isScrubbing, isActive: scenePhase == .active && !showSettings && !controls.isLocked,
            dismissedIDs: dismissedSegmentIDs)
    }

    private var activeValidatedCreditsMarker: MediaSegment? {
        guard let credits = mediaSegments.first(where: { $0.kind == .credits }) else { return nil }
        return credits.validated(duration: model.diagnostics.duration)
    }

    /// Markers are requested once per item and session, after the engine reports a duration.
    /// The duration value itself is not part of the key: engines refine it during playback, and
    /// restarting the load on every refinement kept markers from ever settling. Markers are
    /// validated against the current duration whenever they are used.
    private var segmentLoadKey: String {
        "\(service?.artworkScope ?? "none")|\(currentPlayerItem?.id ?? "none")|\(model.diagnostics.duration > 0)"
    }

    @AppStorage(AutoplayPreferences.nextEpisodeKey) private var autoplayNextEpisode = true
    @AppStorage(AutoplayPreferences.recommendedMoviesKey) private var autoplayRecommendedMovies = true
    @AppStorage(AutoplayPreferences.countdownSecondsKey) private var autoplayCountdownSeconds = AutoplayPreferences.defaultCountdownSeconds
    @State private var upNextItem: MediaItem?
    @State private var preparedMovieRecommendation: (item: MediaItem, tmdbID: Int?)?
    @State private var upNextTMDBID: Int?
    @State private var upNextSeconds = AutoplayPreferences.defaultCountdownSeconds
    @State private var upNextCardWidth: CGFloat = 0
    @State private var upNextCardHeight: CGFloat = 0
    @State private var bottomControlsLowerHeight: CGFloat = 0
    @State private var upNextDismissed = Set<String>()
    @State private var upNextTriggered = Set<String>()
    @State private var movieRecommendationTask: Task<Void, Never>?
    @State private var movieRecommendationRequestedFor = Set<String>()
    @State private var movieRecommendationInFlight = false
    @State private var movieRecommendationEOFRetried = Set<String>()
    @State private var upNextTask: Task<Void, Never>?
    @State private var upNextTransitionTask: Task<Void, Never>?
    @State private var upNextTransitionGeneration = 0
    @State private var isTransitioningUpNext = false
    @State private var seekSuppressionUntil = ContinuousClock.now
    @State private var lastObservedPlaybackTime: Double?
    @State private var upNextCountdownGeneration = 0
    init(model: PlaybackViewModel, playback: PlaybackCoordinator, service: LibraryService? = nil) {
        _model = State(initialValue: model)
        self.playback = playback
        self.service = service
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.ignoresSafeArea()
                if playback.mountsVideo(.fullscreen) {
                    model.engine?.surface.ignoresSafeArea()
                }
                fixturePlaybackStateProbe
                videoGestureSurface(size: geometry.size)

                // Dimmer and Controls
                if controls.isLocked {
                    Button { controls.unlock() } label: {
                        Label("Unlock player", systemImage: "lock.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)
                            .background(.black.opacity(0.42), in: Capsule())
                            .overlay(Capsule().stroke(.white.opacity(0.22), lineWidth: 1))
                    }
                    .accessibilityLabel("Unlock player controls")
                } else if controls.isVisible && !showSettings {
                    // Subtle legibility gradients: top for the icons, bottom for the title and scrubber.
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.black.opacity(0.5), .clear], startPoint: .top, endPoint: .bottom)
                            .frame(height: 110)
                        Spacer()
                        LinearGradient(colors: [.clear, .black.opacity(0.78)], startPoint: .top, endPoint: .bottom)
                            .frame(height: min(geometry.size.height * 0.5, 240))
                    }
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .transition(.opacity)

                    // Nuvio-style layout: top icons, centered transport, title + scrubber + toolbar.
                    VStack(spacing: 0) {
                        minimalTopBar
                        Spacer()
                        cinematicBottomControls
                    }
                    .transition(.opacity)

                    centerTransportControls
                        .transition(.opacity)
                }

                cinematicLoadingSurface
                if let action = activeSkipAction {
                    HStack(spacing: 8) {
                        Button {
                            action.segments.forEach { dismissedSegmentIDs.insert($0.id) }
                            Task { await model.seek(to: action.target) }
                        } label: {
                            Label(action.label, systemImage: "forward.end.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 16).padding(.vertical, 11)
                                .background(KyroTheme.surface.opacity(0.94), in: Capsule())
                                .overlay(Capsule().stroke(KyroTheme.highlight.opacity(0.8), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(action.label)
                        Button {
                            action.segments.forEach { dismissedSegmentIDs.insert($0.id) }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption.weight(.bold)).foregroundStyle(.white)
                                .frame(width: 44, height: 44)
                                .background(KyroTheme.surface.opacity(0.94), in: Circle())
                                .overlay(Circle().stroke(.white.opacity(0.2), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Dismiss \(action.label)")
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, 16)
                    .padding(.bottom, skipBottomPadding)
                    .animation(.easeOut(duration: 0.22), value: skipBottomPadding)
                    .zIndex(4)
                }
                if let upNextItem, !showSettings {
                    // The container already respects the safe area. With controls showing, the
                    // card sits just above the scrubber, beside the (shortened) title.
                    UpNextOverlay(item: upNextItem, service: service, seconds: upNextSeconds,
                                  totalSeconds: upNextCountdownTotal,
                                  automatic: upNextAutomaticEnabled,
                                  onPlayNow: { playNowUpNext() },
                                  onKeepWatching: { dismissUpNext() })
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { upNextCardWidth = $0 }
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { upNextCardHeight = $0 }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(.trailing, 16)
                        .padding(.bottom, controlsShowingBesideUpNext ? bottomControlsLowerHeight + 10 : 16)
                        .animation(.easeOut(duration: 0.22), value: controlsShowingBesideUpNext)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .zIndex(5)
                }
                if model.loadingPresentation == .splash && !controls.isLocked {
                    VStack(spacing: 0) { minimalTopBar; Spacer() }
                }
                if model.showVideoRecovery {
                    VStack(spacing: 12) {
                        Text("Video isn’t available. Audio is still playing.")
                            .font(.subheadline)
                            .multilineTextAlignment(.center)
                        Button("Retry") { Task { await model.retry() } }
                            .buttonStyle(.borderedProminent)
                    }
                    .padding(24)
                    .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 16))
                    .padding(.horizontal, 28)
                }

                // Brightness indicator. The system shows its own volume indicator.
                if let indicatorSide, geometry.size.width > geometry.size.height {
                    adjustmentIndicator(for: indicatorSide)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .padding(.horizontal, 28)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }

                // Settings Panel Overlay
                if showSettings {
                    // Tap scrim to dismiss
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .onTapGesture {
                            showSettings = false
                            controls.setSettingsOpen(false)
                        }

                    HStack(spacing: 0) {
                        Spacer()
                        PlaybackSettingsPanel(
                            model: model,
                            playback: playback,
                            selectedCategory: $selectedSettingsCategory,
                            autoplayNextEpisode: $autoplayNextEpisode,
                            autoplayRecommendedMovies: $autoplayRecommendedMovies,
                            autoplayCountdownSeconds: $autoplayCountdownSeconds,
                            markerSummary: MediaSegmentPlaybackPolicy.summary(
                                load: segmentLoad, duration: model.diagnostics.duration),
                            nextUpSummary: nextUpSummary
                        ) {
                            showSettings = false
                            controls.setSettingsOpen(false)
                        }
                        .frame(width: min(390, max(320, geometry.size.width * 0.46)))
                        .padding(.trailing, geometry.safeAreaInsets.trailing > 0 ? geometry.safeAreaInsets.trailing : 16)
                        .padding(.vertical, 12)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
            }
            .animation(.easeOut(duration: 0.22), value: controls.isVisible)
            .animation(.easeOut(duration: 0.2), value: indicatorSide)
            .animation(.easeInOut(duration: 0.25), value: showSettings)
        }
        .onChange(of: model.diagnostics.currentTime) { _, newValue in
            if !isScrubbing { scrubPosition = newValue }
            if let previous = lastObservedPlaybackTime, abs(newValue - previous) > 4 {
                seekSuppressionUntil = .now.advanced(by: .seconds(30))
            }
            lastObservedPlaybackTime = newValue
            evaluateUpNext()
        }
        .onChange(of: model.isPlaying) { _, playing in
            controls.setPaused(!playing)
        }
        .onChange(of: model.diagnostics.state) { _, state in
            switch state {
            case .paused, .failed:
                controls.setPaused(true)
                playback.refreshPictureInPicture()
            case .playing:
                controls.setPaused(false)
                controls.activity()
                playback.refreshPictureInPicture()
            case .ready:
                playback.refreshPictureInPicture()
            default:
                break
            }
            if state == .stopped { handleNaturalEnd() }
            updateUpNextCountdown()
        }
        .onChange(of: model.errorMessage) { _, error in
            if error != nil { controls.setPaused(true) }
        }
        .onChange(of: playback.currentItem?.id) { _, _ in
            upNextTransitionGeneration += 1
            upNextCountdownGeneration += 1
            upNextTask?.cancel(); upNextTask = nil; movieRecommendationTask?.cancel()
            upNextTransitionTask?.cancel()
            upNextItem = nil; upNextTMDBID = nil; isTransitioningUpNext = false
            upNextTransitionTask = nil
            isPreparingNextEpisode = false
            upNextTriggered.removeAll(); upNextDismissed.removeAll()
            movieRecommendationRequestedFor.removeAll()
            movieRecommendationEOFRetried.removeAll(); movieRecommendationInFlight = false
            nextUpDiagnostic = "Waiting"
            seekSuppressionUntil = .now
            nextEpisodeItem = nil; nextEpisodeLookupFailed = false
            nextEpisodeTriggerRetryUsed = false; nextEpisodeLookupInFlight = false
            Task { await checkNextEpisode() }
        }
        .onChange(of: service?.artworkScope) { _, _ in
            upNextTransitionGeneration += 1
            upNextCountdownGeneration += 1
            upNextTask?.cancel(); upNextTask = nil; movieRecommendationTask?.cancel()
            upNextItem = nil; upNextTMDBID = nil; upNextTriggered.removeAll(); upNextDismissed.removeAll()
            movieRecommendationRequestedFor.removeAll()
            movieRecommendationEOFRetried.removeAll(); movieRecommendationInFlight = false
            nextEpisodeItem = nil
            nextEpisodeLookupFailed = false; nextEpisodeTriggerRetryUsed = false
            upNextTransitionTask?.cancel(); upNextTransitionTask = nil; isTransitioningUpNext = false
            Task { await checkNextEpisode() }
        }
        .onChange(of: autoplayNextEpisode) { _, _ in updateUpNextCountdown() }
        .onChange(of: autoplayRecommendedMovies) { _, _ in updateUpNextCountdown() }
        .onChange(of: autoplayCountdownSeconds) { _, value in
            if upNextSeconds > 0 { upNextSeconds = min(30, max(1, value)) }
        }
        .onChange(of: isScrubbing) { _, scrubbing in
            controls.setScrubbing(scrubbing)
            if scrubbing { seekSuppressionUntil = .now.advanced(by: .seconds(30)) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                OrientationController.shared.reassertIfNeeded()
                brightnessSession.begin(current: Double(UIScreen.main.brightness))
                brightnessLevel = Double(UIScreen.main.brightness)
            } else if let original = brightnessSession.end() {
                UIScreen.main.brightness = CGFloat(original)
            }
            updateUpNextCountdown()
        }
        .task {
            controls.activity()
            brightnessSession.begin(current: Double(UIScreen.main.brightness))
            brightnessLevel = Double(UIScreen.main.brightness)
            playback.refreshPictureInPicture()
            playback.fullscreenDidAppear()
            await checkNextEpisode()
            evaluateUpNext()
        }
        .task(id: segmentLoadKey) {
            let requestKey = segmentLoadKey
            mediaSegments = []
            segmentLoad = nil
            let dismissalKey = "\(service?.artworkScope ?? "none")|\(currentPlayerItem?.id ?? "none")"
            if segmentDismissalSessionKey != dismissalKey {
                dismissedSegmentIDs = []
                segmentDismissalSessionKey = dismissalKey
            }
            segmentLoadCompletedKey = nil
            guard let service, let item = currentPlayerItem, model.diagnostics.duration > 0 else {
                segmentLoadCompletedKey = requestKey
                evaluateUpNext()
                return
            }
            let scope = service.artworkScope
            var loaded = await service.mediaSegments(item: item, duration: model.diagnostics.duration)
            for (attempt, delay) in MediaSegmentPlaybackPolicy.emptyResponseRetryDelays.enumerated()
            where MediaSegmentPlaybackPolicy.shouldRetryEmptyResponse(
                attempt: attempt, hasSegments: !loaded.segments.isEmpty, isCancelled: Task.isCancelled) {
                // The first answer settles marker loading so the near-end fallback is never held
                // back by retries; a later non-empty answer still replaces it.
                if attempt == 0 { applySegmentLoad(loaded, requestKey: requestKey, scope: scope, itemID: item.id) }
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, service.artworkScope == scope,
                      currentPlayerItem?.id == item.id, segmentLoadKey == requestKey else { return }
                loaded = await service.mediaSegments(item: item, duration: model.diagnostics.duration, refreshEmpty: true)
            }
            applySegmentLoad(loaded, requestKey: requestKey, scope: scope, itemID: item.id)
        }
        .onDisappear {
            upNextTransitionGeneration += 1
            upNextTask?.cancel()
            movieRecommendationTask?.cancel()
            upNextTransitionTask?.cancel()
            controls.cancelTimer()
            indicatorTask?.cancel()
            if let original = brightnessSession.end() {
                UIScreen.main.brightness = CGFloat(original)
            }
        }
        .sheet(isPresented: $showEpisodePicker) {
            if let context = episodePickerContext, let service {
                EpisodePickerSheet(
                    seriesID: context.seriesID,
                    seriesName: context.seriesName,
                    currentEpisodeID: currentPlayerItem?.id,
                    currentSeasonNumber: context.seasonNumber,
                    service: service,
                    isPreparing: isPreparingEpisodeSelection,
                    onSelect: { selectEpisode($0) },
                    onClose: { showEpisodePicker = false })
            }
        }
    }

    /// The black first-frame loader and the compact indicator for
    /// mid-playback rebuffering, both from `PlaybackViewModel.loadingPresentation`.
    @ViewBuilder
    private var cinematicLoadingSurface: some View {
        Group {
            switch model.loadingPresentation {
            case .splash:
                CinematicLoadingOverlay(
                    style: .splash,
                    item: model.mediaItem ?? playback.currentItem,
                    service: service)
                    .transition(.opacity)
            case .compact:
                // Top-center, so the buffering badge never covers the centered transport.
                CinematicLoadingOverlay(style: .compact)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, 56)
                    .transition(.opacity)
            case .none:
                EmptyView()
            }
        }
        .animation(.easeOut(duration: 0.25), value: model.loadingPresentation)
    }

    private var currentPlayerItem: MediaItem? {
        model.mediaItem ?? playback.currentItem
    }

    /// Non-nil only for an on-demand series episode: never live IPTV, never a movie.
    private var episodePickerContext: (seriesID: String, seriesName: String?, seasonNumber: Int?)? {
        guard let item = currentPlayerItem,
              item.kind == .episode,
              let seriesID = item.seriesID,
              !model.source.isLive else { return nil }
        return (seriesID, item.seriesName, item.seasonNumber)
    }

    /// Flat white glyph with a soft shadow and a 44 pt hit target.
    private func playerIcon(_ systemName: String, size: CGFloat) -> some View {
        Image(systemName: systemName)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.45), radius: 4)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
    }

    /// Close at the top left; lock and Picture in Picture at the top right.
    /// Close stops the stream. PiP keeps it playing. A live channel keeps its
    /// existing "back to guide" action in the close slot.
    private var minimalTopBar: some View {
        HStack(spacing: 10) {
            Button {
                controls.cancelTimer()
                if playback.isLive { playback.returnToLiveGuide() }
                else { playback.close() }
            } label: { playerIcon(playback.isLive ? "list.bullet" : "xmark", size: 19) }
            .accessibilityLabel(playback.isLive ? "Return to guide" : "Close and stop playback")

            Spacer()

            Button {
                showSettings = false
                controls.toggleLock()
            } label: { playerIcon("lock.fill", size: 17) }
            .accessibilityLabel("Lock player controls")

            if playback.isPictureInPictureAvailable {
                Button {
                    controls.activity()
                    playback.startPictureInPicture()
                } label: { playerIcon("pip.enter", size: 18) }
                .accessibilityLabel("Start Picture in Picture")
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 14)
    }

    /// Rewind, play/pause, and forward sit over the video with no backing circles.
    /// The actions are the same ones the previous row used.
    private var centerTransportControls: some View {
        HStack(spacing: 64) {
            Button {
                controls.activity()
                if model.source.isLive { playback.previousLiveChannel() }
                else {
                    Task { await model.skip(by: -10) }
                }
            } label: { playerIcon(model.source.isLive ? "backward.end.fill" : "gobackward.10", size: 28).frame(width: 64, height: 64) }
            .accessibilityLabel(model.source.isLive ? "Previous channel" : "Rewind 10 seconds")

            Button {
                model.togglePlayPause()
                controls.setPaused(!model.isPlaying)
                if model.isPlaying { controls.activity() }
            } label: { playerIcon(model.isPlaying ? "pause.fill" : "play.fill", size: 42).frame(width: 64, height: 64) }
            .accessibilityLabel(model.isPlaying ? "Pause" : "Play")

            Button {
                controls.activity()
                if model.source.isLive { playback.nextLiveChannel() }
                else {
                    Task { await model.skip(by: 10) }
                }
            } label: { playerIcon(model.source.isLive ? "forward.end.fill" : "goforward.10", size: 28).frame(width: 64, height: 64) }
            .accessibilityLabel(model.source.isLive ? "Next channel" : "Forward 10 seconds")
        }
    }

    @ViewBuilder
    private var fixturePlaybackStateProbe: some View {
#if DEBUG
        if KyroFixtureMode.isEnabled, let item = currentPlayerItem {
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Fixture playback item")
                .accessibilityValue(item.title)
                .accessibilityIdentifier("fixture.player.item")
                .allowsHitTesting(false)
        }
#endif
    }

    private var cinematicBottomControls: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Error notice if any
            if let error = model.errorMessage ?? model.diagnostics.lastError {
                Text(error)
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .padding(12)
                    .frame(maxWidth: .infinity)
                    .background(Color.red.opacity(0.85), in: RoundedRectangle(cornerRadius: 12))
            }
            if let error = nextEpisodeError {
                Text(error)
                    .font(.caption)
                    .padding(8)
                    .background(Color.red.opacity(0.7), in: RoundedRectangle(cornerRadius: 8))
            }

            // Title, with the episode line underneath for TV.
            VStack(alignment: .leading, spacing: 3) {
                if model.source.isLive {
                    Text("LIVE")
                        .font(.caption2.weight(.bold)).tracking(1.2)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(.red, in: Capsule())
                }
                let currentItem = model.mediaItem ?? playback.currentItem
                Text(playerTitle(for: currentItem))
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                if let meta = episodeMetaLine(for: currentItem) {
                    Text(meta)
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(1)
                } else if let year = currentItem?.year, currentItem?.kind == .movie {
                    Text(String(year))
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
            .shadow(color: .black.opacity(0.4), radius: 3)
            // Keeps a long title clear of the NEXT UP card beside it.
            .padding(.trailing, controlsShowingBesideUpNext ? upNextCardWidth : 0)

            // Scrubber and toolbar are measured so NEXT UP can sit directly above them.
            VStack(alignment: .leading, spacing: 2) {
                // Thin full-width scrubber below the metadata.
                if !model.source.isLive {
                    if model.diagnostics.duration > 0 {
                        PlayerScrubberView(
                            currentTime: model.diagnostics.currentTime,
                            duration: model.diagnostics.duration,
                            bufferedDuration: model.diagnostics.bufferedDuration,
                            isScrubbing: $isScrubbing,
                            scrubPosition: $scrubPosition
                        ) { target in
                            controls.setScrubbing(false)
                            controls.activity()
                            Task { await model.seek(to: target) }
                        }
                    } else {
                        Capsule().fill(.white.opacity(0.18)).frame(height: 5).frame(height: 30)
                    }
                }

                // Toolbar on the left, elapsed / total on the right of the same row.
                HStack(alignment: .center, spacing: 12) {
                    bottomToolbar
                    if !model.source.isLive {
                        Text(PlayerTimeFormatter.formatPosition(
                            current: isScrubbing ? scrubPosition : model.diagnostics.currentTime,
                            duration: model.diagnostics.duration))
                            .font(.body.monospacedDigit())
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(1)
                            .fixedSize()
                            .shadow(color: .black.opacity(0.4), radius: 3)
                            .accessibilityIdentifier("player.position")
                    }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bottomControlsLowerHeight = $0 + 4 }
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 4)
    }

    /// Icon-only action row. The first group is always shown; the chevron
    /// reveals the rest. Every item calls an action the player already had.
    private var bottomToolbar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                if let next = nextEpisodeItem {
                    toolbarButton(isPreparingNextEpisode ? "hourglass" : "forward.end.fill", "Next Episode: \(next.title)") {
                        controls.activity()
                        startNextEpisode(next)
                    }
                    .disabled(isPreparingNextEpisode)
                }
                toolbarButton("captions.bubble", "Subtitles") { openSettings(.subtitles) }
                toolbarButton("speaker.wave.2", "Audio") { openSettings(.audio) }
                if episodePickerContext != nil {
                    toolbarButton("rectangle.stack", "Episodes") {
                        controls.activity()
                        showSettings = false
                        controls.setSettingsOpen(false)
                        showEpisodePicker = true
                    }
                }
                if toolbarExpanded {
                    toolbarButton("aspectratio", model.currentGravity == .resizeAspect ? "Fill screen" : "Fit screen") {
                        controls.activity()
                        model.setVideoGravity(model.currentGravity == .resizeAspect ? .resizeAspectFill : .resizeAspect)
                    }
                    toolbarButton("speedometer", "Speed and video") { openSettings(.video) }
                    toolbarButton("arrow.down.right.and.arrow.up.left", "Minimize player") {
                        controls.cancelTimer()
                        playback.minimize()
                    }
                    toolbarButton("info.circle.fill", "Info and stats") { openSettings(.info) }
                }
                toolbarButton(toolbarExpanded ? "chevron.left" : "chevron.right",
                              toolbarExpanded ? "Show fewer controls" : "Show more controls") {
                    controls.activity()
                    withAnimation(.easeInOut(duration: 0.2)) { toolbarExpanded.toggle() }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    /// Opens the panel on `category`. A second tap on the open category closes it;
    /// another category switches tabs instead of closing.
    private func openSettings(_ category: PlaybackSettingsCategory) {
        controls.activity()
        let wasOpenHere = showSettings && selectedSettingsCategory == category
        selectedSettingsCategory = category
        showSettings = !wasOpenHere
        controls.setSettingsOpen(showSettings)
    }

    private func toolbarButton(_ systemName: String, _ label: String,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.4), radius: 3)
                .frame(width: 46, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    /// Series name for an episode; the episode line carries the rest.
    private func playerTitle(for item: MediaItem?) -> String {
        guard let item else { return playback.title ?? "Now Playing" }
        if item.kind == .episode, let seriesName = item.seriesName { return seriesName }
        return item.title
    }

    private func episodeMetaLine(for item: MediaItem?) -> String? {
        guard let item, item.kind == .episode else { return nil }
        return PlayerMetadataFormatter.episodeLine(
            season: item.seasonNumber, episode: item.episodeNumber, title: item.title)
    }

    private func checkNextEpisode() async {
        let scope = service?.artworkScope
        guard let service,
              let item = model.mediaItem ?? playback.currentItem,
              item.kind == .episode else {
            nextEpisodeItem = nil
            nextEpisodeLookupFailed = true
            return
        }
        guard !nextEpisodeLookupInFlight else { return }
        nextEpisodeLookupInFlight = true
        defer { nextEpisodeLookupInFlight = false }
        let result = await service.nextEpisode(after: item)
        guard scope == service.artworkScope else { return }
        switch result {
        case .found(let next):
            nextEpisodeItem = next
            nextEpisodeLookupFailed = false
        case .absent:
            nextEpisodeItem = nil
            nextEpisodeLookupFailed = false
        case .failed:
            nextEpisodeItem = nil
            nextEpisodeLookupFailed = true
        }
        evaluateUpNext()
    }

    private func applySegmentLoad(_ load: MediaSegmentLoad, requestKey: String, scope: String, itemID: String) {
        guard let service, service.artworkScope == scope,
              MediaSegmentPlaybackPolicy.acceptsResponse(requestedScope: scope,
                  activeScope: service.artworkScope, requestedItemID: itemID,
                  activeItemID: currentPlayerItem?.id ?? "", isCancelled: Task.isCancelled),
              segmentLoadKey == requestKey else { return }
        mediaSegments = load.segments
        segmentLoad = load
        segmentLoadCompletedKey = requestKey
        evaluateUpNext()
    }

    /// The planned Next Up trigger, then the latest outcome once one exists.
    private var nextUpSummary: String {
        guard let item = currentPlayerItem, item.kind == .episode || item.kind == .movie else { return "" }
        let plan = UpNextTriggerPolicy.triggerDescription(
            duration: model.diagnostics.duration, runtimeMinutes: item.runtimeMinutes,
            credits: mediaSegments.first { $0.kind == .credits }, isMovie: item.kind == .movie)
        return nextUpDiagnostic == "Waiting" ? plan : "\(plan) · \(nextUpDiagnostic)"
    }

    /// The configured countdown length, clamped the same way the countdown itself is.
    private var upNextCountdownTotal: Int { min(30, max(1, autoplayCountdownSeconds)) }

    private var controlsShowingBesideUpNext: Bool {
        upNextItem != nil && controls.isVisible && !controls.isLocked && !showSettings
    }

    /// Bottom-right, clear of the scrubber and toolbar, and stacked above NEXT UP when both
    /// surfaces are on screen. 16 pt matches the NEXT UP trailing and resting bottom margin.
    private var skipBottomPadding: CGFloat {
        let clearOfControls = controlsShowingBesideUpNext ? bottomControlsLowerHeight + 10 : 16
        guard upNextItem != nil, !showSettings else { return clearOfControls }
        return clearOfControls + max(upNextCardHeight, 72) + 12
    }

    private var upNextAutomaticEnabled: Bool {
        guard let item = currentPlayerItem else { return false }
        return item.kind == .episode ? autoplayNextEpisode : item.kind == .movie && autoplayRecommendedMovies
    }

    /// A verified provider credits marker wins; the conservative final-window policy is used only
    /// after marker loading settles without a usable marker.
    private func evaluateUpNext() {
        let isStalled = model.diagnostics.streamPhase == .stalledReconnecting ||
            model.diagnostics.streamPhase == .stalledReconnectExhausted
        let canEvaluate = UpNextTriggerPolicy.mayEvaluate(isPlaying: model.isPlaying,
            isBuffering: model.diagnostics.isBuffering, isStalled: isStalled)
        guard scenePhase == .active, !isScrubbing, canEvaluate,
              ContinuousClock.now >= seekSuppressionUntil,
              let item = currentPlayerItem, item.kind == .episode || item.kind == .movie,
              segmentLoadCompletedKey == segmentLoadKey,
              model.diagnostics.duration.isFinite, model.diagnostics.duration > 0,
              !upNextDismissed.contains(item.id) else { return }
        if item.kind == .movie, model.diagnostics.currentTime / model.diagnostics.duration >= 0.72,
           !movieRecommendationRequestedFor.contains(item.id) {
            requestMovieRecommendation(for: item)
        }
        guard !upNextTriggered.contains(item.id) else { return }
        let credits = mediaSegments.first(where: { $0.kind == .credits })?
            .validated(duration: model.diagnostics.duration)
        let reachedTrigger = UpNextTriggerPolicy.shouldTrigger(
            position: model.diagnostics.currentTime, duration: model.diagnostics.duration,
            runtimeMinutes: item.runtimeMinutes, credits: credits, markersLoaded: true,
            isMovie: item.kind == .movie)
        guard reachedTrigger else { return }
        if item.kind == .episode, nextEpisodeItem == nil {
            if nextEpisodeLookupFailed, !nextEpisodeTriggerRetryUsed, !nextEpisodeLookupInFlight {
                nextEpisodeTriggerRetryUsed = true
                nextUpDiagnostic = "Retrying next episode lookup"
                Task { await checkNextEpisode(); evaluateUpNext() }
            } else if !nextEpisodeLookupFailed {
                nextUpDiagnostic = "No next episode in this library"
            }
            return
        }
        upNextTriggered.insert(item.id)
        if item.kind == .episode {
            guard let next = nextEpisodeItem else { return }
            presentUpNext(next)
        } else {
            if let preparedMovieRecommendation {
                presentUpNext(preparedMovieRecommendation.item, tmdbID: preparedMovieRecommendation.tmdbID)
                return
            }
            requestMovieRecommendation(for: item)
        }
    }

    private func requestMovieRecommendation(for item: MediaItem) {
        guard movieRecommendationRequestedFor.insert(item.id).inserted else { return }
        movieRecommendationInFlight = true
        nextUpDiagnostic = "Finding a recommended movie"
        movieRecommendationTask = Task {
            await loadMovieRecommendation(for: item)
            guard !Task.isCancelled, currentPlayerItem?.id == item.id else { return }
            movieRecommendationInFlight = false
            // EOF that arrived while this attempt was running gets its one retry now.
            if model.diagnostics.state == .stopped { handleNaturalEnd() }
        }
    }

    /// A late answer for a movie that is no longer playing must not label the current one.
    private func reportMovieRecommendation(for item: MediaItem, _ outcome: String) {
        guard !Task.isCancelled, currentPlayerItem?.id == item.id else { return }
        nextUpDiagnostic = outcome
    }

    @MainActor private func loadMovieRecommendation(for item: MediaItem) async {
        guard let service else {
            movieAutoplayLog.info("recommendation skipped reason=library_service_unavailable")
            return
        }
        let scope = service.artworkScope
        guard let sourceID = await service.tmdbID(for: item), scope == service.artworkScope else {
            movieAutoplayLog.info("recommendation skipped reason=exact_source_tmdb_id_unavailable")
            reportMovieRecommendation(for: item, "No recommendation: this movie has no TMDB ID")
            return
        }
#if DEBUG
        if KyroFixtureMode.isEnabled {
            let candidates = KyroFixtureMode.scenario == "movieUnavailable" ? [] : [90003]
            switch await service.freshConfirmedMovie(candidates: candidates, excluding: item.id, expectedScope: scope) {
            case .available(let tmdbID, let title): presentUpNext(title.item, tmdbID: tmdbID)
            case .available, .unavailable: reportMovieRecommendation(for: item, "No recommendation: fixture candidate unavailable")
            }
            return
        }
#endif
        let client = TMDBTrendingClient()
        async let franchiseResult = try? await client.movieCollection(tmdbID: sourceID)
        async let recommendationsResult = try? await client.relatedMovies(tmdbID: sourceID, route: "recommendations")
        async let similarResult = try? await client.relatedMovies(tmdbID: sourceID, route: "similar")
        let (franchise, recommendations, similar) = await (franchiseResult, recommendationsResult, similarResult)
        guard franchise != nil || recommendations != nil || similar != nil else {
            movieAutoplayLog.info("recommendation unavailable reason=tmdb_requests_failed")
            reportMovieRecommendation(for: item, "No recommendation: TMDB requests failed")
            return
        }
        let franchiseTitles = franchise ?? []
        let recommendedTitles = recommendations ?? []
        let similarTitles = similar ?? []
        guard scope == service.artworkScope, currentPlayerItem?.id == item.id else { return }
        let candidates = MovieRecommendationOrder.candidates(currentTMDBID: sourceID,
                                                              franchise: franchiseTitles,
                                                              recommendations: recommendedTitles,
                                                              similar: similarTitles)
        guard !Task.isCancelled else { return }
        guard !candidates.isEmpty else {
            movieAutoplayLog.info("recommendation unavailable reason=no_tmdb_candidates")
            reportMovieRecommendation(for: item, "No recommendation: TMDB returned no related movies")
            return
        }
        guard !Task.isCancelled else { return }
        switch await service.freshConfirmedMovie(candidates: candidates.map(\.tmdbID),
                                                 excluding: item.id, expectedScope: scope) {
        case .available(let tmdbID, let title) where scope == service.artworkScope:
            guard !Task.isCancelled, currentPlayerItem?.id == item.id else { return }
            presentUpNext(title.item, tmdbID: tmdbID)
        case .available:
            return
        case .unavailable(let reason):
            movieAutoplayLog.info("recommendation unavailable reason=\(reason.rawValue, privacy: .public) candidate_count=\(candidates.count, privacy: .public)")
            reportMovieRecommendation(for: item, "No recommendation: \(reason.rawValue) (\(candidates.count) TMDB candidates)")
        }
    }

    private func presentUpNext(_ item: MediaItem, tmdbID: Int? = nil) {
        let movieTriggerReached: Bool = {
            guard let currentPlayerItem, currentPlayerItem.kind == .movie else { return true }
            if let credits = activeValidatedCreditsMarker {
                return model.diagnostics.currentTime >= credits.startSeconds + (credits.endSeconds - credits.startSeconds) / 2
            }
            return UpNextTriggerPolicy.shouldPresent(position: model.diagnostics.currentTime,
                                                     duration: model.diagnostics.duration,
                                                     runtimeMinutes: currentPlayerItem.runtimeMinutes)
        }()
        if currentPlayerItem?.kind == .movie, model.diagnostics.state != .stopped, !movieTriggerReached {
            preparedMovieRecommendation = (item, tmdbID)
            return
        }
        guard UpNextTransitionPolicy.mayPresent(itemID: currentPlayerItem?.id ?? "",
                                                dismissedItemIDs: upNextDismissed,
                                                hasCurrentSuggestion: upNextItem != nil) else { return }
        withAnimation(.easeOut(duration: 0.24)) {
            upNextItem = item
            upNextTMDBID = tmdbID
            upNextSeconds = upNextCountdownTotal
        }
        nextUpDiagnostic = "Presented \(item.title)"
        updateUpNextCountdown()
    }

    private func dismissUpNext() {
        if let id = currentPlayerItem?.id { upNextDismissed.insert(id) }
        upNextCountdownGeneration += 1
        upNextTask?.cancel(); upNextTask = nil
        withAnimation(.easeIn(duration: 0.18)) { upNextItem = nil; upNextTMDBID = nil }
    }

    private func updateUpNextCountdown() {
        guard upNextItem != nil, upNextAutomaticEnabled else {
            upNextCountdownGeneration += 1
            upNextTask?.cancel(); upNextTask = nil
            return
        }
        guard upNextTask == nil else { return }
        upNextCountdownGeneration += 1
        let generation = upNextCountdownGeneration
        upNextTask = Task { @MainActor in
            defer { if generation == upNextCountdownGeneration { upNextTask = nil } }
            while !Task.isCancelled, generation == upNextCountdownGeneration, upNextItem != nil {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, generation == upNextCountdownGeneration, upNextItem != nil else { break }
                let playing = model.isPlaying && !model.diagnostics.isBuffering && scenePhase == .active
                let movieHasEnded = currentPlayerItem?.kind == .movie && model.diagnostics.state == .stopped
                guard UpNextCountdownPolicy.mayTick(isPlaying: playing,
                                                    isMovieEnded: movieHasEnded,
                                                    isForeground: scenePhase == .active,
                                                    isBuffering: model.diagnostics.isBuffering) else { continue }
                upNextSeconds = max(0, upNextSeconds - 1)
                if upNextSeconds == 0 {
                    if currentPlayerItem?.kind == .episode {
                        requestUpNextTransition()
                        break
                    }
                    if currentPlayerItem?.kind == .movie,
                       UpNextTransitionPolicy.mayAutoTransitionMovie(
                           hasValidatedCreditsMarker: activeValidatedCreditsMarker != nil,
                           movieHasEnded: movieHasEnded) {
                        requestUpNextTransition()
                        break
                    }
                    if currentPlayerItem?.kind == .movie && !movieHasEnded {
                        // A markerless near-end card waits at zero for natural EOF.
                        break
                    }
                }
            }
        }
    }

    private func handleNaturalEnd() {
        guard let item = currentPlayerItem else { return }
        if item.kind == .episode, let nextEpisodeItem,
           !upNextDismissed.contains(item.id), upNextItem == nil {
            // EOF can arrive before the conservative credits window on short/edited files.
            presentUpNext(nextEpisodeItem)
        } else if item.kind == .movie, !upNextDismissed.contains(item.id), upNextItem == nil,
                  let preparedMovieRecommendation {
            presentUpNext(preparedMovieRecommendation.item, tmdbID: preparedMovieRecommendation.tmdbID)
        } else if item.kind == .movie, !upNextDismissed.contains(item.id),
                  upNextItem == nil, !movieRecommendationInFlight,
                  movieRecommendationEOFRetried.insert(item.id).inserted {
            // While an attempt is in flight, its completion calls back here once it settles.
            // Resolve a recommendation at EOF when no near-end card exists, including once more
            // when the near-end attempt found nothing (a library or TMDB read may have failed).
            upNextTriggered.insert(item.id)
            movieRecommendationRequestedFor.remove(item.id)
            requestMovieRecommendation(for: item)
        }
    }

    private func playNowUpNext() {
        // Play Now is explicit consent to leave the current title, including mid-credits.
        requestUpNextTransition()
    }

    private func requestUpNextTransition() {
        guard UpNextTransitionPolicy.mayBegin(isTransitioning: isTransitioningUpNext),
              let next = upNextItem, let service,
              let current = currentPlayerItem else { return }
        isTransitioningUpNext = true
        upNextTransitionGeneration += 1
        let generation = upNextTransitionGeneration
        upNextCountdownGeneration += 1
        upNextTask?.cancel(); upNextTask = nil
        let scope = service.artworkScope
        upNextTransitionTask = Task { @MainActor in
            defer { if generation == upNextTransitionGeneration { upNextTransitionTask = nil } }
            await prepareAndTransition(next, current: current, service: service,
                                       scope: scope, generation: generation)
        }
    }

    @MainActor private func prepareAndTransition(_ next: MediaItem, current: MediaItem,
                                                 service: LibraryService, scope: String,
                                                 generation: Int) async {
        // Re-read identity and source from the active authenticated Silo session immediately
        // before switching. The session scope check rejects server/profile changes in flight.
        let fresh: MediaItem?
        if let expectedTMDBID = upNextTMDBID {
            let verified = await service.freshConfirmedMovie(tmdbID: expectedTMDBID, expectedScope: scope)
            guard !Task.isCancelled, generation == upNextTransitionGeneration,
                  playback.isCurrent(itemID: current.id) else { return }
            fresh = verified?.item
        } else {
            fresh = await service.libraryItem(id: next.id)
        }
        guard !Task.isCancelled, generation == upNextTransitionGeneration,
              playback.isCurrent(itemID: current.id),
              let fresh, scope == service.artworkScope,
              fresh.id == next.id, fresh.kind == next.kind,
              fresh.kind == .episode || fresh.kind == .movie,
              currentPlayerItem?.id == current.id else {
            if generation == upNextTransitionGeneration {
                if upNextTMDBID != nil {
                    movieAutoplayLog.info("transition failed reason=library_reconfirmation_failed")
                    nextUpDiagnostic = "Next movie could not be reconfirmed in the library"
                }
                isTransitioningUpNext = false
                isPreparingNextEpisode = false
                upNextItem = nil
                upNextTMDBID = nil
            }
            return
        }
        let source: PlaybackSource
        do {
            source = try await playback.prepareSource(for: fresh) {
                try await service.playbackSource(for: fresh)
            }
        }
        catch {
            if generation == upNextTransitionGeneration {
                if upNextTMDBID != nil {
                    movieAutoplayLog.error("transition failed reason=playback_source_unavailable")
                    nextUpDiagnostic = "Next movie is no longer playable"
                }
                isTransitioningUpNext = false
                isPreparingNextEpisode = false
                upNextItem = nil
                upNextTMDBID = nil
                nextEpisodeError = "Next title could not be prepared."
            }
            return
        }
        defer { playback.cancelSourcePreparation(itemID: fresh.id) }
        guard !Task.isCancelled, generation == upNextTransitionGeneration,
              playback.isCurrent(itemID: current.id),
              scope == service.artworkScope, currentPlayerItem?.id == current.id else {
            if generation == upNextTransitionGeneration {
                isTransitioningUpNext = false; isPreparingNextEpisode = false
                upNextItem = nil; upNextTMDBID = nil
            }
            return
        }
        playback.checkpointProgress()
        playback.start(source: source, itemID: fresh.id, title: fresh.title, item: fresh)
        upNextItem = nil
        upNextTMDBID = nil
    }

    private func startNextEpisode(_ next: MediaItem) {
        guard !isPreparingNextEpisode, !isTransitioningUpNext else { return }
        isPreparingNextEpisode = true
        upNextItem = next
        requestUpNextTransition()
    }

    /// Switches episodes from the picker using the exact same path as
    /// "next episode", so the Aether engine is reused rather than remounted.
    private func selectEpisode(_ episode: MediaItem) {
        showEpisodePicker = false
        guard let service, !isPreparingEpisodeSelection else { return }
        if episode.id == currentPlayerItem?.id { return }
        isPreparingEpisodeSelection = true
        Task {
            defer { isPreparingEpisodeSelection = false }
            do {
                let source = try await playback.prepareSource(for: episode) {
                    try await service.playbackSource(for: episode)
                }
                defer { playback.cancelSourcePreparation(itemID: episode.id) }
                playback.start(source: source, itemID: episode.id, title: episode.title, item: episode)
                await checkNextEpisode()
            } catch {
                nextEpisodeError = error.localizedDescription
            }
        }
    }

    private func videoGestureSurface(size: CGSize) -> some View {
        Color.clear.contentShape(Rectangle())
            .gesture(
                SpatialTapGesture(count: 2).onEnded { value in
                    guard !controls.isLocked else { return }
                    guard !model.source.isLive else { controls.toggle(); return }
                    let direction = value.location.x < size.width / 2 ? -1 : 1
                    controls.activity()
                    Task { await model.skip(by: Double(direction * 10)) }
                }
                .exclusively(before: SpatialTapGesture().onEnded { _ in
                    guard !controls.isLocked else { return }
                    controls.toggle()
                })
            )
            .simultaneousGesture(verticalGesture(size: size))
    }

    private enum AdjustmentSide: Equatable { case brightness, minimize }

    private func verticalGesture(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 12).onChanged { value in
            guard model.engine != nil, !controls.isLocked, !adjustmentRejected else { return }
            if adjustmentSide == nil {
                let landscape = size.width > size.height
                if !landscape || value.startLocation.y < 50 {
                    adjustmentSide = .minimize
                } else if value.startLocation.x < size.width / 2 {
                    adjustmentSide = .brightness
                    adjustmentStart = Double(UIScreen.main.brightness)
                } else {
                    // Volume belongs to the system slider; a drag here must not change engine gain.
                    adjustmentRejected = true
                    return
                }
            }
            if abs(value.translation.width) >= 12 && abs(value.translation.width) >= abs(value.translation.height) {
                adjustmentRejected = true
                return
            }
            guard let adjustmentSide, let adjustmentStart else { return }
            indicatorSide = adjustmentSide
            controls.setVerticalDragging(true)
            indicatorTask?.cancel()
            if adjustmentSide == .brightness {
                brightnessLevel = PlayerGestureMath.brightness(
                    from: adjustmentStart, translation: value.translation.height, height: size.height)
                UIScreen.main.brightness = CGFloat(brightnessLevel)
            }
        }.onEnded { _ in
            adjustmentSide = nil
            adjustmentStart = nil
            adjustmentRejected = false
            guard controls.isVerticalDragging else { return }
            controls.setVerticalDragging(false)
            controls.activity()
            indicatorTask?.cancel()
            indicatorTask = Task {
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled else { return }
                indicatorSide = nil
            }
        }
    }

    private func adjustmentIndicator(for side: AdjustmentSide) -> some View {
        let level = brightnessLevel
        return VStack(spacing: 9) {
            Image(systemName: "sun.max.fill")
            Capsule().fill(.white.opacity(0.25)).frame(width: 8, height: 105)
                .overlay(alignment: .bottom) {
                    Capsule().fill(.white).frame(width: 8, height: 105 * level)
                }
            Text("\(Int((level * 100).rounded()))%")
                .font(.caption.monospacedDigit().weight(.semibold))
        }
        .foregroundStyle(.white)
        .padding(14)
        .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 16))
    }

}

struct PlayerScrubberView: View {
    let currentTime: TimeInterval
    let duration: TimeInterval
    let bufferedDuration: TimeInterval
    @Binding var isScrubbing: Bool
    @Binding var scrubPosition: Double
    let onScrubEnded: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            let total = max(1, duration)
            let progress = min(1, max(0, (isScrubbing ? scrubPosition : currentTime) / total))
            let buffered = min(1, max(0, (currentTime + bufferedDuration) / total))
            let width = geo.size.width

            ZStack(alignment: .leading) {
                // Background track
                Capsule()
                    .fill(Color.white.opacity(0.24))
                    .frame(height: isScrubbing ? 8 : 5)

                // Buffered track
                Capsule()
                    .fill(Color.white.opacity(0.42))
                    .frame(width: max(0, width * CGFloat(buffered)), height: isScrubbing ? 8 : 5)

                // Progress track
                Capsule()
                    .fill(KyroTheme.color(KyroTheme.palette.playerControl))
                    .frame(width: max(0, width * CGFloat(progress)), height: isScrubbing ? 8 : 5)

                // Thumb appears only while dragging, as in the reference.
                if isScrubbing {
                    Circle()
                        .fill(KyroTheme.color(KyroTheme.palette.playerControl))
                        .frame(width: 16, height: 16)
                        .shadow(color: Color.black.opacity(0.5), radius: 3)
                        .offset(x: max(0, min(width - 16, width * CGFloat(progress) - 8)))
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if !isScrubbing {
                            isScrubbing = true
                        }
                        let ratio = min(1, max(0, value.location.x / width))
                        scrubPosition = Double(ratio) * total
                    }
                    .onEnded { value in
                        let ratio = min(1, max(0, value.location.x / width))
                        let finalPos = Double(ratio) * total
                        scrubPosition = finalPos
                        isScrubbing = false
                        onScrubEnded(finalPos)
                    }
            )
        }
        .frame(height: isScrubbing ? 48 : 30)
    }
}

/// A compact single-row card: artwork, title, a short countdown, Play, and a dismiss control.
/// A 2 pt bar along the bottom edge shows the share of the configured countdown remaining.
private struct UpNextOverlay: View {
    let item: MediaItem
    let service: LibraryService?
    let seconds: Int
    let totalSeconds: Int
    let automatic: Bool
    let onPlayNow: () -> Void
    let onKeepWatching: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            if let service {
                ArtworkView(item: item, service: service, wide: true, targetPixelWidth: 200)
                    .frame(width: 72, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text("NEXT UP").font(.caption2.weight(.bold)).tracking(1)
                        .foregroundStyle(KyroTheme.highlight)
                    if automatic {
                        Text("\(seconds)s").font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.white.opacity(0.75))
                            .accessibilityLabel("Autoplay in \(seconds) seconds")
                    }
                }
                Text(item.title).font(.subheadline.weight(.semibold))
                    .lineLimit(1).truncationMode(.tail)
                Text(metadata).font(.caption2).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
            }
            // Bounded so the whole row stays within 380 pt: 10 + 72 + 10 + 128 + 10 + Play + 10 + 44 + 8.
            .frame(width: 128, alignment: .leading)
            Button(action: onPlayNow) {
                Label("Play", systemImage: "play.fill")
                    .font(.subheadline.weight(.semibold)).lineLimit(1).fixedSize()
                    .padding(.horizontal, 12).frame(minHeight: 44)
                    .background(KyroTheme.highlight, in: Capsule())
                    .foregroundStyle(KyroTheme.background)
                    .contentShape(Capsule())
            }
            .accessibilityLabel("Play Now")
            Button(action: onKeepWatching) {
                Image(systemName: "xmark").font(.footnote.weight(.bold))
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.12), in: Circle())
                    .contentShape(Circle())
            }
            .accessibilityLabel("Keep Watching")
        }
        .buttonStyle(.plain)
        .padding(.leading, 10).padding(.trailing, 8).padding(.vertical, 10)
        .background(.black.opacity(0.52), in: RoundedRectangle(cornerRadius: 14))
        .overlay(alignment: .bottom) {
            if automatic {
                GeometryReader { proxy in
                    Capsule().fill(KyroTheme.highlight)
                        .frame(width: proxy.size.width * UpNextCountdownPolicy.remainingFraction(seconds: seconds,
                                                                                              total: totalSeconds))
                        .animation(reduceMotion ? nil : .linear(duration: 1), value: seconds)
                }
                .frame(height: 2)
                .padding(.horizontal, 12)
                .padding(.bottom, 3)
                .accessibilityHidden(true)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.12), lineWidth: 0.6))
        .foregroundStyle(.white)
#if DEBUG
        // The card's own layout frame for fixture UI tests; a cropped poster thumbnail would
        // otherwise widen the container's accessibility frame beyond what is drawn.
        .overlay {
            if KyroFixtureMode.isEnabled {
                Color.clear.accessibilityElement().accessibilityLabel("Next up card")
                    .accessibilityIdentifier("player.upNext.frame")
            }
        }
#endif
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player.upNext")
    }

    private var metadata: String {
        if item.kind == .episode {
            return "S\(item.seasonNumber ?? 0) · E\(item.episodeNumber ?? 0)"
        }
        return [item.year.map(String.init), item.genres.first].compactMap { $0 }.joined(separator: " · ")
    }
}

enum PlaybackSettingsCategory: String, CaseIterable, Identifiable {
    case info = "Info"
    case stats = "Stats"
    case video = "Video"
    case audio = "Audio"
    case subtitles = "Subtitles"
    case autoplay = "Autoplay"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .info: "info.circle"
        case .stats: "chart.xyaxis.line"
        case .video: "tv"
        case .audio: "speaker.wave.2"
        case .subtitles: "captions.bubble"
        case .autoplay: "forward.end"
        }
    }
}

struct PlaybackSettingsPanel: View {
    @Bindable var model: PlaybackViewModel
    let playback: PlaybackCoordinator
    @Binding var selectedCategory: PlaybackSettingsCategory
    @Binding var autoplayNextEpisode: Bool
    @Binding var autoplayRecommendedMovies: Bool
    @Binding var autoplayCountdownSeconds: Int
    var markerSummary = ""
    var nextUpSummary = ""
    let onDismiss: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("Playback Settings")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
                Spacer()
                Button(action: onDismiss) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.white.opacity(0.7))
                }
                .accessibilityLabel("Close settings")
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 12)

            // Category Bar
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(PlaybackSettingsCategory.allCases) { cat in
                        Button {
                            selectedCategory = cat
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: cat.icon)
                                Text(cat.rawValue)
                            }
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(
                                selectedCategory == cat
                                    ? AnyShapeStyle(KyroTheme.color(KyroTheme.palette.playerControl))
                                    : AnyShapeStyle(Color.white.opacity(0.14)),
                                in: Capsule()
                            )
                            .foregroundStyle(selectedCategory == cat ? KyroTheme.background : Color.white)
                        }
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.bottom, 14)

            Divider().background(.white.opacity(0.15))

            // Body
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch selectedCategory {
                    case .info:
                        infoSection
                    case .stats:
                        statsSection
                    case .video:
                        videoSection
                    case .audio:
                        audioSection
                    case .subtitles:
                        subtitlesSection
                    case .autoplay:
                        autoplaySection
                    }
                }
                .padding(20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 24)
                .fill(Color(white: 0.12).opacity(0.92))
                .overlay(
                    RoundedRectangle(cornerRadius: 24)
                        .stroke(Color.white.opacity(0.14), lineWidth: 1)
                )
        )
    }

    private var autoplaySection: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionHeader("AUTOPLAY")
            Toggle("Autoplay Next TV Episode", isOn: $autoplayNextEpisode)
            Toggle("Autoplay Recommended Movies", isOn: $autoplayRecommendedMovies)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Countdown")
                    Spacer()
                    Text("\(autoplayCountdownSeconds) seconds")
                        .foregroundStyle(.white.opacity(0.7)).monospacedDigit()
                }
                Slider(value: Binding(get: { Double(autoplayCountdownSeconds) },
                                      set: { autoplayCountdownSeconds = Int($0.rounded()) }),
                       in: 5...20, step: 1)
                    .tint(KyroTheme.accent)
            }
            .disabled(!autoplayNextEpisode && !autoplayRecommendedMovies)
            Text("You can always choose Play Now or Keep Watching when a title is suggested.")
                .font(.caption).foregroundStyle(.white.opacity(0.65))
        }
        .tint(KyroTheme.accent)
    }

    private var infoSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader("MEDIA INFORMATION")
            if let item = model.mediaItem ?? playback.currentItem {
                if let series = item.seriesName {
                    infoRow("Series", series)
                    if let s = item.seasonNumber, let e = item.episodeNumber {
                        infoRow("Episode", "Season \(s), Episode \(e)")
                    }
                }
                infoRow("Title", item.title)
                if let year = item.year {
                    infoRow("Release Year", String(year))
                }
            } else {
                infoRow("Title", playback.title ?? "Now Playing")
            }
            infoRow("Runtime", model.diagnostics.duration > 0 ? PlayerTimeFormatter.formatElapsed(model.diagnostics.duration) : "Live / Indefinite")
            infoRow("Playback Mode", model.source.mode.rawValue)
            infoRow("Container", model.source.container.uppercased())
            infoRow("Video Codec", model.source.videoCodec.uppercased())
            infoRow("Audio Codec", model.source.audioCodec.uppercased())
            infoRow("Resolution", model.source.resolution)
            infoRow("Stream Route", model.source.httpHeaders.isEmpty ? "Direct File Route" : "Authenticated Server Route")
        }
    }

    private var statsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader("REAL-TIME PLAYBACK METRICS")
            infoRow("Playback State", model.diagnostics.state.label)
            if model.diagnostics.streamPhase != .normal { infoRow("Stream Phase", model.diagnostics.streamPhase.label) }
            infoRow("Current Position", PlayerTimeFormatter.formatElapsed(model.diagnostics.currentTime))
            infoRow("Duration", PlayerTimeFormatter.formatElapsed(model.diagnostics.duration))
            infoRow("Buffered", String(format: "%.1f seconds", model.diagnostics.bufferedDuration))
            if let buffering = PlaybackReadout.bufferingText(isBuffering: model.diagnostics.isBuffering) {
                infoRow("Buffering", buffering)
            }
            infoRow("Stall Count", "\(model.diagnostics.stallCount)")
            if !markerSummary.isEmpty { infoRow("Media Markers", markerSummary) }
            if !nextUpSummary.isEmpty { infoRow("Next Up", nextUpSummary) }
            if (model.engine?.streamBitrate ?? 0) > 0 {
                infoRow("Bitrate", "\((model.engine?.streamBitrate ?? 0) / 1000) kbps")
            }
            if let decoder = PlaybackReadout.decoderText(model.engine?.decoderInfo) {
                infoRow("Decoder", decoder)
            }
            if let dropped = PlaybackReadout.droppedFramesText(model.engine?.droppedFrames) {
                infoRow("Dropped Frames", dropped)
            }
            if let error = model.diagnostics.lastError {
                infoRow("Last Notice", error)
            }
        }
    }

    private var videoSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            sectionHeader("ASPECT RATIO")
            HStack(spacing: 12) {
                fitButton("Fit (Letterbox)", gravity: .resizeAspect)
                fitButton("Fill (Crop)", gravity: .resizeAspectFill)
            }

            sectionHeader("PLAYBACK SPEED")
            HStack(spacing: 8) {
                ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { speed in
                    speedButton(Float(speed))
                }
            }

            sectionHeader("VIDEO STREAM DETAILS")
            infoRow("Codec", model.source.videoCodec.uppercased())
            infoRow("Resolution", model.source.resolution)
            infoRow("Engine", model.engine?.name ?? "AetherEngine")
            if let decoder = PlaybackReadout.decoderText(model.engine?.decoderInfo) {
                infoRow("Decoder Pipeline", decoder)
            }
        }
    }

    private func fitButton(_ title: String, gravity: AVLayerVideoGravity) -> some View {
        Button {
            model.setVideoGravity(gravity)
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(
                    model.currentGravity == gravity
                        ? AnyShapeStyle(KyroTheme.color(KyroTheme.palette.playerControl))
                        : AnyShapeStyle(Color.white.opacity(0.12)),
                    in: RoundedRectangle(cornerRadius: 12)
                )
                .foregroundStyle(model.currentGravity == gravity ? KyroTheme.background : Color.white)
        }
    }

    private func speedButton(_ speed: Float) -> some View {
        let isSelected = abs(model.playbackSpeed - speed) < 0.05
        return Button {
            model.setPlaybackSpeed(speed)
        } label: {
            Text(speed == 1.0 ? "1x" : "\(String(format: "%.2g", speed))x")
                .font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(
                    isSelected
                        ? AnyShapeStyle(KyroTheme.color(KyroTheme.palette.playerControl))
                        : AnyShapeStyle(Color.white.opacity(0.12)),
                    in: RoundedRectangle(cornerRadius: 10)
                )
                .foregroundStyle(isSelected ? KyroTheme.background : Color.white)
        }
    }

    private var audioSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader("AUDIO TRACK SELECTION")
            if model.audioTracks.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Stream Default Audio")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    Text([model.source.audioCodec.uppercased(), "Embedded Mux"].joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.65))
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
            } else {
                ForEach(model.audioTracks) { track in
                    let isSelected = model.activeAudioTrackID == track.id
                    Button {
                        model.selectAudioTrack(id: track.id)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(track.displayTitle)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                Text(track.details)
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.65))
                            }
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.headline)
                                    .foregroundStyle(KyroTheme.color(KyroTheme.palette.playerControl))
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                        isSelected ? KyroTheme.color(KyroTheme.palette.playerControl).opacity(0.20) : Color.white.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 14)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var subtitlesSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionHeader("SUBTITLE TRACKS")
            // Off Option
            let isOff = model.activeSubtitleTrackID == nil
            Button {
                model.selectSubtitleTrack(id: nil)
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Off")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                        Text("Subtitles disabled")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.65))
                    }
                    Spacer()
                    if isOff {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.headline)
                        .foregroundStyle(KyroTheme.color(KyroTheme.palette.playerControl))
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    isOff ? KyroTheme.color(KyroTheme.palette.playerControl).opacity(0.20) : Color.white.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 14)
                )
            }
            .buttonStyle(.plain)

            if model.subtitleTracks.isEmpty {
                Text("No embedded subtitle tracks discovered in this stream.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.6))
                    .padding(.horizontal, 4)
            } else {
                ForEach(model.subtitleTracks) { track in
                    let isSelected = model.activeSubtitleTrackID == track.id
                    Button {
                        model.selectSubtitleTrack(id: track.id)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(track.displayTitle)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                Text(track.details)
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.65))
                            }
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.headline)
                                    .foregroundStyle(KyroTheme.color(KyroTheme.palette.playerControl))
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            isSelected ? KyroTheme.color(KyroTheme.palette.playerControl).opacity(0.20) : Color.white.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 14)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.caption2.weight(.bold))
            .tracking(1.2)
            .foregroundStyle(KyroTheme.color(KyroTheme.palette.playerControl))
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.65))
            Spacer()
            Text(value)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white)
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 2)
    }
}

@MainActor @Observable
final class PlaybackViewModel: MediaCommandTarget {
    let source: PlaybackSource
    let mediaItem: MediaItem?
    private(set) var engine: (any StreamPlaybackEngine)?
    var diagnostics = PlayerDiagnostics()
    var errorMessage: String?
    private(set) var currentSpeed: Float = 1.0
    private(set) var currentGravity: AVLayerVideoGravity = .resizeAspect
    private(set) var selectedAudioID: Int?
    private(set) var selectedSubtitleID: Int?
    private(set) var isSubtitleOn: Bool = false
    private var wantsToPlay = true
    private var isTerminated = false
    private var didStartTransport = false
    private var didTraceFirstPlaying = false
    private var playbackGeneration = 0
    private var pendingUserSeek: Double?
    private let reportQueue: PlaybackReportQueue
    private var progressSession: PlaybackProgressSession?
    private var volumeLevel = 1.0
    private var lastSkipTarget: Double?
    private var lastSkipAt: ContinuousClock.Instant?
    private(set) var showSpinner = false
    private(set) var showVideoRecovery = false
    private var bufferingStarted: Date?
    /// Set once the engine has been ready, playing, or paused. Later `.loading`
    /// phases are seeks or rebuffers, which must not bring back the poster splash.
    private(set) var hasPlayed = false
    var isPlaying: Bool { wantsToPlay }
    /// Called when transport state, position, or duration may have changed, so the
    /// coordinator can keep system Now Playing current. Cleared when the session is replaced.
    @ObservationIgnored var onRemoteStateChange: (() -> Void)?
    @ObservationIgnored var onStartupFailed: ((String) -> Void)?
    private var didNotifyStartupFailure = false
    var acceptsRemoteCommands: Bool { !isTerminated }
    var supportsRemoteSeeking: Bool { diagnostics.duration > 0 }
    /// Single source of truth for the cinematic loading surface, shared by every
    /// presentation so the branded splash and the compact rebuffer indicator can
    /// never both show (and never a bare ProgressView).
    var loadingPresentation: PlaybackLoadingPolicy.LoadingPresentation {
        let elapsed = bufferingStarted.map { Date().timeIntervalSince($0) } ?? 0
        return PlaybackLoadingPolicy.presentation(
            engineState: diagnostics.state,
            isBuffering: diagnostics.isBuffering,
            elapsed: elapsed,
            currentTime: diagnostics.currentTime,
            audioOnlyBackend: engine?.isAudioOnlyBackend ?? false,
            hasPlayed: hasPlayed)
    }
    var volume: Double {
        get { volumeLevel }
        set {
            volumeLevel = min(1, max(0, newValue))
            engine?.volume = Float(volumeLevel)
        }
    }

    var audioTracks: [PlaybackTrackItem] {
        engine?.audioTracks ?? []
    }

    var subtitleTracks: [PlaybackTrackItem] {
        engine?.subtitleTracks ?? []
    }

    var activeAudioTrackID: Int? {
        selectedAudioID ?? engine?.activeAudioTrackID
    }

    var activeSubtitleTrackID: Int? {
        isSubtitleOn ? (selectedSubtitleID ?? engine?.activeSubtitleTrackID) : nil
    }

    var videoGravity: AVLayerVideoGravity {
        get { currentGravity }
        set {
            currentGravity = newValue
            engine?.videoGravity = newValue
        }
    }

    var playbackSpeed: Float {
        get { currentSpeed }
        set {
            currentSpeed = newValue
            engine?.playbackSpeed = newValue
        }
    }

    init(source: PlaybackSource, mediaItem: MediaItem? = nil,
         reportQueue: PlaybackReportQueue? = nil) {
        self.source = source
        self.mediaItem = mediaItem
        self.reportQueue = reportQueue ?? PlaybackReportQueue()
    }

    func selectAudioTrack(id: Int) {
        selectedAudioID = id
        engine?.selectAudioTrack(id: id)
    }

    func selectSubtitleTrack(id: Int?) {
        selectedSubtitleID = id
        isSubtitleOn = (id != nil)
        engine?.selectSubtitleTrack(id: id)
    }

    func setVideoGravity(_ gravity: AVLayerVideoGravity) {
        videoGravity = gravity
    }

    func setPlaybackSpeed(_ speed: Float) {
        playbackSpeed = speed
    }

    func start() async {
        guard engine == nil, !isTerminated else { return }
        let generation = playbackGeneration
        diagnostics.state = .loading
        PlaybackStartupTrace.event("aether_init_start")
        let resumeSeconds = mediaItem.flatMap {
            PlaybackResumePolicy.seconds(ticks: $0.resumePositionTicks,
                                         runtimeMinutes: $0.runtimeMinutes, isPlayed: $0.isPlayed)
        }
        var selectedEngine: (any StreamPlaybackEngine)?
        do {
            let selected = try AetherPlaybackEngine()
            PlaybackStartupTrace.event("aether_init_complete")
            selectedEngine = selected
            engine = selected
            selected.volume = Float(volumeLevel)
            selected.videoGravity = currentGravity
            if currentSpeed != 1.0 { selected.playbackSpeed = currentSpeed }
            selected.onDiagnosticsChanged = { [weak self] updated in
                guard let self, !self.isTerminated, self.engine === selected else { return }
                self.apply(updated, audioOnly: selected.isAudioOnlyBackend)
            }
            PlaybackStartupTrace.event("aether_load_start")
            try await selected.load(source, startPosition: resumeSeconds)
            PlaybackStartupTrace.event("aether_load_complete")
            guard !isTerminated, !Task.isCancelled, generation == playbackGeneration,
                  engine === selected else { selected.stop(); return }
            beginProgressReporting(resumeSeconds: pendingUserSeek ?? resumeSeconds)
            if wantsToPlay { selected.play(); didStartTransport = true }
        } catch is CancellationError {
            if generation == playbackGeneration { selectedEngine?.stop() }
        } catch {
            guard !isTerminated, !Task.isCancelled, generation == playbackGeneration else {
                selectedEngine?.stop()
                return
            }
            if let selectedEngine, engine !== selectedEngine {
                selectedEngine.stop()
                return
            }
            if source.httpHeaders.isEmpty && ["mp4", "m4v", "mov", "hls"].contains(source.container.lowercased()) {
                let fallback = NativeStreamPlaybackEngine()
                engine = fallback
                fallback.volume = Float(volumeLevel)
                fallback.videoGravity = currentGravity
                if currentSpeed != 1.0 { fallback.playbackSpeed = currentSpeed }
                fallback.onDiagnosticsChanged = { [weak self] updated in
                    guard let self, !self.isTerminated, self.engine === fallback else { return }
                    self.apply(updated, audioOnly: fallback.isAudioOnlyBackend)
                }
                do {
                    try await fallback.load(source, startPosition: resumeSeconds)
                    guard !isTerminated, !Task.isCancelled, generation == playbackGeneration,
                          engine === fallback else { fallback.stop(); return }
                    beginProgressReporting(resumeSeconds: pendingUserSeek ?? resumeSeconds)
                    if wantsToPlay { fallback.play(); didStartTransport = true }
                    return
                }
                catch { /* Report below without revealing a stream URL. */ }
                guard !isTerminated, !Task.isCancelled, generation == playbackGeneration,
                      engine === fallback else { fallback.stop(); return }
            }
            let nsError = error as NSError
            let safeError = diagnostics.lastError ?? "Playback failed (\(nsError.domain), code \(nsError.code))."
            diagnostics.lastError = safeError
            diagnostics.state = .failed(safeError)
            errorMessage = safeError + " Check diagnostics or try another media version."
            if !hasPlayed && !didNotifyStartupFailure {
                didNotifyStartupFailure = true
                onStartupFailed?(safeError)
            }
        }
    }

    func togglePlayPause() {
        wantsToPlay.toggle()
        if wantsToPlay { engine?.play() } else { engine?.pause() }
        progressSession?.observe(positionSeconds: diagnostics.currentTime,
                                 isPaused: !wantsToPlay, now: Date().timeIntervalSinceReferenceDate)
        onRemoteStateChange?()
    }

    /// Idempotent forms for remote commands: a repeated play or pause never flips the state back.
    func play() { if !wantsToPlay { togglePlayPause() } }
    func pause() { if wantsToPlay { togglePlayPause() } }

    func nowPlayingSnapshot(title: String, isLive: Bool) -> NowPlayingSnapshot {
        var failed = false
        if case .failed = diagnostics.state { failed = true }
        return NowPlayingSnapshot(title: title, duration: diagnostics.duration,
                                  position: diagnostics.currentTime,
                                  rate: wantsToPlay && !failed ? Double(currentSpeed) : 0, isLive: isLive)
    }

    func seek(to seconds: TimeInterval) async {
        lastSkipTarget = nil
        guard let selected = engine else { return }
        let generation = playbackGeneration
        pendingUserSeek = seconds
        await selected.seek(to: seconds)
        guard !isTerminated, generation == playbackGeneration, engine === selected else { return }
        progressSession?.seek(to: seconds)
        onRemoteStateChange?()
    }

    func skip(by seconds: TimeInterval) async {
        guard let engine, diagnostics.duration > 0 else { return }
        let now = ContinuousClock.now
        let recent = lastSkipAt.map { $0.duration(to: now) < .seconds(2) } ?? false
        let base = recent ? (lastSkipTarget ?? diagnostics.currentTime) : diagnostics.currentTime
        let target = PlayerGestureMath.seekTarget(from: base, by: seconds, duration: diagnostics.duration)
        lastSkipTarget = target
        lastSkipAt = now
        let generation = playbackGeneration
        pendingUserSeek = target
        await engine.seek(to: target)
        guard !isTerminated, generation == playbackGeneration, self.engine === engine else { return }
        progressSession?.seek(to: target)
        onRemoteStateChange?()
    }

    func retry() async {
        playbackGeneration += 1
        engine?.onDiagnosticsChanged = nil
        progressSession?.stop(positionSeconds: diagnostics.currentTime)
        progressSession = nil
        pendingUserSeek = nil
        engine?.stop()
        engine = nil
        isTerminated = false
        didStartTransport = false
        hasPlayed = false
        bufferingStarted = nil
        showSpinner = true
        showVideoRecovery = false
        errorMessage = nil
        await start()
    }

    func stop() {
        isTerminated = true
        playbackGeneration += 1
        engine?.onDiagnosticsChanged = nil
        progressSession?.stop(positionSeconds: diagnostics.currentTime)
        progressSession = nil
        engine?.stop()
        engine = nil
        lastSkipTarget = nil
        lastSkipAt = nil
        bufferingStarted = nil
        showSpinner = false
    }

    private func apply(_ updated: PlayerDiagnostics, audioOnly: Bool) {
        diagnostics = updated
        if case .playing = updated.state, !didTraceFirstPlaying {
            didTraceFirstPlaying = true
            PlaybackStartupTrace.event("first_playing_state")
        }
        switch updated.state {
        case .playing, .paused:
            progressSession?.observe(positionSeconds: updated.currentTime,
                                     isPaused: updated.state == .paused,
                                     now: Date().timeIntervalSinceReferenceDate)
        case .stopped:
            progressSession?.stop(positionSeconds: updated.currentTime, completed: true,
                                  durationSeconds: updated.duration)
        default: break
        }
        switch updated.state {
        case .ready, .playing, .paused: hasPlayed = true
        case .failed(let message):
            if !hasPlayed && !didNotifyStartupFailure {
                didNotifyStartupFailure = true
                onStartupFailed?(message)
            }
        default: break
        }
        if didStartTransport {
            switch updated.state {
            case .playing: wantsToPlay = true
            case .paused: wantsToPlay = false
            default: break
            }
        }
        if updated.isBuffering {
            if bufferingStarted == nil { bufferingStarted = Date() }
        } else {
            bufferingStarted = nil
        }
        let elapsed = bufferingStarted.map { Date().timeIntervalSince($0) } ?? 0
        showVideoRecovery = PlaybackLoadingPolicy.showVideoRecovery(
            currentTime: updated.currentTime, audioOnlyBackend: audioOnly)
        showSpinner = PlaybackLoadingPolicy.showSpinner(
            isBuffering: updated.isBuffering, elapsed: elapsed,
            currentTime: updated.currentTime, audioOnlyBackend: audioOnly)
        onRemoteStateChange?()
    }

    func checkpointProgress() {
        progressSession?.checkpoint(positionSeconds: diagnostics.currentTime,
                                    isPaused: diagnostics.state == .paused)
    }

    private func beginProgressReporting(resumeSeconds: Double?) {
        guard let transport = source.reporting,
              mediaItem?.kind == .movie || mediaItem?.kind == .episode else { return }
        let progress = PlaybackProgressSession(transport: transport, queue: reportQueue)
        progressSession = progress
        progress.start(resumeSeconds: resumeSeconds, isPaused: !wantsToPlay)
    }
}

struct EmptyState: View { let title: String; let message: String; let icon: String; var body: some View { VStack(spacing: 12) { Image(systemName: icon).font(.system(size: 36)); Text(title).font(.headline); Text(message).multilineTextAlignment(.center).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, minHeight: 220) } }
