import SwiftUI
import AVKit
import UIKit
import Observation

struct CubbieStreamRootView: View {
    @State private var model = AppViewModel()
    @State private var playback = PlaybackCoordinator()
    @State private var iptv = IPTVService()
    @State private var miniPlayerCenter: CGPoint?
    @State private var startupFinished = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var hasHomeContent: Bool {
        let service = model.libraryService
        return !service.featuredItems.isEmpty || !service.discoveryRows.isEmpty ||
               !service.movies.isEmpty || !service.shows.isEmpty
    }

    private var showsStartup: Bool {
        model.libraryService.isAuthenticated && !startupFinished && !hasHomeContent
    }

    var body: some View {
        Group {
        if model.libraryService.isAuthenticated {
        TabView(selection: $model.selectedTab) {
            ForEach(AppTab.allCases) { tab in
                NavigationStack { destination(for: tab).navigationTitle(tab.rawValue).toolbarTitleDisplayMode(.large) }
                    .tabItem { Label(tab.rawValue, systemImage: tab.icon) }.tag(tab)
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
        }
        } else {
            ConnectionView(model: model)
        }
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
            if !authenticated { playback.close() }
        }
        .onChange(of: model.libraryService.artworkScope) { old, new in
#if DEBUG || ARTWORK_DIAGNOSTICS
            ArtworkDiagnostics.recordFlash("scope-changed from=\(ArtworkDiagnostics.token(old)) to=\(ArtworkDiagnostics.token(new))")
#endif
            ArtworkDecoding.clearCache()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .inactive { playback.prepareForAutomaticPictureInPicture() }
            if phase == .background { playback.checkpointProgress() }
#if DEBUG || ARTWORK_DIAGNOSTICS
            ArtworkDiagnostics.recordFlash("scene phase=\(String(describing: phase)) \(ArtworkCacheMonitor.summary())")
#endif
        }
        .task {
            await model.libraryService.restoreSavedSessionIfNeeded()
            startupFinished = true
        }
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
        case .home: HomeView(model: model)
        case .movies: MediaGridView(title: "Movies", items: model.libraryService.movies, service: model.libraryService)
        case .shows: MediaGridView(title: "TV Shows", items: model.libraryService.shows, service: model.libraryService)
        case .live: LiveTVView(service: iptv)
        case .search: SearchView(model: model)
        case .settings: SettingsView(model: model)
        }
    }
}

struct HomeView: View {
    let model: AppViewModel
    private var service: LibraryService { model.libraryService }
    @State private var trending = TrendingModel()
    /// The one navigation state for everything Home can open. Rows report taps; this view alone
    /// owns the destination, outside the lazy stack, so a tap is never lost to a destination that
    /// was not loaded and a rapid second tap cannot push a second screen.
    @State private var selection: HomeSelection?
    @Environment(\.scenePhase) private var scenePhase

    private func select(_ new: HomeSelection) {
        guard let next = HomeNavigation.select(new, current: selection) else { return }
        if case .library(let item) = next { ArtworkPrefetch.warmHero(for: item, service: service) }
        selection = next
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 30) {
                    if !service.featuredItems.isEmpty {
                        FeaturedCarousel(items: service.featuredItems, service: service,
                                         isActive: model.selectedTab == .home, onSelect: select)
                    } else if service.isLoading {
                        KyroWordmark()
                            .frame(maxWidth: .infinity, minHeight: 250)
                            .padding(.top, 80)
                            .accessibilityLabel("Loading your library")
                    } else {
                        VStack(spacing: 14) {
                            EmptyState(title: "Your library is empty", message: service.errorMessage ?? "Refresh your library to check for media.", icon: "film.stack")
                            Button("Refresh library", action: model.connect).buttonStyle(.borderedProminent)
                        }.padding(.horizontal, 20).padding(.top, 80)
                    }
                    // Featured, Continue Watching, the two trending rows, then the library rows.
                    // Everything but the trending rows comes from the active server's library.
                    let rows = service.discoveryRows.filter { $0.kind != .nextUp }
                    ForEach(rows.filter { $0.kind == .continueWatching }) { row in
                        DiscoveryContentRow(row: row, service: service, onSelect: select)
                    }
                    TopTenRow(kind: .movie, titles: trending.movies, onSelect: select)
                    TopTenRow(kind: .tv, titles: trending.shows, onSelect: select)
                    ForEach(rows.filter { $0.kind != .continueWatching }) { row in
                        DiscoveryContentRow(row: row, service: service, onSelect: select)
                    }
                    if service.discoveryRows.isEmpty && service.isLoading && !service.featuredItems.isEmpty {
                        ProgressView("Finding more to watch…").frame(maxWidth: .infinity)
                    }
                }.padding(.bottom, 30)
            }
            .ignoresSafeArea(edges: .top)
            homeToolbar
        }
        .background(AppPalette.background)
        .scrollIndicators(.hidden)
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $selection) { selected in
            switch selected {
            case .library(let item): MediaDetailView(item: item, service: service)
            case .trending(let title): TrendingDetailView(title: title, service: service)
            }
        }
        // Trending is global, so it loads once per foreground; the model refreshes only when its
        // cached lists are older than six hours.
        .task(id: "\(service.isAuthenticated)|\(scenePhase == .active)") {
            guard service.isAuthenticated, scenePhase == .active else { return }
            await trending.load()
        }
    }

    /// Floating profile/settings controls that sit over the featured artwork
    /// without adding a solid header bar above it.
    private var homeToolbar: some View {
        HStack(spacing: 12) {
            Button { model.selectedTab = .settings } label: {
                Image(systemName: "person.crop.circle")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().stroke(.white.opacity(0.18), lineWidth: 1))
            }
            .accessibilityLabel("Profile")
            Button { model.selectedTab = .settings } label: {
                Image(systemName: "gearshape")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().stroke(.white.opacity(0.18), lineWidth: 1))
            }
            .accessibilityLabel("Settings")
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }
}

