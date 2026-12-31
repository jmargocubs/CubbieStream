import SwiftUI
import AVKit
import UIKit
import Observation
import OSLog

// Root shell, tab routing, and protected player chrome (HayReel / HayReel).
// Home lives in HayReelHomeView.swift. Player views in this file are HayReel original.

private let movieAutoplayLog = Logger(subsystem: "com.cubbiestream.app", category: "MovieAutoplay")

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

    private var notificationSyncKey: String {
        let sports = model.sports.homeGames.map(\.id).sorted().joined(separator: ",")
        let feed = model.sports.feedGames.prefix(40).map(\.id).joined(separator: ",")
        let teams = model.sports.favoriteTeams.sorted().joined(separator: ",")
        let favorites = iptv.favorites.map(\.id).sorted().joined(separator: ",")
        let prefs = model.notifications.preferences
        return "\(sports)|\(feed)|\(teams)|\(favorites)|\(iptv.guideRevision)|\(prefs.isEnabled)|\(prefs.sportsEnabled)|\(prefs.liveTVEnabled)|\(prefs.sportsLead.rawValue)|\(prefs.liveTVLead.rawValue)"
    }

    private var liveProgramSurfaceTaskKey: String {
        let channel = playback.currentLiveChannel
        return "\(channel?.providerID.uuidString ?? "")|\(channel?.id ?? "")|\(iptv.guideRevision)"
    }

    /// Pushes the active channel's EPG window onto the player for fullscreen / Now Playing chrome.
    private func syncLiveProgramSurface() {
        guard let channel = playback.currentLiveChannel else {
            playback.updateLiveProgramSurface(nil)
            return
        }
        playback.updateLiveProgramSurface(
            HayReelLiveTVPresentation.ProgramSurface(
                channel: channel,
                programs: iptv.programs(for: channel)))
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
        .environment(model.downloads)
        .environment(model.watchTogether)
        .environment(model.requests)
        .environment(model.listen)
        .environment(model.understory)
        .environment(model.notifications)
        .environment(model.rooms)
        .task(id: model.serviceGeneration) {
            model.downloads.resolveSource = { [weak model] item in
                guard let model else { throw MediaServerError.unauthorized }
                return try await model.libraryService.playbackSource(for: item)
            }
            model.downloads.onTerminalState = { [weak model] record in
                guard let model else { return }
                Task {
                    switch record.state {
                    case .ready:
                        await model.notifications.notifyDownloadReady(
                            title: record.title, mediaID: record.mediaID)
                    case .failed:
                        await model.notifications.notifyDownloadFailed(
                            title: record.title,
                            mediaID: record.mediaID,
                            message: record.failureMessage ?? "Download failed")
                    default:
                        break
                    }
                }
            }
            model.requests.onSettledStatus = { [weak model] record in
                guard let model else { return }
                Task {
                    await model.notifications.notifyRequestStatus(
                        title: record.title,
                        requestID: record.id,
                        statusTitle: record.status.title)
                }
            }
        }
        .task(id: notificationSyncKey) {
            await model.syncNotificationSchedules(iptv: iptv)
        }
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
        .onChange(of: playback.currentLiveChannel?.id) { _, _ in
            syncLiveProgramSurface()
        }
        .onChange(of: playback.currentLiveChannel?.providerID) { _, _ in
            syncLiveProgramSurface()
        }
        .onChange(of: iptv.guideRevision) { _, _ in
            syncLiveProgramSurface()
        }
        .task(id: liveProgramSurfaceTaskKey) {
            syncLiveProgramSurface()
            if let channel = playback.currentLiveChannel {
                await iptv.loadShortGuide(for: channel)
                syncLiveProgramSurface()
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
                HayReelGridPosterCard(item: item, loader: .library(service))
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
    @Environment(ProfileSession.self) private var profiles
    @State private var simkl = SimklSettings()
    @State private var sourceSettings = UnifiedSourceSettingsModel()
    @AppStorage(AutoplayPreferences.nextEpisodeKey) private var autoplayNextEpisode = true
    @AppStorage(AutoplayPreferences.recommendedMoviesKey) private var autoplayRecommendedMovies = true
    @AppStorage(AutoplayPreferences.countdownSecondsKey) private var autoplayCountdownSeconds = AutoplayPreferences.defaultCountdownSeconds

    private var downloadsSettingsLabel: String {
        let ready = model.downloads.ready.count
        let active = model.downloads.downloading.count
        if active > 0 { return "Downloads (\(active) active)" }
        if ready > 0 { return "Downloads (\(ready))" }
        return "Downloads"
    }

    private var watchTogetherDisplayName: String {
        profiles.activeProfile?.name ?? "Viewer"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                LibraryHeading(title: "Settings", count: nil)
                ProfileSettingsSection()
                NavigationLink {
                    HayReelDownloadsHubView(store: model.downloads) { record in
                        if let source = model.downloads.localPlaybackSource(
                            mediaID: record.mediaID, providerScope: record.providerScope) {
                            playback.start(source: source, itemID: record.mediaID, title: record.title)
                        }
                    }
                } label: {
                    Label(downloadsSettingsLabel, systemImage: "arrow.down.circle")
                }
                .buttonStyle(.bordered)
                NavigationLink {
                    HayReelWatchTogetherHubView(
                        store: model.watchTogether,
                        displayName: watchTogetherDisplayName
                    ) { title in
                        Task {
                            if let item = await model.libraryService.libraryItem(id: title.mediaID) {
                                do {
                                    let source = try await model.libraryService.playbackSource(for: item)
                                    playback.start(source: source, itemID: item.id, title: item.title, item: item)
                                } catch {
                                    model.watchTogether.setStatusMessage("Could not start “\(title.title)”.")
                                }
                            } else {
                                model.watchTogether.setStatusMessage(
                                    "Connect the library that has “\(title.title)” to open it.")
                            }
                        }
                    }
                } label: {
                    Label(model.watchTogether.settingsLabel, systemImage: "person.2.wave.2")
                }
                .buttonStyle(.bordered)
                NavigationLink {
                    HayReelRequestsHubView(store: model.requests)
                } label: {
                    Label(model.requests.settingsLabel, systemImage: "plus.circle")
                }
                .buttonStyle(.bordered)
                NavigationLink {
                    HayReelListenHubView(store: model.listen) { source, title in
                        playback.start(source: source, itemID: source.url.absoluteString, title: title)
                    }
                } label: {
                    Label(model.listen.settingsLabel, systemImage: "headphones")
                }
                .buttonStyle(.bordered)
                NavigationLink {
                    HayReelUnderstoryHubView(store: model.understory)
                } label: {
                    Label(model.understory.settingsLabel, systemImage: "text.book.closed")
                }
                .buttonStyle(.bordered)
                NavigationLink {
                    HayReelNotificationsHubView(store: model.notifications)
                } label: {
                    Label(model.notifications.settingsLabel, systemImage: "bell.badge")
                }
                .buttonStyle(.bordered)
                NavigationLink {
                    HayReelRoomsHubView(store: model.rooms)
                } label: {
                    Label(model.rooms.settingsLabel, systemImage: "sofa.fill")
                }
                .buttonStyle(.bordered)
                NavigationLink { UniversalHomeCustomization() } label: {
                    Label("Customize Home", systemImage: "slider.horizontal.3")
                }
                .buttonStyle(.bordered)
                MediaSourcesSettingsSection(model: model)
                NavigationLink("Connect Silo server") { NativeSiloConnectView(model: model) }
                    .buttonStyle(.bordered)
                if let native = model.nativeSilo.session {
                    Label("Silo · \(native.profileName)", systemImage: "checkmark.circle.fill")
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
                Text("Choose how HayReel selects among connected sources.")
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
            Text("Choose HayReel’s color identity. Your selection stays on this device.")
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
                Text("Unavailable in this build. Simkl requires a registered app for sign-in and for its lists, and HayReel has not been registered yet.")
                    .font(.caption).foregroundStyle(.white.opacity(0.6))
            }
            Text("HayReel does not sync your viewing history or send your library to Simkl.")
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
            Text("HayReel \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""))")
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
    @Environment(HayReelWatchTogetherStore.self) private var watchTogether
    @Environment(HayReelUnderstoryStore.self) private var understory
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
    @State private var liveChannelZapPeek: HayReelLiveTVPresentation.ChannelZapPeek?
    @State private var liveChannelZapPeekProgress: Double = 0
    @State private var liveChannelZapSettleTask: Task<Void, Never>?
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
    @State private var applyingWatchTogetherSync = false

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
        playbackLifecycleB(playbackLifecycleA(playbackSurface))
    }

    private func playbackLifecycleA<Content: View>(_ content: Content) -> some View {
        content
            .onChange(of: model.diagnostics.currentTime) { _, newValue in
                if !isScrubbing { scrubPosition = newValue }
                if let previous = lastObservedPlaybackTime, abs(newValue - previous) > 4 {
                    seekSuppressionUntil = .now.advanced(by: .seconds(30))
                }
                lastObservedPlaybackTime = newValue
                evaluateUpNext()
                publishWatchTogetherSyncIfNeeded()
            }
            .onChange(of: model.isPlaying) { _, playing in
                controls.setPaused(!playing)
                publishWatchTogetherSyncIfNeeded(force: true)
            }
            .onChange(of: watchTogether.pendingGuestSync?.hostSentAt) { _, _ in
                Task { await applyPendingWatchTogetherSync() }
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
                prepareUnderstorySession()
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
    }

    private func playbackLifecycleB<Content: View>(_ content: Content) -> some View {
        content
            .task {
                controls.activity()
                brightnessSession.begin(current: Double(UIScreen.main.brightness))
                brightnessLevel = Double(UIScreen.main.brightness)
                playback.refreshPictureInPicture()
                playback.fullscreenDidAppear()
                prepareUnderstorySession()
                await checkNextEpisode()
                evaluateUpNext()
            }
            .onChange(of: model.diagnostics.duration) { _, _ in
                prepareUnderstorySession()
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
                liveChannelZapSettleTask?.cancel()
                liveChannelZapPeek = nil
                liveChannelZapPeekProgress = 0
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

    private var playbackSurface: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.ignoresSafeArea()
                if playback.mountsVideo(.fullscreen) {
                    model.engine?.surface.ignoresSafeArea()
                }
                fixturePlaybackStateProbe
                videoGestureSurface(size: geometry.size)

                if watchTogether.isActive {
                    VStack {
                        HayReelWatchTogetherPlayerChrome(store: watchTogether)
                            .padding(.top, 10)
                            .padding(.horizontal, 16)
                        Spacer()
                    }
                    .zIndex(3)
                    .allowsHitTesting(true)
                }

                if understory.isEnabled {
                    VStack {
                        Spacer()
                        HayReelUnderstoryPlayerChrome(
                            store: understory,
                            currentTime: model.diagnostics.currentTime,
                            controlsVisible: controls.isVisible && !showSettings
                        )
                        .padding(.bottom, controls.isVisible && !showSettings ? 150 : 36)
                    }
                    .zIndex(2)
                    .allowsHitTesting(false)
                }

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

                if let liveChannelZapPeek {
                    liveChannelZapPeekCard(
                        liveChannelZapPeek,
                        progress: max(liveChannelZapPeekProgress, 0.55))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                        .allowsHitTesting(false)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                        .zIndex(6)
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
            .animation(.easeOut(duration: 0.16), value: liveChannelZapPeek?.channelName)
            .animation(.easeInOut(duration: 0.25), value: showSettings)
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
                if model.source.isLive { zapFullscreenLiveChannel(offset: -1) }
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
                if model.source.isLive { zapFullscreenLiveChannel(offset: 1) }
                else {
                    Task { await model.skip(by: 10) }
                }
            } label: { playerIcon(model.source.isLive ? "forward.end.fill" : "goforward.10", size: 28).frame(width: 64, height: 64) }
            .accessibilityLabel(model.source.isLive ? "Next channel" : "Forward 10 seconds")
        }
    }

    private func liveChannelZapPeekCard(
        _ peek: HayReelLiveTVPresentation.ChannelZapPeek,
        progress: Double
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(peek.direction.eyebrow)
                .font(.caption2.weight(.heavy))
                .tracking(0.8)
                .foregroundStyle(.white.opacity(0.85))
            Text(peek.channelName)
                .font(.title3.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(1)
            Text(peek.subtitle)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(2)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.22))
                    Capsule()
                        .fill(.white)
                        .frame(width: max(4, geo.size.width * min(1, max(0, progress))))
                }
            }
            .frame(height: 3)
            .accessibilityHidden(true)
        }
        .padding(16)
        .frame(maxWidth: 340, alignment: .leading)
        .background(.black.opacity(0.74), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(.white.opacity(0.18), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(peek.accessibilityLabel)
        .accessibilityIdentifier("player.live.zapPeek")
    }

    private func zapFullscreenLiveChannel(offset: Int) {
        guard let before = playback.currentLiveChannel else { return }
        let direction = HayReelLiveTVPresentation.ChannelZapPeek.Direction(offset: offset)
        if offset < 0 {
            playback.previousLiveChannel()
        } else {
            playback.nextLiveChannel()
        }
        Task { @MainActor in
            await Task.yield()
            guard let tuned = playback.currentLiveChannel,
                  tuned.id != before.id || tuned.providerID != before.providerID else {
                clearFullscreenLiveZapPeek(animated: true)
                return
            }
            let programs = playback.liveProgramSurface?.programs(for: tuned) ?? []
            presentFullscreenLiveZapSettle(
                HayReelLiveTVPresentation.channelZapSettledPeek(
                    channel: tuned,
                    programs: programs,
                    direction: direction,
                    at: .now))
        }
    }

    private func presentFullscreenLiveZapSettle(_ peek: HayReelLiveTVPresentation.ChannelZapPeek) {
        liveChannelZapSettleTask?.cancel()
        withAnimation(.easeOut(duration: 0.16)) {
            liveChannelZapPeek = peek
            liveChannelZapPeekProgress = 1
        }
        liveChannelZapSettleTask = Task { @MainActor in
            try? await Task.sleep(
                for: .seconds(HayReelLiveTVPresentation.channelZapSettleSeconds))
            guard !Task.isCancelled else { return }
            clearFullscreenLiveZapPeek(animated: true)
        }
    }

    private func clearFullscreenLiveZapPeek(animated: Bool) {
        liveChannelZapSettleTask?.cancel()
        if animated {
            withAnimation(.easeIn(duration: 0.18)) {
                liveChannelZapPeek = nil
                liveChannelZapPeekProgress = 0
            }
        } else {
            liveChannelZapPeek = nil
            liveChannelZapPeekProgress = 0
        }
    }

    private func updateFullscreenLiveZapPeek(translationY: Double) {
        guard let current = playback.currentLiveChannel else {
            clearFullscreenLiveZapPeek(animated: false)
            return
        }
        let progress = HayReelLiveTVPresentation.channelZapDragProgress(translationY: translationY)
        guard progress > 0.22 else {
            clearFullscreenLiveZapPeek(animated: false)
            return
        }
        let offset = translationY < 0 ? 1 : -1
        liveChannelZapSettleTask?.cancel()
        liveChannelZapPeekProgress = progress
        liveChannelZapPeek = HayReelLiveTVPresentation.channelZapPeek(
            offset: offset,
            current: current,
            channels: playback.liveChannels,
            programs: { playback.liveProgramSurface?.programs(for: $0) ?? [] },
            at: .now)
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

            // Title / Live ON NOW chrome, with the episode line underneath for TV.
            Group {
                if model.source.isLive {
                    liveFullscreenWatchHUD
                } else {
                    let currentItem = model.mediaItem ?? playback.currentItem
                    VStack(alignment: .leading, spacing: 3) {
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

    /// LIVE badge + channel + ON NOW title/remaining + progress from the program surface.
    @ViewBuilder
    private var liveFullscreenWatchHUD: some View {
        if let channel = playback.currentLiveChannel {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                let hud = HayReelLiveTVPresentation.watchHUD(
                    channel: channel,
                    surface: playback.liveProgramSurface,
                    at: context.date)
                VStack(alignment: .leading, spacing: 6) {
                    Text("LIVE")
                        .font(.caption2.weight(.bold))
                        .tracking(1.2)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.red, in: Capsule())
                    Text(hud.channelName)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    Text(hud.subtitle)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(2)
                    if let progress = hud.progress {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.white.opacity(0.25))
                                Capsule()
                                    .fill(.white)
                                    .frame(width: max(4, geo.size.width * progress))
                            }
                        }
                        .frame(height: 4)
                        .accessibilityHidden(true)
                    }
                    if let upNext = hud.upNextCaption {
                        Text(upNext)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.75))
                            .lineLimit(2)
                    }
                    if let then = hud.thenCaption {
                        Text(then)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.65))
                            .lineLimit(2)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(hud.accessibilityLabel)
                .accessibilityIdentifier("player.live.watchHUD")
            }
        } else {
            VStack(alignment: .leading, spacing: 3) {
                Text("LIVE")
                    .font(.caption2.weight(.bold))
                    .tracking(1.2)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.red, in: Capsule())
                Text(playback.title ?? "Live TV")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
            }
        }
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

    private func prepareUnderstorySession() {
        guard let item = model.mediaItem ?? playback.currentItem else { return }
        let duration = model.diagnostics.duration > 0
            ? model.diagnostics.duration
            : TimeInterval((item.runtimeMinutes ?? 90) * 60)
        if understory.session?.mediaID == item.id,
           abs((understory.session?.durationSeconds ?? 0) - duration) < 1 {
            return
        }
        understory.prepare(for: item, durationSeconds: duration)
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

    private func publishWatchTogetherSyncIfNeeded(force: Bool = false) {
        guard watchTogether.role == .host, watchTogether.isActive, !applyingWatchTogetherSync else { return }
        guard let mediaID = model.mediaItem?.id ?? playback.currentItem?.id else { return }
        if force {
            watchTogether.publishSync(
                mediaID: mediaID,
                position: model.diagnostics.currentTime,
                isPlaying: model.isPlaying,
                rate: model.playbackSpeed)
            return
        }
        watchTogether.publishSync(
            mediaID: mediaID,
            position: model.diagnostics.currentTime,
            isPlaying: model.isPlaying,
            rate: model.playbackSpeed)
    }

    private func applyPendingWatchTogetherSync() async {
        guard watchTogether.role == .guest, !applyingWatchTogetherSync else { return }
        guard let remote = watchTogether.consumePendingGuestSync() else { return }
        let localMediaID = model.mediaItem?.id ?? playback.currentItem?.id
        let should = HayReelWatchTogetherPresentation.shouldApply(
            remote: remote,
            localPosition: model.diagnostics.currentTime,
            localPlaying: model.isPlaying,
            localMediaID: localMediaID)
        guard should else { return }
        applyingWatchTogetherSync = true
        defer { applyingWatchTogetherSync = false }
        let target = remote.estimatedPosition()
        if abs(target - model.diagnostics.currentTime) > HayReelWatchTogetherPresentation.positionTolerance {
            await model.seek(to: target)
        }
        if remote.isPlaying {
            model.play()
        } else {
            model.pause()
        }
        if abs(model.playbackSpeed - remote.rate) > 0.01 {
            model.setPlaybackSpeed(remote.rate)
        }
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
            if model.source.isLive {
                // Live TV: vertical swipe peeks / zaps channels; brightness stays on VOD.
                if abs(value.translation.width) >= 12
                    && abs(value.translation.width) >= abs(value.translation.height) {
                    clearFullscreenLiveZapPeek(animated: false)
                    adjustmentRejected = true
                    return
                }
                controls.setVerticalDragging(true)
                updateFullscreenLiveZapPeek(translationY: Double(value.translation.height))
                return
            }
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
        }.onEnded { value in
            if model.source.isLive {
                let wasDragging = controls.isVerticalDragging
                if wasDragging { controls.setVerticalDragging(false) }
                adjustmentRejected = false
                if wasDragging,
                   abs(value.translation.height) > abs(value.translation.width),
                   let offset = HayReelLiveTVPresentation.channelZapOffset(
                    translationY: Double(value.translation.height)) {
                    controls.activity()
                    zapFullscreenLiveChannel(offset: offset)
                } else {
                    clearFullscreenLiveZapPeek(animated: true)
                }
                return
            }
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
    @Environment(HayReelUnderstoryStore.self) private var understory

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
            sectionHeader("UNDERSTORY")
            Toggle(isOn: Binding(
                get: { understory.preferences.isEnabled },
                set: { understory.setEnabled($0) }
            )) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Story captions")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    Text(understory.preferences.isEnabled
                         ? "On · \(understory.preferences.density.title.lowercased()) · \(understory.visibleCueCount) cues"
                         : "Contextual cards during playback")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.65))
                }
            }
            .tint(KyroTheme.accent)

            Toggle(isOn: Binding(
                get: { understory.preferences.spoilerSafe },
                set: { value in understory.updatePreferences { $0.spoilerSafe = value } }
            )) {
                Text("Spoiler-safe Understory")
                    .font(.subheadline)
                    .foregroundStyle(.white)
            }
            .tint(KyroTheme.accent)
            .disabled(!understory.preferences.isEnabled)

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
