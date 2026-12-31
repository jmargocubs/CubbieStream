import SwiftUI

// HayReel Movies / TV Shows tab: Recommended shelves, browse grid, collections.
// Product behavior over UnifiedLibraryRuntime — original HayReel chrome and layout.

struct MoviesTabView: View {
    let runtime: UnifiedLibraryRuntime
    let onAddSource: () -> Void
    @Binding var mode: MoviesMode
    let onDockVisibility: (Bool) -> Void
    let onScrollRange: (TabDockScrollRange) -> Void
    var isTelevision = false
    @State private var televisionFeeds: [TelevisionFeed] = []
    @State private var query = MoviesBrowseQuery()
    @State private var search = ""
    @State private var showsSearch = false
    @State private var movieCount: Int?
    @State private var discovery: MoviesDiscovery?
    @State private var discoveryError = false
    @State private var trending: MoviesShelf?
    @State private var trendIDs: [String] = []
    @State private var trendsFetchedAt: Date?
    @State private var retry = 0
    @State private var collections: [MovieCollectionRoute] = []
    @State private var collectionLoadID: String?
    @State private var completedTVCollectionsKey: String?
    @State private var collectionError = false
    @FocusState private var searchFocused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(PlaybackCoordinator.self) private var playback
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var usesNativeDock: Bool { TabDockAvailability.isSupported(sizeClass) }

    private var dockScrollRange: ((TabDockScrollRange) -> Void)? {
        usesNativeDock ? onScrollRange : nil
    }

    private var collectionProviders: [UnifiedProviderID] {
        runtime.providers.map(\.id).filter { runtime.movieCollectionProviders.contains($0) }
    }
    private var collectionsKey: String { "\(runtime.catalogGeneration)|\(collectionProviders)|\(retry)" }

    var body: some View {
        Group {
            switch mode {
            case .recommended:
                recommended
            case .collections:
                ScrollView {
                    VStack(alignment: .leading, spacing: HayReelMetrics.spacing) {
                        header
                        if collectionProviders.isEmpty {
                            HayReelEmptyStateView(icon: "square.stack", title: "No collections available",
                                                  subtitle: "Collections appear when a connected source provides them.")
                                .frame(minHeight: 280)
                        } else {
                            collectionGrid.padding(.horizontal, HayReelMetrics.padding)
                        }
                    }
                    .tabDockScrollContent(enabled: usesNativeDock)
                }
                .reportsTabDockScrollRange(dockScrollRange)
                .refreshable { retry &+= 1; await refreshCatalog() }
                .task(id: collectionsKey) { await loadCollections(key: collectionsKey) }
            case .browse:
                MoviesGridPage(runtime: runtime, query: query, onRefresh: refreshCatalog,
                               onAddSource: onAddSource, onDockScrollRange: dockScrollRange,
                               isTelevision: isTelevision) { genres in
                    header
                    filters(genres: genres)
                }
            }
        }
        .background(HayReelColor.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !usesNativeDock {
                MoviesModeSelector(mode: $mode, libraryTitle: libraryTitle)
                    .padding(.horizontal, HayReelMetrics.padding)
            }
        }
        .kyroBottomClearance(base: 4)
        .onAppear { onDockVisibility(true) }
        .onDisappear { onDockVisibility(false) }
        .onChange(of: mode) { _, option in
            if option != .browse { closeSearch() }
        }
        .navigationDestination(for: MovieDetailRoute.self) { route in
            if route.movie.kind == .series {
                UnifiedSeriesDetailView(series: route.movie, runtime: runtime, initialEpisode: route.episode)
            } else if route.movie.kind == .episode {
                UnifiedMediaDetailView(item: route.movie, runtime: runtime)
            } else {
                MovieCinematicDetailView(movie: route.movie, runtime: runtime, autoplayResume: route.autoplayResume)
            }
        }
        .navigationDestination(for: MovieCollectionRoute.self) { collection in
            MovieCollectionPage(route: collection, runtime: runtime, isTelevision: isTelevision)
        }
        .navigationDestination(for: MovieShelfRoute.self) { route in
            MoviesGridPage(runtime: runtime, query: route.query, onRefresh: refreshCatalog,
                           isTelevision: isTelevision) { _ in
                EmptyView()
            }
            .navigationTitle(route.title).navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
        }
        .navigationDestination(for: TelevisionFeed.Kind.self) { kind in
            TelevisionEpisodeShelfPage(kind: kind, entries: televisionFeeds.first { $0.kind == kind }?.entries ?? [],
                                       runtime: runtime)
        }
        .task(id: runtime.catalogGeneration) {
            let count = if isTelevision { try? await runtime.seriesDiscovery().totalCount }
                else { try? await runtime.movieCount() }
            if !Task.isCancelled { movieCount = count }
        }
        .onChange(of: playback.presentation) { previous, current in
            if previous == .fullscreen && current != .fullscreen { retry &+= 1 }
        }
    }