struct MediaGridView: View {
    let title: String; let items: [MediaItem]; let service: LibraryService
    @State private var sort: LibrarySort = .title
    @State private var genre = "All genres"
    @State private var watchFilter: LibraryWatchFilter = .all
    private var kind: MediaKind { title == "Movies" ? .movie : .series }
    private var total: Int { kind == .movie ? service.movieTotal : service.showTotal }
    private var isLoadingMore: Bool { kind == .movie ? service.isLoadingMoreMovies : service.isLoadingMoreShows }
    private var queryKey: String { "\(sort.rawValue)|\(genre)|\(watchFilter.rawValue)" }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                LibraryHeading(title: title, count: total)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Menu {
                            Picker("Sort", selection: $sort) {
                                ForEach(LibrarySort.allCases) { option in Text(option.rawValue).tag(option) }
                            }
                        } label: { FilterPill(title: sort.rawValue, icon: "arrow.up.arrow.down") }
                        if kind == .movie {
                            Menu {
                                Button("All genres") { genre = "All genres" }
                                ForEach(service.availableMovieGenres, id: \.self) { option in
                                    Button(option) { genre = option }
                                }
                            } label: { FilterPill(title: genre, icon: "square.grid.2x2") }
                        }
                        Menu {
                            Picker("Watched", selection: $watchFilter) {
                                ForEach(LibraryWatchFilter.allCases) { option in Text(option.rawValue).tag(option) }
                            }
                        } label: { FilterPill(title: watchFilter.rawValue, icon: "eye") }
                    }
                }
                if items.isEmpty {
                    if service.isLoading || isLoadingMore {
                        ProgressView("Loading \(title.lowercased())…").frame(maxWidth: .infinity, minHeight: 220)
                    } else {
                        EmptyState(title: "Nothing here yet", message: service.errorMessage ?? "Try another filter or refresh your library.", icon: "rectangle.stack")
                    }
                } else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 24) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            MediaCard(item: item, service: service)
                                .onAppear {
                                    ArtworkPrefetch.prefetch(
                                        items: items, around: index, service: service,
                                        wide: false, targetPixelWidth: 480)
                                    if item.id == items.last?.id && items.count < total {
                                        Task { await loadNext() }
                                    }
                                }
                        }
                    }
                    if isLoadingMore { ProgressView().frame(maxWidth: .infinity) }
                }
            }.padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 30)
        }
        .id(queryKey)
        .background(AppPalette.background)
        .scrollIndicators(.hidden)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: queryKey) {
            await service.loadLibraryPage(kind: kind, sort: sort, genre: genre == "All genres" ? nil : genre,
                                          watchFilter: watchFilter, reset: true)
        }
        .onChange(of: service.isLoading) { _, loading in
            if !loading && queryKey != "Title|All genres|All" {
                Task {
                    await service.loadLibraryPage(kind: kind, sort: sort,
                                                  genre: genre == "All genres" ? nil : genre,
                                                  watchFilter: watchFilter, reset: true)
                }
            }
        }
    }

    private func loadNext() async {
        await service.loadLibraryPage(kind: kind, sort: sort, genre: genre == "All genres" ? nil : genre,
                                      watchFilter: watchFilter, reset: false)
    }
}

struct SearchView: View {
    let model: AppViewModel
    @State private var query = ""
    @State private var results: [MediaItem] = []
    @State private var total = 0
    @State private var isSearching = false
    @State private var isLoadingMore = false
    @State private var searchError: String?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                LibraryHeading(title: "Search", count: query.isEmpty ? nil : total)
                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass").foregroundStyle(KyroTheme.highlight)
                    TextField("Search movies and shows", text: $query)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .accessibilityLabel("Clear search")
                    }
                }
                .padding(16).background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 16))
                if isSearching && results.isEmpty {
                    ProgressView("Searching your library…").frame(maxWidth: .infinity, minHeight: 220)
                } else if results.isEmpty {
                    EmptyState(title: query.isEmpty ? "Find your next watch" : "No matches",
                               message: searchError ?? (query.isEmpty ? "Search your movies and TV shows." : "Try a different title."),
                               icon: "magnifyingglass")
                } else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 24) {
                        ForEach(Array(results.enumerated()), id: \.element.id) { index, item in
                            MediaCard(item: item, service: model.libraryService)
                                .onAppear {
                                    ArtworkPrefetch.prefetch(
                                        items: results, around: index, service: model.libraryService,
                                        wide: false, targetPixelWidth: 480)
                                    if item.id == results.last?.id && results.count < total {
                                        Task { await loadMore() }
                                    }
                                }
                        }
                    }
                    if isLoadingMore { ProgressView().frame(maxWidth: .infinity) }
                }
            }.padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 30)
        }
        .background(AppPalette.background)
        .scrollIndicators(.hidden)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: query) {
            results = []; total = 0; searchError = nil
            let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !term.isEmpty else { isSearching = false; return }
            isSearching = true
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            do {
                let page = try await model.libraryService.search(query: term)
                guard !Task.isCancelled else { return }
                results = page.items; total = page.totalCount
            } catch {
                if !Task.isCancelled { searchError = error.localizedDescription }
            }
            isSearching = false
        }
    }

    private func loadMore() async {
        guard !isLoadingMore, results.count < total, !query.isEmpty else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let start = results.count
        do {
            let page = try await model.libraryService.search(query: term, startIndex: start)
            guard term == query.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
            results += page.items; total = page.totalCount
        } catch { searchError = error.localizedDescription }
    }
}

struct SettingsView: View {
    @Bindable var model: AppViewModel
    @Environment(PlaybackCoordinator.self) private var playback
    @State private var simkl = SimklSettings()
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                LibraryHeading(title: "Settings", count: nil)
            VStack(alignment: .leading, spacing: 14) {
                    Label("CONNECTED TO SILO", systemImage: "checkmark.circle.fill")
                        .font(.caption.bold()).foregroundStyle(KyroTheme.highlight)
                    Text(model.libraryService.serverInfo?.serverName ?? "Silo").font(.title2.bold())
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
                VStack(alignment: .leading, spacing: 10) {
                    Label("PLAYBACK", systemImage: "play.rectangle.fill")
                        .font(.caption.bold()).foregroundStyle(KyroTheme.highlight)
                    Text("Powered by AetherEngine").font(.headline)
                    Text("One playback session follows you between fullscreen, the mini-player, and Picture in Picture.")
                        .font(.subheadline).foregroundStyle(.white.opacity(0.65))
                }
                .padding(20).frame(maxWidth: .infinity, alignment: .leading)
                .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 22))
                simklSection
                aboutSection
#if DEBUG || ARTWORK_DIAGNOSTICS
                NavigationLink {
                    ArtworkDiagnosticsView()
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("ARTWORK DIAGNOSTICS", systemImage: "waveform.badge.magnifyingglass")
                            .font(.caption.bold()).foregroundStyle(KyroTheme.highlight)
                        Text("Capture on-device artwork timing for Feather installs. Temporary debug tool.")
                            .font(.subheadline).foregroundStyle(.white.opacity(0.65))
                            .multilineTextAlignment(.leading)
                    }
                    .padding(20).frame(maxWidth: .infinity, alignment: .leading)
                    .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 22))
                }
                .buttonStyle(.plain)
#endif
                if let error = model.libraryService.errorMessage {
                    Text(error).font(.subheadline).foregroundStyle(.red)
                }
                Button(role: .destructive) { playback.close(); model.libraryService.logout() } label: {
                    Label("Log out", systemImage: "rectangle.portrait.and.arrow.right")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(.bordered)
            }.padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 30)
        }
        .background(AppPalette.background)
        .scrollIndicators(.hidden)
        .toolbar(.hidden, for: .navigationBar)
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
                Text("Unavailable in this build. Simkl requires a registered app for sign-in and for its lists, and Kyro has not been registered yet.")
                    .font(.caption).foregroundStyle(.white.opacity(0.6))
            }
            Text("Kyro does not sync your viewing history or send your library to Simkl.")
                .font(.caption).foregroundStyle(.white.opacity(0.6))
        }
        .padding(20).frame(maxWidth: .infinity, alignment: .leading)
        .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 22))
    }
}

extension SettingsView {
    /// TMDB's required attribution notice. The text is TMDB's own wording from its API terms.
    fileprivate var aboutSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("ABOUT", systemImage: "info.circle")
                .font(.caption.bold()).foregroundStyle(KyroTheme.highlight)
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

struct ConnectionView: View {
    let model: AppViewModel
    @State private var username = ""
    @State private var password = ""
    @State private var server = "https://jellyfin.jmargocubs.us"
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                VStack(alignment: .leading, spacing: 12) {
                    KyroWordmark()
                    Text("Your Silo library, ready to watch.")
                        .font(.title3).foregroundStyle(.white.opacity(0.7))
                }.padding(.top, 64)
                VStack(alignment: .leading, spacing: 16) {
                    Text("CONNECT TO SILO").font(KyroTheme.TypeScale.eyebrow).tracking(2).foregroundStyle(KyroTheme.highlight)
                    TextField("Jellyfin server URL", text: $server)
                        .textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .padding(14).background(AppPalette.background, in: RoundedRectangle(cornerRadius: 12))
                    TextField("Username", text: $username)
                        .textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .padding(14).background(AppPalette.background, in: RoundedRectangle(cornerRadius: 12))
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .padding(14).background(AppPalette.background, in: RoundedRectangle(cornerRadius: 12))
                    Button {
                        if let url = URL(string: server) { model.libraryService.serverURL = url }
                        Task { await model.libraryService.login(username: username, password: password) }
                    } label: {
                        HStack {
                            Spacer()
                            if model.libraryService.isLoading { ProgressView().tint(KyroTheme.textPrimary) }
                            Text(model.libraryService.isLoading ? "Connecting…" : "Sign in")
                            Spacer()
                        }
                        .font(.headline).foregroundStyle(KyroTheme.textPrimary)
                        .padding(16).background(AppPalette.accent, in: RoundedRectangle(cornerRadius: 12))
                    }
                    .disabled(username.isEmpty || password.isEmpty || model.libraryService.isLoading)
                    .opacity(username.isEmpty || password.isEmpty ? 0.5 : 1)
                    if let error = model.libraryService.errorMessage {
                        Text(error).font(.subheadline).foregroundStyle(.red)
                    }
                }
                .padding(20).background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 22))
            }.padding(.horizontal, 22).padding(.bottom, 32)
        }
        .background(AppPalette.background)
        .onAppear { server = model.libraryService.serverURL.absoluteString }
    }
}