    private var recommended: some View {
        GeometryReader { geometry in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 0) {
                    header
                    if !recommendedShelves.isEmpty || !televisionFeeds.isEmpty {
                        LazyVStack(spacing: HayReelMetrics.largePadding) {
                            if isTelevision {
                                ForEach(televisionFeeds.filter { $0.kind != .recent }) { feed in
                                    TelevisionEpisodeShelf(feed: feed, runtime: runtime)
                                }
                            }
                            ForEach(recommendedShelves) { shelf in
                                MovieShelfRow(shelf: shelf, runtime: runtime, viewportWidth: geometry.size.width)
                                if isTelevision, shelf.query.shelf == .added,
                                   let recent = televisionFeeds.first(where: { $0.kind == .recent }) {
                                    TelevisionEpisodeShelf(feed: recent, runtime: runtime)
                                }
                            }
                            if isTelevision, !recommendedShelves.contains(where: { $0.query.shelf == .added }),
                               let recent = televisionFeeds.first(where: { $0.kind == .recent }) {
                                TelevisionEpisodeShelf(feed: recent, runtime: runtime)
                            }
                        }
                        .padding(.bottom, HayReelMetrics.largePadding)
                    } else if discoveryError {
                        HayReelErrorView(message: isTelevision ? "Couldn’t read TV recommendations." : "Couldn’t read movie recommendations.",
                                         onRetry: { retry &+= 1 })
                            .frame(minHeight: 280)
                    } else if discovery == nil || runtime.isPreparing {
                        HayReelPosterRowsSkeleton(leadingStillRow: true)
                    } else {
                        VStack(spacing: HayReelMetrics.smallPadding) {
                            HayReelEmptyStateView(icon: isTelevision ? "tv" : "film",
                                                  title: discovery?.totalCount == 0
                                                  ? (isTelevision ? "No shows available" : "No movies available")
                                                  : "No discovery shelves yet",
                                                  subtitle: runtime.preparationError)
                            if runtime.providers.isEmpty {
                                Button("Add a source", action: onAddSource)
                                    .buttonStyle(HayReelSecondaryButtonStyle()).frame(width: 200)
                            } else if (discovery?.totalCount ?? 0) > 0 {
                                Button(isTelevision ? "Browse TV Shows" : "Browse Movies") { select(.browse) }
                                    .buttonStyle(HayReelSecondaryButtonStyle()).frame(width: 200)
                            }
                        }.frame(minHeight: 280)
                    }
                }
                .tabDockScrollContent(enabled: usesNativeDock)
            }
            .reportsTabDockScrollRange(dockScrollRange)
        }
        .task(id: "\(runtime.catalogGeneration)|\(retry)") { await loadDiscovery() }
        .task(id: "\(runtime.catalogGeneration)|\(retry)") {
            if isTelevision, let feeds = try? await runtime.televisionFeeds(), !Task.isCancelled {
                televisionFeeds = feeds
            }
        }
        .task(id: runtime.catalogGeneration) { await loadTrending() }
        .refreshable { await refreshCatalog(); retry &+= 1 }
    }

    private var recommendedShelves: [MoviesShelf] {
        var shelves = discovery?.shelves ?? []
        if let trending {
            let index = shelves.prefix { $0.query.shelf == .resume || $0.query.shelf == .added }.count
            shelves.insert(trending, at: index)
        }
        return shelves
    }

    private func loadTrending() async {
        let generation = runtime.catalogGeneration
        trending = nil
        let count = if isTelevision { try? await runtime.seriesDiscovery().totalCount }
            else { try? await runtime.movieCount() }
        guard (count ?? 0) > 0, !Task.isCancelled else { return }
        let client = TMDBTrendingClient()
        guard client.isConfigured else { return }
        if trendsFetchedAt.map({ Date().timeIntervalSince($0) < TrendingModel.refreshInterval }) != true {
            guard let titles = try? await client.weeklyTrending(isTelevision ? .tv : .movie), !Task.isCancelled else { return }
            var seen = Set<String>()
            trendIDs = titles.map { String($0.tmdbID) }.filter { seen.insert($0).inserted }
            trendsFetchedAt = Date()
        }
        let query = MoviesBrowseQuery(shelf: .trending(trendIDs))
        let page = if isTelevision { try? await runtime.series(query) } else { try? await runtime.movies(query) }
        guard !trendIDs.isEmpty, let page,
              !Task.isCancelled, generation == runtime.catalogGeneration, !page.items.isEmpty else { return }
        trending = MoviesShelf(title: isTelevision ? "Trending Shows on TMDB" : "Trending on TMDB",
                               query: query, items: page.items)
    }

    private var libraryTitle: String { isTelevision ? "TV Shows" : "Movies" }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(libraryTitle)
                    .font(.hayTitle)
                    .foregroundStyle(HayReelColor.onSurface)
                    .accessibilityAddTraits(.isHeader)
                if let movieCount {
                    Text(isTelevision
                         ? (movieCount == 1 ? "1 show" : "\(movieCount.formatted()) shows")
                         : (movieCount == 1 ? "1 movie" : "\(movieCount.formatted()) movies"))
                        .font(.hayCaption)
                        .foregroundStyle(HayReelColor.secondaryText)
                }
            }
            Spacer(minLength: 8)
            Button {
                if showsSearch { closeSearch() }
                else {
                    select(.browse)
                    showsSearch = true
                }
            } label: {
                Image(systemName: showsSearch ? "xmark" : "magnifyingglass")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: HayReelMetrics.topBarIconHitSize, height: HayReelMetrics.topBarIconHitSize)
                    .foregroundStyle(HayReelColor.onSurface)
                    .background(Circle().fill(HayReelColor.chromeRestingFill))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showsSearch
                                ? (isTelevision ? "Close TV search" : "Close movie search")
                                : (isTelevision ? "Search TV shows" : "Search movies"))
        }
        .padding(.horizontal, HayReelMetrics.padding)
        .padding(.vertical, HayReelMetrics.smallPadding)
    }

    private func select(_ option: MoviesMode) {
        guard mode != option else { return }
        mode = option
    }

    private func closeSearch() {
        searchFocused = false
        showsSearch = false
        search = ""
        query.search = ""
    }

    private func loadDiscovery() async {
        let generation = runtime.catalogGeneration
        do {
            let data = try await (isTelevision ? runtime.seriesDiscovery() : runtime.movieDiscovery())
            guard !Task.isCancelled, generation == runtime.catalogGeneration else { return }
            discovery = data
            discoveryError = false
            if !isTelevision, let fresh = try? await runtime.refreshMovieResume(),
               !Task.isCancelled, generation == runtime.catalogGeneration {
                discovery = fresh
            }
        } catch {
            guard !Task.isCancelled, generation == runtime.catalogGeneration else { return }
            discovery = nil
            discoveryError = true
        }
    }

    private func filters(genres: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if showsSearch {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(HayReelColor.secondaryText)
                    TextField(isTelevision ? "Search TV shows" : "Search movies", text: $search)
                        .focused($searchFocused).submitLabel(.search).autocorrectionDisabled()
                        .onAppear { searchFocused = true }
                        .onSubmit { query.search = search }
                    if !search.isEmpty {
                        Button { search = ""; query.search = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(HayReelColor.secondaryText)
                        }
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(12)
                .background(HayReelColor.surfaceElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(HayReelColor.outline, lineWidth: 1))
                .task(id: search) {
                    do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                    guard !Task.isCancelled else { return }
                    query.search = search
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Menu {
                        Picker("Sort", selection: $query.sort) {
                            ForEach(LibrarySort.allCases) { Text($0.rawValue).tag($0) }
                        }
                    } label: {
                        HayReelControlChip(icon: "arrow.up.arrow.down", text: "Sort", trailing: query.sort.rawValue)
                    }
                    Menu {
                        Picker("Watch status", selection: $query.watch) {
                            ForEach(LibraryWatchFilter.allCases) { Text($0.rawValue).tag($0) }
                        }
                        Picker("Genre", selection: $query.genre) {
                            Text("All Genres").tag(String?.none)
                            ForEach(genres, id: \.self) { Text($0).tag(Optional($0)) }
                        }
                        if query.genre != nil || query.watch != .all {
                            Button("Clear filters") { query.genre = nil; query.watch = .all }
                        }
                    } label: {
                        HayReelControlChip(icon: "line.3.horizontal.decrease", text: "Filters", trailing: query.genre,
                                           badge: (query.genre == nil ? 0 : 1) + (query.watch == .all ? 0 : 1))
                    }
                }
            }
        }
        .padding(.horizontal, HayReelMetrics.padding)
        .padding(.bottom, HayReelMetrics.smallPadding)
    }

    @ViewBuilder private var collectionGrid: some View {
        let columns = HayReelPosterGrid.columns(accessibilitySize: typeSize.isAccessibilitySize)
        if collectionLoadID != collectionsKey {
            LazyVGrid(columns: columns, spacing: HayReelPosterGrid.rowSpacing) {
                ForEach(0..<(columns.count * 3), id: \.self) { _ in HayReelPosterSkeletonCard() }
            }
        } else if collections.isEmpty {
            if collectionError {
                HayReelErrorView(message: "Couldn’t load collections.", onRetry: { retry &+= 1 }).frame(minHeight: 280)
            } else {
                HayReelEmptyStateView(icon: "square.stack", title: "No collections available").frame(minHeight: 280)
            }
        } else {
            VStack(spacing: HayReelMetrics.smallPadding) {
                if collectionError {
                    Button("Some collections couldn’t be loaded. Retry") { retry &+= 1 }
                        .font(.hayBody)
                }
                LazyVGrid(columns: columns, spacing: HayReelPosterGrid.rowSpacing) {
                    ForEach(collections) { route in
                        NavigationLink(value: route) {
                            HayReelCollectionCard(collection: route.collection,
                                                  loader: .unified(runtime, providerID: route.providerID))
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func loadCollections(key: String) async {
        if isTelevision, completedTVCollectionsKey == key { return }
        collectionLoadID = nil
        collectionError = false
        var results: [MovieCollectionRoute] = []
        var failed = false
        for provider in collectionProviders {
            do {
                var seen = Set<String>()
                var offset = 0
                while !Task.isCancelled {
                    let page = try await runtime.movieCollections(providerID: provider, offset: offset,
                                                                  kind: isTelevision ? .series : .movie)
                    let fresh = page.items.filter { seen.insert($0.id).inserted }
                    for collection in fresh {
                        results.append(MovieCollectionRoute(providerID: provider, collection: collection))
                    }
                    if isTelevision, !results.isEmpty, !Task.isCancelled, key == collectionsKey {
                        collections = sortedCollections(results)
                        collectionLoadID = key
                    }
                    if fresh.count != page.items.count { throw CollectionPageError.incomplete }
                    let consumed = page.sourceCount ?? page.items.count
                    offset += consumed
                    if let total = page.totalCount {
                        if offset >= total { break }
                        if consumed == 0 { throw CollectionPageError.incomplete }
                    } else if consumed < 100 { break }
                }
            } catch { failed = true }
        }
        guard !Task.isCancelled, key == collectionsKey else { return }
        collections = sortedCollections(results)
        collectionError = failed
        collectionLoadID = key
        if isTelevision, !failed { completedTVCollectionsKey = key }
    }

    private func sortedCollections(_ routes: [MovieCollectionRoute]) -> [MovieCollectionRoute] {
        routes.sorted { $0.collection.title.localizedStandardCompare($1.collection.title) == .orderedAscending }
    }

    private func refreshCatalog() async {
        if isTelevision { await runtime.refreshSeries() } else { await runtime.refreshMovies() }
    }
}

struct MoviesModeSelector: View {
    @Binding var mode: MoviesMode
    var usesAccessoryGlass = false
    var libraryTitle = "Movies"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ViewThatFits(in: .horizontal) {
            chips
            ScrollView(.horizontal, showsIndicators: false) { chips }
        }
        .padding(.horizontal, usesAccessoryGlass ? 0 : 4)
        .background {
            if !usesAccessoryGlass {
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay(Capsule().strokeBorder(HayReelColor.outline, lineWidth: 1))
            }
        }
        .frame(maxWidth: usesAccessoryGlass ? .infinity : nil)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(libraryTitle) browsing mode")
    }

    private var chips: some View {
        HStack(spacing: 0) {
            ForEach(MoviesMode.allCases) { option in
                let selected = mode == option
                Button { mode = option } label: {
                    Text(option.rawValue)
                        .font(.hayCaption).fontWeight(.semibold)
                        .foregroundStyle(selected ? HayReelColor.background : HayReelColor.onSurface)
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(Capsule().fill(selected ? HayReelColor.onSurface : Color.clear))
                        .frame(minHeight: 44).contentShape(Rectangle())
                        .animation(reduceMotion ? nil : .easeInOut(duration: HayReelMetrics.normalDuration), value: selected)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.fixedSize(horizontal: true, vertical: false)
    }
}

struct MovieDetailRoute: Hashable {
    let movie: UnifiedLibraryItem
    var autoplayResume = false
    var episode: SeriesEpisodeSelection? = nil
}

private struct MovieShelfRoute: Hashable {
    let title: String
    let query: MoviesBrowseQuery
}

private struct MovieShelfRow: View {
    let shelf: MoviesShelf
    let runtime: UnifiedLibraryRuntime
    let viewportWidth: CGFloat
    @Environment(\.dynamicTypeSize) private var typeSize

    private var landscape: Bool { shelf.query.shelf == .resume }
    private var cardSpacing: CGFloat { landscape ? HomeFeedMetrics.cardSpacing : HayReelMetrics.spacing }
    private var cardWidth: CGFloat {
        if landscape { return HomeFeedMetrics.stillWidth }
        let visible: CGFloat = typeSize.isAccessibilitySize ? 2 : 3
        let gutter = HomeFeedMetrics.gutter
        return max(80, min(160, (viewportWidth - gutter - cardSpacing * (visible - 1) + 6) / visible))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: HomeFeedMetrics.headerGap) {
            NavigationLink(value: MovieShelfRoute(title: shelf.title, query: shelf.query)) {
                HStack(spacing: 8) {
                    if landscape {
                        Image(systemName: "play.circle.fill").font(.footnote.weight(.semibold))
                            .foregroundStyle(HayReelColor.secondaryText).accessibilityHidden(true)
                    }
                    Text(shelf.title).font(.hayHeadline).tracking(-0.2)
                        .foregroundStyle(HayReelColor.onSurface)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                        .foregroundStyle(HayReelColor.secondaryText).accessibilityHidden(true)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 32)
                .contentShape(Rectangle())
                .padding(.horizontal, HomeFeedMetrics.gutter)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
            .accessibilityHint(shelf.items.first?.kind == .series ? "See all shows in this shelf" : "See all movies in this shelf")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: cardSpacing) {
                    ForEach(shelf.items) { item in
                        MoviePosterLink(item: item, runtime: runtime, landscape: landscape)
                            .frame(width: cardWidth)
                    }
                }
                .padding(.horizontal, HomeFeedMetrics.gutter)
            }
        }
    }
}

private struct MovieCollectionRoute: Hashable, Identifiable {
    let providerID: UnifiedProviderID
    let collection: MediaCollection
    var seriesContent: UnifiedCollectionContents? = nil
    var id: String { "\(providerID.rawValue)|\(collection.id)" }
}

private struct MovieCollectionPage: View {
    let route: MovieCollectionRoute
    let runtime: UnifiedLibraryRuntime
    var isTelevision = false
    @State private var content: UnifiedCollectionContents?
    @State private var error = false
    @State private var retry = 0

    var body: some View {
        Group {
            if let content = content ?? route.seriesContent {
                MoviesGridPage(runtime: runtime,
                               query: MoviesBrowseQuery(collectionMembers: content.members, collectionRecords: content.records),
                               onRefresh: load,
                               isTelevision: isTelevision) { _ in
                    if let overview = route.collection.overview, !overview.isEmpty {
                        Text(overview).font(.hayBody).padding(HayReelMetrics.padding)
                    }
                    if error {
                        Button("Couldn’t refresh this collection. Retry") { retry &+= 1 }
                    }
                }
            } else if error {
                HayReelErrorView(message: "Couldn’t load this collection.", onRetry: { retry &+= 1 })
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(HayReelColor.background.ignoresSafeArea())
        .navigationTitle(route.collection.title).navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task(id: "\(runtime.catalogGeneration)|\(retry)") {
            if retry == 0, route.seriesContent != nil { return }
            await load()
        }
    }

    private func load() async {
        do {
            let result = try await runtime.collectionContents(providerID: route.providerID,
                collectionID: route.collection.id, kind: isTelevision ? .series : .movie)
            guard !Task.isCancelled else { return }
            content = result; error = false
        } catch { if !Task.isCancelled { self.error = true } }
    }
}

private struct MoviesGridPage<Header: View>: View {
    let runtime: UnifiedLibraryRuntime
    let query: MoviesBrowseQuery
    let onRefresh: () async -> Void
    var onAddSource: (() -> Void)? = nil
    var onDockScrollRange: ((TabDockScrollRange) -> Void)? = nil
    var isTelevision = false
    @ViewBuilder let header: ([String]) -> Header
    @State private var records: [UnifiedLibraryItem] = []
    @State private var genres: [String] = []
    @State private var next: Int?
    @State private var loadedQuery: MoviesBrowseQuery?
    @State private var loadedGeneration: Int?
    @State private var requestID = UUID()
    @State private var isPaging = false
    @State private var error = false
    @State private var retry = 0
    @State private var scrollID: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let columns = HayReelPosterGrid.columns(accessibilitySize: typeSize.isAccessibilitySize)
        ScrollView {
            LazyVStack(spacing: 0) {
                header(genres)
                if records.isEmpty && (loadedQuery != query || (!error && runtime.isPreparing)) {
                    LazyVGrid(columns: columns, spacing: HayReelPosterGrid.rowSpacing) {
                        ForEach(0..<(columns.count * 4), id: \.self) { _ in HayReelPosterSkeletonCard() }
                    }.padding(.horizontal, HayReelMetrics.padding).accessibilityLabel("Loading movies")
                } else if records.isEmpty && error {
                    HayReelErrorView(message: isTelevision ? "Couldn’t read the saved TV catalog." : "Couldn’t read the saved Movies catalog.",
                                     onRetry: { retry &+= 1 }).frame(minHeight: 280)
                } else if records.isEmpty {
                    empty
                } else {
                    LazyVGrid(columns: columns, spacing: HayReelPosterGrid.rowSpacing) {
                        ForEach(records) { item in
                            MoviePosterLink(item: item, runtime: runtime)
                        }
                    }.padding(.horizontal, HayReelMetrics.padding).scrollTargetLayout()
                    if let next {
                        if error {
                            Button("Retry loading movies") { Task { await loadMore(offset: next) } }
                        } else {
                            ProgressView().padding()
                                .task(id: next) { await loadMore(offset: next) }
                        }
                    }
                }
            }
            .padding(.bottom, HayReelMetrics.padding)
            .tabDockScrollContent(enabled: onDockScrollRange != nil)
        }
        .reportsTabDockScrollRange(onDockScrollRange)
        .scrollPosition(id: $scrollID, anchor: .top)
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await refresh() }
        .task(id: LoadKey(query: query, generation: runtime.catalogGeneration, retry: retry)) { await reload() }
    }

    private struct LoadKey: Hashable { let query: MoviesBrowseQuery; let generation: Int; let retry: Int }

    private var empty: some View {
        VStack(spacing: HayReelMetrics.spacing) {
            let filtered = !query.search.isEmpty || query.genre != nil || query.watch != .all
            HayReelEmptyStateView(icon: isTelevision ? "tv" : "film",
                                  title: isTelevision ? (filtered ? "No matching shows" : "No shows available")
                                      : (filtered ? "No matching movies" : "No movies available"),
                                  subtitle: filtered ? "Try changing the search or filters." : runtime.preparationError)
            if let onAddSource, runtime.providers.isEmpty, !filtered {
                Button("Add a source", action: onAddSource).buttonStyle(HayReelSecondaryButtonStyle()).frame(width: 200)
            }
        }.frame(minHeight: 280)
    }

    private func refresh() async {
        await onRefresh()
        if loadedGeneration == runtime.catalogGeneration { await reload() }
    }

    private func reload() async {
        requestID = UUID()
        let request = requestID
        let generation = runtime.catalogGeneration
        let changedQuery = loadedQuery != query
        if changedQuery { records = []; next = nil; scrollID = nil }
        isPaging = false; error = false
        let limit = changedQuery ? 48 : max(48, records.count)
        do {
            let page = try await fetch(limit: limit)
            guard !Task.isCancelled, request == requestID, generation == runtime.catalogGeneration else { return }
            records = page.items; genres = page.genres; next = page.nextOffset
            if let members = query.collectionMembers {
                ArtworkDiagnostics.record(.collections, "grid displayed=\(records.count) membershipKeys=\(members.count) more=\(next != nil)")
            }
            loadedQuery = query; loadedGeneration = generation
        } catch {
            guard !Task.isCancelled, request == requestID else { return }
            loadedQuery = query; loadedGeneration = generation; self.error = true
        }
    }

    private func loadMore(offset: Int) async {
        let generation = runtime.catalogGeneration
        guard !isPaging, loadedQuery == query, loadedGeneration == generation, offset == next else { return }
        let request = requestID
        isPaging = true; error = false
        defer { if request == requestID { isPaging = false } }
        do {
            let page = try await fetch(offset: offset)
            guard !Task.isCancelled, request == requestID, generation == runtime.catalogGeneration else { return }
            records += page.items; next = page.nextOffset
            if query.collectionMembers != nil {
                ArtworkDiagnostics.record(.collections, "grid displayed=\(records.count) more=\(next != nil)")
            }
        } catch { if !Task.isCancelled, request == requestID { self.error = true } }
    }

    private func fetch(offset: Int = 0, limit: Int = 48) async throws -> MoviesBrowsePage {
        if isTelevision { return try await runtime.series(query, offset: offset, limit: limit) }
        return try await runtime.movies(query, offset: offset, limit: limit)
    }
}

struct MoviePosterLink: View {
    let item: UnifiedLibraryItem
    let runtime: UnifiedLibraryRuntime
    var landscape = false
    @State private var artwork: (key: String, item: MediaItem)?

    var body: some View {
        let availability = (landscape ? MoviePlaybackIntent.resumeSource(for: item) : nil)
            ?? runtime.displayAvailability(for: item)
        let key = "\(item.id)|\(runtime.artworkSourceKey(for: availability))|\(availability?.progress?.positionSeconds ?? 0)"
        let loader = HayReelArtworkLoader.unified(runtime, providerID: availability?.providerID)
        let display = artwork.flatMap { $0.key == key ? $0.item : nil }
            ?? runtime.seededMediaItem(item, availability: availability)
            ?? runtime.mediaItem(item, availability: availability)
        NavigationLink(value: MovieDetailRoute(movie: item)) {
            if landscape {
                MovieResumeCard(item: display, loader: loader)
            } else {
                HayReelGridPosterCard(item: display, loader: loader,
                                      watched: item.availability.contains { $0.progress?.isPlayed == true },
                                      reservesYear: true)
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint(item.availability.count > 1 ? "Available from \(item.availability.count) sources" : "")
        .overlay(alignment: .top) {
            if landscape {
                NavigationLink(value: MovieDetailRoute(movie: item, autoplayResume: true)) {
                    Image(systemName: "play.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(.black.opacity(0.45)))
                        .overlay(Circle().stroke(.white.opacity(0.4), lineWidth: 0.8))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Resume \(item.title)")
                .padding(.top, (HomeFeedMetrics.stillHeight() - 44) / 2)
            }
        }
        .task(id: key) {
            guard artwork?.key != key else { return }
            let resolved = await runtime.displayMediaItem(item, availability: availability)
            guard !Task.isCancelled else { return }
            artwork = (key, resolved)
        }
    }
}

/// Wide resume still with progress, title, episode line, and remaining time.
private struct MovieResumeCard: View {
    let item: MediaItem
    let loader: HayReelArtworkLoader

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HayReelItemArtwork(item: item, loader: loader, style: .still, targetPixelWidth: 720)
                .frame(width: HomeFeedMetrics.stillWidth, height: HomeFeedMetrics.stillHeight())
                .clipped()
                .overlay(alignment: .bottom) {
                    LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .center, endPoint: .bottom)
                        .frame(height: HomeFeedMetrics.stillHeight() * 0.55)
                }
                .overlay(alignment: .bottom) {
                    if let progress = HomeFeedMeta.progress(for: item) {
                        HayReelProgressBar(value: progress).padding(.horizontal, 10).padding(.bottom, 8)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: HomeFeedMetrics.stillRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: HomeFeedMetrics.stillRadius, style: .continuous)
                        .stroke(.white.opacity(0.1), lineWidth: 0.6)
                )
            Text(item.title)
                .font(.haySubheadline)
                .foregroundStyle(HayReelColor.onSurface)
                .lineLimit(2, reservesSpace: true)
            Text(HomeFeedMeta.posterSecondLine(for: item) ?? " ")
                .font(.hayCaption)
                .foregroundStyle(HayReelColor.secondaryText)
                .lineLimit(1)
            Text(HomeFeedMeta.remaining(for: item) ?? " ")
                .font(.hayCaption)
                .foregroundStyle(HayReelColor.secondaryText)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HomeCardPresentation.accessibilityLabel(for: item, includesResume: true))
    }
}