enum AppPalette {
    static let background = KyroTheme.background
    static let surface = KyroTheme.surface
    static let accent = KyroTheme.accent
}

private struct LibraryHeading: View {
    let title: String
    let count: Int?
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("YOUR LIBRARY").font(KyroTheme.TypeScale.eyebrow).tracking(2).foregroundStyle(KyroTheme.highlight)
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.largeTitle.bold())
                Spacer()
                if let count { Text("\(count) titles").font(.caption).foregroundStyle(.white.opacity(0.55)) }
            }
        }
    }
}

private struct FilterPill: View {
    let title: String
    let icon: String
    var body: some View {
        Label(title, systemImage: icon)
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(AppPalette.surface, in: Capsule())
            .overlay(Capsule().stroke(KyroTheme.surfaceBorder))
    }
}

private struct DiscoveryContentRow: View {
    let row: DiscoveryRow
    let service: LibraryService
    let onSelect: (HomeSelection) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(row.kind.rawValue).font(.title2.bold())
                Spacer()
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.white.opacity(0.4))
            }.padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(Array(row.items.enumerated()), id: \.element.id) { index, item in
                        DiscoveryCard(item: item, service: service, showsProgress: row.kind == .continueWatching) {
                            onSelect(.library(item))
                        }
                        .onAppear {
                            ArtworkPrefetch.prefetch(
                                items: row.items, around: index, service: service,
                                wide: true, targetPixelWidth: 720)
                        }
                    }
                    if row.hasMore {
                        ProgressView()
                            .frame(width: 50, height: 165)
                            .onAppear { Task { await service.loadMoreDiscovery(row.kind) } }
                    }
                }.padding(.horizontal, 20)
            }
        }
    }
}

private struct DiscoveryCard: View {
    let item: MediaItem
    let service: LibraryService
    let showsProgress: Bool
    let open: () -> Void
    private var progress: Double {
        guard let minutes = item.runtimeMinutes, minutes > 0 else { return 0 }
        return min(1, Double(item.resumePositionTicks) / Double(minutes * 60 * 10_000_000))
    }
    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 8) {
                ArtworkView(item: item, service: service, wide: true, targetPixelWidth: 720)
                    .frame(width: 245, height: 138).clipped()
                    .overlay(alignment: .bottom) {
                        if showsProgress && progress > 0 {
                            GeometryReader { geometry in
                                Rectangle().fill(KyroTheme.highlight)
                                    .frame(width: geometry.size.width * progress, height: 3)
                            }.frame(height: 3)
                        }
                    }
                Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(item.subtitle).font(.caption).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
            }.frame(width: 245, alignment: .leading)
        }
        .buttonStyle(.plain)
    }
}
struct MediaCard: View {
    let item: MediaItem
    let service: LibraryService

    var body: some View {
        NavigationLink(destination: MediaDetailView(item: item, service: service)) {
        VStack(alignment: .leading, spacing: 8) {
            ArtworkView(item: item, service: service)
                .aspectRatio(2 / 3, contentMode: .fit)
                .overlay(alignment: .topTrailing) {
                    if item.isPlayed {
                        Image(systemName: "checkmark.circle.fill")
                            .symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.7))
                            .padding(8).accessibilityLabel("Watched")
                    } else if let count = item.unplayedItemCount, count > 0 {
                        Text("\(count)").font(.caption.bold()).padding(7)
                            .background(KyroTheme.highlight, in: Circle()).foregroundStyle(KyroTheme.background)
                            .padding(7).accessibilityLabel("\(count) unwatched episodes")
                    }
                }
            Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(2)
            Text(item.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .buttonStyle(.plain)
        }
    }

}
struct ArtworkView: View {
    let item: MediaItem
    let service: LibraryService
    /// Wide surfaces prefer genuine wide art (backdrop/thumb); portrait cards
    /// use the poster. Low-resolution art is never stretched: decode is
    /// size-bounded and `scaledToFill` crops rather than stretches.
    var wide: Bool = false
    var targetPixelWidth: CGFloat = 480
    @State private var artwork: UIImage?
    @State private var loadedIdentity: DisplayIdentity?
    @State private var failedIdentity: DisplayIdentity?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct DisplayIdentity: Hashable {
        let itemID: String
        let requests: [ArtworkRequestKey]
    }

    var body: some View {
        let sources = wide ? ArtworkPriority.wideURLs(item) : ArtworkPriority.portraitURLs(item)
        let requests = sources.compactMap {
            ArtworkDecoding.requestKey(
                at: $0, service: service,
                targetPixelWidth: ArtworkPriority.sourcePixelWidth(for: $0, in: item, wide: wide, target: targetPixelWidth))
        }.reduce(into: [ArtworkRequestKey]()) { unique, key in
            if !unique.contains(key) { unique.append(key) }
        }
        let identity = DisplayIdentity(itemID: item.id, requests: requests)
        // Prefer decoded cache synchronously so Lazy stack recreation does not
        // flash a placeholder when the image is already warm. A new cell's
        // @State is empty, so a cache miss takes the placeholder branch.
        let cachedArtwork = requests.compactMap { ArtworkDecoding.cachedImage(for: $0) }.first
        let stateHit = loadedIdentity == identity && artwork != nil
        let visibleArtwork = cachedArtwork ?? (stateHit ? artwork : nil)
        let branch = ArtworkPaint.branch(
            cacheHit: cachedArtwork != nil,
            stateHit: stateHit,
            requestsEmpty: requests.isEmpty,
            failed: failedIdentity == identity)
#if DEBUG || ARTWORK_DIAGNOSTICS
        let paintToken = "\(branch.rawValue)|\(requests.map { "\(ArtworkDiagnostics.asset($0.url)):\($0.pixelWidth)" }.joined(separator: ","))"
#endif
        // The placeholder stays under the image and sets the size, so a fade
        // never changes layout. Only the task below animates the insertion.
        Group {
            if branch == .fallback { fallbackGradient } else { placeholderGradient }
        }
        .overlay {
            if branch == .image, let visibleArtwork {
                Image(uiImage: visibleArtwork).resizable().scaledToFill().transition(.opacity)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14))
        // A prefetch can store the bitmap after `body` read the cache and
        // before the task below starts. Adopt it now so that gap does not
        // paint a placeholder frame.
        .onAppear {
            guard cachedArtwork == nil, !stateHit,
                  let hit = requests.lazy.compactMap({ key in
                      ArtworkDecoding.cachedImage(for: key).map { (key, $0) }
                  }).first else { return }
            artwork = hit.1
            loadedIdentity = identity
            failedIdentity = nil
        }
#if DEBUG || ARTWORK_DIAGNOSTICS
        .onAppear {
            ArtworkCacheMonitor.logPaint(
                event: "paint-appear", surface: wide ? "card-wide" : "card-poster",
                mediaID: item.id, requestedWidth: Int(targetPixelWidth.rounded(.up)),
                requests: requests, branch: branch, stateHit: stateHit, cacheHit: cachedArtwork != nil,
                liveCacheHit: requests.contains { ArtworkDecoding.hasDecodedImage(for: $0) },
                raw: rawAvailability(requests), decoding: requests.contains { ArtworkDecoding.isDecoding($0) })
        }
        .onChange(of: paintToken) { _, _ in
            ArtworkCacheMonitor.logPaint(
                event: "paint-branch", surface: wide ? "card-wide" : "card-poster",
                mediaID: item.id, requestedWidth: Int(targetPixelWidth.rounded(.up)),
                requests: requests, branch: branch, stateHit: stateHit, cacheHit: cachedArtwork != nil,
                liveCacheHit: requests.contains { ArtworkDecoding.hasDecodedImage(for: $0) },
                raw: rawAvailability(requests), decoding: requests.contains { ArtworkDecoding.isDecoding($0) })
        }
#endif
        .task(id: identity) {
            if let hit = requests.lazy.compactMap({ key -> (ArtworkRequestKey, UIImage)? in
                guard let image = ArtworkDecoding.cachedImage(for: key) else { return nil }
                return (key, image)
            }).first {
#if DEBUG || ARTWORK_DIAGNOSTICS
                ArtworkDiagnostics.record("display-hit media=\(ArtworkDiagnostics.media(item.id)) kind=\(item.kind.rawValue) asset=\(ArtworkDiagnostics.asset(hit.0.url)) art=\(ArtworkDiagnostics.kind(hit.0.url)) width=\(hit.0.pixelWidth) wide=\(wide)")
#endif
                artwork = hit.1
                loadedIdentity = identity
                failedIdentity = nil
                return
            }
            guard !requests.isEmpty else {
#if DEBUG || ARTWORK_DIAGNOSTICS
                ArtworkDiagnostics.record("display-missing media=\(ArtworkDiagnostics.media(item.id)) kind=\(item.kind.rawValue) wide=\(wide) has=\(ArtworkDiagnostics.availableArt(primary: item.imageURL != nil, thumb: item.thumbURL != nil, backdrop: item.backdropURL != nil))")
#endif
                failedIdentity = identity
                return
            }
            for request in requests {
#if DEBUG || ARTWORK_DIAGNOSTICS
                ArtworkDiagnostics.record("display-wait media=\(ArtworkDiagnostics.media(item.id)) kind=\(item.kind.rawValue) asset=\(ArtworkDiagnostics.asset(request.url)) art=\(ArtworkDiagnostics.kind(request.url)) width=\(request.pixelWidth) wide=\(wide)")
#endif
                let image = await ArtworkDecoding.image(for: request, service: service)
                guard !Task.isCancelled else {
#if DEBUG || ARTWORK_DIAGNOSTICS
                    ArtworkDiagnostics.record("display-cancelled media=\(ArtworkDiagnostics.media(item.id)) asset=\(ArtworkDiagnostics.asset(request.url)) art=\(ArtworkDiagnostics.kind(request.url)) decoded=\(ArtworkDecoding.hasDecodedImage(for: request)) raw=\(service.artworkAvailability(for: request.url))")
#endif
                    return
                }
                if let image {
#if DEBUG || ARTWORK_DIAGNOSTICS
                    ArtworkDiagnostics.record("display-success media=\(ArtworkDiagnostics.media(item.id)) kind=\(item.kind.rawValue) asset=\(ArtworkDiagnostics.asset(request.url)) art=\(ArtworkDiagnostics.kind(request.url)) wide=\(wide)")
#endif
                    let fade = ArtworkReveal.fades(isNewDownload: true, reduceMotion: reduceMotion)
                    withAnimation(fade ? KyroTheme.Motion.artworkFade : nil) {
                        artwork = image
                        loadedIdentity = identity
                        failedIdentity = nil
                    }
                    return
                }
            }
            if loadedIdentity != identity {
#if DEBUG || ARTWORK_DIAGNOSTICS
                ArtworkDiagnostics.record("display-fallback media=\(ArtworkDiagnostics.media(item.id)) kind=\(item.kind.rawValue) attempts=\(requests.count) wide=\(wide)")
#endif
                failedIdentity = identity
            }
        }
    }

#if DEBUG || ARTWORK_DIAGNOSTICS
    private func rawAvailability(_ requests: [ArtworkRequestKey]) -> String {
        guard let url = requests.first?.url else { return "none" }
        return service.artworkAvailability(for: url)
    }
#endif

    /// Quiet Black Orchid placeholder while decoding. Avoids bright indigo
    /// flashes when Lazy stacks recreate cards before a cache hit lands.
    private var placeholderGradient: some View {
        LinearGradient(colors: [KyroTheme.surface.opacity(0.92), KyroTheme.background],
                       startPoint: .top, endPoint: .bottom)
    }

    /// Quiet "no artwork available" fallback after a genuine server-side miss.
    private var fallbackGradient: some View {
        LinearGradient(colors: [KyroTheme.surface.opacity(0.92), KyroTheme.background],
                       startPoint: .top, endPoint: .bottom)
            .overlay {
                Image(systemName: item.kind.icon)
                    .font(.title2)
                    .foregroundStyle(KyroTheme.textSecondary.opacity(0.35))
            }
    }
}

struct FullScreenPlaybackView: View {
    @State private var model: PlaybackViewModel
    let playback: PlaybackCoordinator
    let service: LibraryService?
    @Environment(\.scenePhase) private var scenePhase
    @State private var controls = PlayerControlState()
    @State private var selectedSettingsCategory: PlaybackSettingsCategory = .info
    @State private var showSettings = false
    @State private var isScrubbing = false
    @State private var scrubPosition: Double = 0
    @State private var seekFeedback: Int?
    @State private var feedbackTask: Task<Void, Never>?
    @State private var indicatorSide: AdjustmentSide?
    @State private var indicatorTask: Task<Void, Never>?
    @State private var adjustmentSide: AdjustmentSide?
    @State private var adjustmentStart: Double?
    @State private var adjustmentRejected = false
    @State private var brightnessSession = BrightnessSession()
    @State private var brightnessLevel = 1.0
    @State private var volumeMonitor = SystemVolumeMonitor()
    @State private var volumeLevel = 1.0
    @State private var showVolumePanel = false
    @State private var nextEpisodeItem: MediaItem?
    @State private var isPreparingNextEpisode = false
    @State private var nextEpisodeError: String?
    @State private var showEpisodePicker = false
    @State private var isPreparingEpisodeSelection = false
    @State private var toolbarExpanded = false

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

                // Visible system volume slider, opened from the top bar. It exists only while
                // open, so no invisible surface sits over the video when it is closed.
                if SystemVolumePanelPolicy.isVisible(
                    requested: showVolumePanel, controlsVisible: controls.isVisible && !showSettings,
                    isLocked: controls.isLocked
                ) {
                    volumePanel
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                        .padding(.trailing, max(geometry.safeAreaInsets.trailing, 16) + 12)
                        .transition(.opacity)
                }

                cinematicLoadingSurface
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

                // Seek feedback
                if let seekFeedback {
                    HStack(spacing: 8) {
                        Image(systemName: seekFeedback < 0 ? "gobackward.10" : "goforward.10")
                            .font(.headline.weight(.bold))
                        Text(seekFeedback < 0 ? "10 seconds" : "10 seconds")
                            .font(.headline.weight(.semibold))
                    }
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                    .background(Color.black.opacity(0.78), in: Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.2), lineWidth: 1))
                    .foregroundStyle(.white)
                    .position(x: geometry.size.width * (seekFeedback < 0 ? 0.28 : 0.72), y: geometry.size.height / 2)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
                }

                // Volume / Brightness indicator
                if let indicatorSide, geometry.size.width > geometry.size.height {
                    adjustmentIndicator(for: indicatorSide)
                        .frame(maxWidth: .infinity, maxHeight: .infinity,
                               alignment: indicatorSide == .volume ? .trailing : .leading)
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
                            selectedCategory: $selectedSettingsCategory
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
            .animation(.easeOut(duration: 0.18), value: seekFeedback)
            .animation(.easeOut(duration: 0.2), value: indicatorSide)
            .animation(.easeOut(duration: 0.2), value: showVolumePanel)
            .animation(.easeInOut(duration: 0.25), value: showSettings)
        }
        .onChange(of: model.diagnostics.currentTime) { _, newValue in
            if !isScrubbing { scrubPosition = newValue }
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
        }
        .onChange(of: model.errorMessage) { _, error in
            if error != nil { controls.setPaused(true) }
        }
        .onChange(of: isScrubbing) { _, scrubbing in
            controls.setScrubbing(scrubbing)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                OrientationController.shared.reassertIfNeeded()
                brightnessSession.begin(current: Double(UIScreen.main.brightness))
                brightnessLevel = Double(UIScreen.main.brightness)
            } else if let original = brightnessSession.end() {
                UIScreen.main.brightness = CGFloat(original)
            }
        }
        .onChange(of: volumeMonitor.level) { _, level in
            showVolumeAdjustment(level)
        }
        .onChange(of: controls.isVisible) { _, visible in
            if !visible {
                showVolumePanel = false
                controls.setHeld(false)
            }
        }
        .task {
            controls.activity()
            brightnessSession.begin(current: Double(UIScreen.main.brightness))
            brightnessLevel = Double(UIScreen.main.brightness)
            volumeMonitor.begin()
            volumeLevel = volumeMonitor.level
            playback.refreshPictureInPicture()
            playback.fullscreenDidAppear()
            await checkNextEpisode()
        }
        .onDisappear {
            controls.cancelTimer()
            feedbackTask?.cancel()
            indicatorTask?.cancel()
            volumeMonitor.end()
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
                showVolumePanel.toggle()
                // The slider reports no touch state, so the controls must not auto-hide (and
                // unmount it) under a held thumb. Closing the panel resumes auto-hide.
                controls.setHeld(showVolumePanel)
            } label: { playerIcon(showVolumePanel ? "speaker.wave.2.circle.fill" : "speaker.wave.2.fill", size: 18) }
            .accessibilityLabel(showVolumePanel ? "Hide volume" : "Show volume")

            Button {
                showSettings = false
                showVolumePanel = false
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
                    showSeekFeedback(-1)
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
                    showSeekFeedback(1)
                    Task { await model.skip(by: 10) }
                }
            } label: { playerIcon(model.source.isLive ? "forward.end.fill" : "goforward.10", size: 28).frame(width: 64, height: 64) }
            .accessibilityLabel(model.source.isLive ? "Next channel" : "Forward 10 seconds")
        }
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
                Text("Next episode unavailable: \(error)")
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
                }
            }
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
        guard let service,
              let item = model.mediaItem ?? playback.currentItem,
              item.kind == .episode else {
            nextEpisodeItem = nil
            return
        }
        if let next = await service.nextEpisode(after: item) {
            nextEpisodeItem = next
        }
    }

    private func startNextEpisode(_ next: MediaItem) {
        guard let service, !isPreparingNextEpisode else { return }
        isPreparingNextEpisode = true
        Task {
            defer { isPreparingNextEpisode = false }
            do {
                let source = try await service.playbackSource(for: next)
                playback.start(source: source, itemID: next.id, title: next.title, item: next)
            } catch {
                nextEpisodeError = error.localizedDescription
            }
        }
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
                let source = try await service.playbackSource(for: episode)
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
                    showSeekFeedback(direction)
                    Task { await model.skip(by: Double(direction * 10)) }
                }
                .exclusively(before: SpatialTapGesture().onEnded { _ in
                    guard !controls.isLocked else { return }
                    controls.toggle()
                })
            )
            .simultaneousGesture(verticalGesture(size: size))
    }

    private enum AdjustmentSide: Equatable { case brightness, volume, minimize }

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

    /// Apple's system slider with its normal thumb, so a drag that starts on the thumb
    /// always changes the output volume of the current route.
    private var volumePanel: some View {
        VStack(spacing: 10) {
            Image(systemName: volumeLevel < 0.01 ? "speaker.slash.fill" : "speaker.wave.2.fill")
            VerticalSystemVolume(length: 150)
        }
        .foregroundStyle(.white)
        .padding(.vertical, 14)
        .padding(.horizontal, 8)
        .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 16))
    }

    private func adjustmentIndicator(for side: AdjustmentSide) -> some View {
        let isVolume = side == .volume
        let level = isVolume ? volumeLevel : brightnessLevel
        return VStack(spacing: 9) {
            Image(systemName: isVolume
                  ? (level < 0.01 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                  : "sun.max.fill")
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

    /// Shows the volume indicator while the system output level changes, then fades it out
    /// on the same 1.5 s timing the brightness indicator uses after a vertical drag.
    private func showVolumeAdjustment(_ level: Double) {
        guard !controls.isLocked else { return }
        volumeLevel = min(1, max(0, level))
        // The open panel already shows the level, and its open state holds the controls up.
        if showVolumePanel && controls.isVisible { return }
        indicatorSide = .volume
        // Keep the controls up through a slider drag; a hardware-button change while they
        // are hidden leaves them hidden and shows only the indicator.
        if controls.isVisible { controls.activity() }
        indicatorTask?.cancel()
        indicatorTask = Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            if indicatorSide == .volume { indicatorSide = nil }
        }
    }

    private func showSeekFeedback(_ direction: Int) {
        feedbackTask?.cancel()
        seekFeedback = direction
        feedbackTask = Task {
            try? await Task.sleep(for: .milliseconds(850))
            guard !Task.isCancelled else { return }
            seekFeedback = nil
        }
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
                    .fill(Color.white)
                    .frame(width: max(0, width * CGFloat(progress)), height: isScrubbing ? 8 : 5)

                // Thumb appears only while dragging, as in the reference.
                if isScrubbing {
                    Circle()
                        .fill(Color.white)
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

enum PlaybackSettingsCategory: String, CaseIterable, Identifiable {
    case info = "Info"
    case stats = "Stats"
    case video = "Video"
    case audio = "Audio"
    case subtitles = "Subtitles"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .info: "info.circle"
        case .stats: "chart.xyaxis.line"
        case .video: "tv"
        case .audio: "speaker.wave.2"
        case .subtitles: "captions.bubble"
        }
    }
}

struct PlaybackSettingsPanel: View {
    @Bindable var model: PlaybackViewModel
    let playback: PlaybackCoordinator
    @Binding var selectedCategory: PlaybackSettingsCategory
    let onDismiss: () -> Void

    @State private var subtitleSize: String = "Standard"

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
                                    ? AnyShapeStyle(Color.white)
                                    : AnyShapeStyle(Color.white.opacity(0.14)),
                                in: Capsule()
                            )
                            .foregroundStyle(selectedCategory == cat ? Color.black : Color.white)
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
            infoRow("Stream Route", model.source.httpHeaders.isEmpty ? "Direct File Route" : "Authenticated Silo Route")
        }
    }

    private var statsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader("REAL-TIME PLAYBACK METRICS")
            infoRow("Playback State", model.diagnostics.state.label)
            infoRow("Current Position", PlayerTimeFormatter.formatElapsed(model.diagnostics.currentTime))
            infoRow("Duration", PlayerTimeFormatter.formatElapsed(model.diagnostics.duration))
            infoRow("Buffered", String(format: "%.1f seconds", model.diagnostics.bufferedDuration))
            infoRow("Buffer Health", model.diagnostics.isLikelyToKeepUp ? "Optimal" : "Buffering")
            infoRow("Stall Count", "\(model.diagnostics.stallCount)")
            infoRow("Bitrate", (model.engine?.streamBitrate ?? 0) > 0 ? "\((model.engine?.streamBitrate ?? 0) / 1000) kbps" : "Dynamic / VBR")
            infoRow("Decoder", model.engine?.decoderInfo ?? "AetherEngine")
            infoRow("Dropped Frames", model.engine?.droppedFrames.map(String.init) ?? "0 (Hardware VideoToolbox)")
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
            infoRow("Decoder Pipeline", model.engine?.decoderInfo ?? "Hardware")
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
                        ? AnyShapeStyle(Color.white)
                        : AnyShapeStyle(Color.white.opacity(0.12)),
                    in: RoundedRectangle(cornerRadius: 12)
                )
                .foregroundStyle(model.currentGravity == gravity ? Color.black : Color.white)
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
                        ? AnyShapeStyle(Color.white)
                        : AnyShapeStyle(Color.white.opacity(0.12)),
                    in: RoundedRectangle(cornerRadius: 10)
                )
                .foregroundStyle(isSelected ? Color.black : Color.white)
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
                                    .foregroundStyle(.cyan)
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            isSelected ? Color.white.opacity(0.14) : Color.white.opacity(0.06),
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
                            .foregroundStyle(.cyan)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    isOff ? Color.white.opacity(0.14) : Color.white.opacity(0.06),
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
                                    .foregroundStyle(.cyan)
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            isSelected ? Color.white.opacity(0.14) : Color.white.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 14)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            sectionHeader("APPEARANCE")
            HStack(spacing: 8) {
                ForEach(["Standard", "Large", "Extra Large"], id: \.self) { size in
                    Button {
                        subtitleSize = size
                    } label: {
                        Text(size)
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(
                                subtitleSize == size ? Color.white : Color.white.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 10)
                            )
                            .foregroundStyle(subtitleSize == size ? Color.black : Color.white)
                    }
                }
            }

            infoRow("Subtitle Sync", "0.0s (Embedded Stream Alignment)")
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.caption2.weight(.bold))
            .tracking(1.2)
            .foregroundStyle(.cyan)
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
        let resumeSeconds = mediaItem.flatMap {
            PlaybackResumePolicy.seconds(ticks: $0.resumePositionTicks,
                                         runtimeMinutes: $0.runtimeMinutes, isPlayed: $0.isPlayed)
        }
        var selectedEngine: (any StreamPlaybackEngine)?
        do {
            let selected = try AetherPlaybackEngine()
            selectedEngine = selected
            engine = selected
            selected.volume = Float(volumeLevel)
            selected.videoGravity = currentGravity
            if currentSpeed != 1.0 { selected.playbackSpeed = currentSpeed }
            selected.onDiagnosticsChanged = { [weak self] updated in
                guard let self, !self.isTerminated, self.engine === selected else { return }
                self.apply(updated, audioOnly: selected.isAudioOnlyBackend)
            }
            try await selected.load(source, startPosition: resumeSeconds)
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
