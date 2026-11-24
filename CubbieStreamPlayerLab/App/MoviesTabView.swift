import SwiftUI

/// Uses the in-tree Kyro phone library controls and poster cards. Only this tab uses the
/// Movies query; Home and TV Shows keep their existing routes, models and artwork behavior.
struct MoviesTabView: View {
    let runtime: UnifiedLibraryRuntime
    let onAddSource: () -> Void
    @State private var query = MoviesBrowseQuery()
    @State private var search = ""
    @State private var showsSearch = false
    @State private var choosesProvider = false
    @State private var tab: SiloLibraryTab = .library
    @State private var retry = 0
    @State private var collections: [MovieCollectionRoute] = []
    @State private var collectionLoadID: String?
    @State private var collectionError = false
    @FocusState private var searchFocused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    private var providerIDs: [UnifiedProviderID] { runtime.providers.map(\.id) }
    private var collectionProviders: [UnifiedProviderID] {
        providerIDs.filter { runtime.movieCollectionProviders.contains($0) && (query.providerID == nil || query.providerID == $0) }
    }
    private var collectionsKey: String { "\(runtime.catalogGeneration)|\(collectionProviders)|\(retry)" }

    var body: some View {
        Group {
            if tab == .collections && !collectionProviders.isEmpty {
                ScrollView {
                    header
                    collectionGrid
                        .padding(.horizontal, SiloMetrics.padding)
                }
                .refreshable { retry &+= 1; await refreshCatalog() }
                .task(id: collectionsKey) { await loadCollections(key: collectionsKey) }
            } else {
                MoviesGridPage(runtime: runtime, query: query, onRefresh: refreshCatalog, onAddSource: onAddSource) { genres in
                    header
                    filters(genres: genres)
                }
            }
        }
        .background(SiloColor.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .scrollIndicators(.hidden)
        .kyroBottomClearance()
        .navigationDestination(for: MovieDetailRoute.self) { route in
            MovieCinematicDetailView(movie: route.movie, runtime: runtime)
        }
        .navigationDestination(for: MovieCollectionRoute.self) { collection in
            MovieCollectionPage(route: collection, runtime: runtime)
        }
        .sheet(isPresented: $choosesProvider) {
            SiloSourcePickerSheet(options: sourceOptions, selectedID: query.providerID?.rawValue ?? "all") { option in
                query.providerID = option.id == "all" ? nil : UnifiedProviderID(option.id)
                query.genre = nil
            }
        }
        .onChange(of: providerIDs) { _, ids in
            if let selected = query.providerID, !ids.contains(selected) { query.providerID = nil; query.genre = nil }
        }
        .onChange(of: collectionProviders) { _, providers in if providers.isEmpty { tab = .library } }
    }

    private var sourceOptions: [SiloSourceOption] {
        [SiloSourceOption(id: "all", title: "All Libraries", caption: "Movies from every connected source", icon: "square.stack")]
        + runtime.providers.map { SiloSourceOption(id: $0.id.rawValue, title: $0.name, caption: "Movies", icon: "film") }
    }

    private var header: some View {
        SiloLibraryPageControls(title: runtime.providers.first { $0.id == query.providerID }?.name ?? "Movies",
                                caption: query.providerID == nil ? "All Libraries" : "Movies",
                                canSwitch: !providerIDs.isEmpty, onSwitch: { choosesProvider = true },
                                selectedTab: $tab, tabs: collectionProviders.isEmpty ? [.library] : [.library, .collections]) {
            Button {
                tab = .library
                showsSearch.toggle()
                if showsSearch { searchFocused = true }
                else { search = ""; query.search = "" }
            } label: {
                Image(systemName: showsSearch ? "xmark" : "magnifyingglass")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .foregroundStyle(SiloColor.onSurface)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showsSearch ? "Close movie search" : "Search movies")
        }
    }

    private func filters(genres: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if showsSearch {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(SiloColor.secondaryText)
                    TextField("Search movies", text: $search)
                        .focused($searchFocused).submitLabel(.search).autocorrectionDisabled()
                        .onSubmit { query.search = search }
                    if !search.isEmpty {
                        Button { search = ""; query.search = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .accessibilityLabel("Clear search")
                    }
                }
                .padding(10)
                .background(SiloColor.surfaceVariant, in: RoundedRectangle(cornerRadius: 12))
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
                    } label: { SiloControlChip(icon: "arrow.up.arrow.down", text: "Sort", trailing: query.sort.rawValue) }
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
                        SiloControlChip(icon: "line.3.horizontal.decrease", text: "Filters", trailing: query.genre,
                                        badge: (query.genre == nil ? 0 : 1) + (query.watch == .all ? 0 : 1))
                    }
                }
            }
        }
        .padding(.horizontal, SiloMetrics.padding)
        .padding(.bottom, SiloMetrics.smallPadding)
    }

    @ViewBuilder private var collectionGrid: some View {
        let columns = SiloPosterGrid.columns(accessibilitySize: typeSize.isAccessibilitySize)
        if collectionLoadID != collectionsKey {
            LazyVGrid(columns: columns, spacing: SiloPosterGrid.rowSpacing) {
                ForEach(0..<(columns.count * 3), id: \.self) { _ in SiloPosterSkeletonCard() }
            }
        } else if collections.isEmpty {
            if collectionError {
                SiloErrorView(message: "Couldn’t load collections.", onRetry: { retry &+= 1 }).frame(minHeight: 280)
            } else {
                SiloEmptyStateView(icon: "square.stack", title: "No collections available").frame(minHeight: 280)
            }
        } else {
            LazyVGrid(columns: columns, spacing: SiloPosterGrid.rowSpacing) {
                ForEach(collections) { route in
                    NavigationLink(value: route) {
                        SiloCollectionCard(collection: route.collection, loader: .homeProvider(runtime, route.providerID))
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    private func loadCollections(key: String) async {
        var results: [MovieCollectionRoute] = []
        var failed = false
        for provider in collectionProviders {
            do {
                var seen = Set<String>()
                var offset = 0
                while !Task.isCancelled {
                    let page = try await runtime.movieCollections(providerID: provider, offset: offset)
                    let fresh = page.filter { seen.insert($0.id).inserted }
                    results += fresh.map { MovieCollectionRoute(providerID: provider, collection: $0) }
                    guard !page.isEmpty, fresh.count == page.count else { break }
                    offset += page.count
                }
            } catch { failed = true }
        }
        guard !Task.isCancelled, key == collectionsKey else { return }
        collections = results.sorted { $0.collection.title.localizedStandardCompare($1.collection.title) == .orderedAscending }
        collectionError = failed
        collectionLoadID = key
    }

    private func refreshCatalog() async { await runtime.refreshAll() }
}

struct MovieDetailRoute: Hashable {
    let movie: UnifiedLibraryItem
}

private struct MovieCollectionRoute: Hashable, Identifiable {
    let providerID: UnifiedProviderID
    let collection: MediaCollection
    var id: String { "\(providerID.rawValue)|\(collection.id)" }
}

private struct MovieCollectionPage: View {
    let route: MovieCollectionRoute
    let runtime: UnifiedLibraryRuntime
    @State private var members: Set<String>?
    @State private var error = false
    @State private var retry = 0

    var body: some View {
        Group {
            if let members {
                MoviesGridPage(runtime: runtime, query: MoviesBrowseQuery(collectionMembers: members), onRefresh: load) { _ in
                    if let overview = route.collection.overview, !overview.isEmpty {
                        Text(overview).font(.siloBody).padding(SiloMetrics.padding)
                    }
                }
            } else if error {
                SiloErrorView(message: "Couldn’t load this collection.", onRetry: { retry &+= 1 })
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(SiloColor.background.ignoresSafeArea())
        .navigationTitle(route.collection.title).navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task(id: "\(runtime.catalogGeneration)|\(retry)") { await load() }
    }

    private func load() async {
        do {
            let result = try await runtime.movieCollectionMembers(providerID: route.providerID, collectionID: route.collection.id)
            guard !Task.isCancelled else { return }
            members = result; error = false
        } catch { if !Task.isCancelled { self.error = true } }
    }
}

private struct MoviesGridPage<Header: View>: View {
    let runtime: UnifiedLibraryRuntime
    let query: MoviesBrowseQuery
    let onRefresh: () async -> Void
    var onAddSource: (() -> Void)? = nil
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
        let columns = SiloPosterGrid.columns(accessibilitySize: typeSize.isAccessibilitySize)
        ScrollView {
            LazyVStack(spacing: 0) {
                header(genres)
                if records.isEmpty && (loadedQuery != query || (!error && runtime.isPreparing)) {
                    LazyVGrid(columns: columns, spacing: SiloPosterGrid.rowSpacing) {
                        ForEach(0..<(columns.count * 4), id: \.self) { _ in SiloPosterSkeletonCard() }
                    }.padding(.horizontal, SiloMetrics.padding).accessibilityLabel("Loading movies")
                } else if records.isEmpty && error {
                    SiloErrorView(message: "Couldn’t read the saved Movies catalog.", onRetry: { retry &+= 1 }).frame(minHeight: 280)
                } else if records.isEmpty {
                    empty
                } else {
                    LazyVGrid(columns: columns, spacing: SiloPosterGrid.rowSpacing) {
                        ForEach(records) { item in
                            MoviePosterLink(item: item, runtime: runtime, providerID: query.providerID)
                        }
                    }.padding(.horizontal, SiloMetrics.padding).scrollTargetLayout()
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
            .padding(.bottom, SiloMetrics.padding)
        }
        .scrollPosition(id: $scrollID, anchor: .top)
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await refresh() }
        .task(id: LoadKey(query: query, generation: runtime.catalogGeneration, retry: retry)) { await reload() }
    }

    private struct LoadKey: Hashable { let query: MoviesBrowseQuery; let generation: Int; let retry: Int }

    private var empty: some View {
        VStack(spacing: SiloMetrics.padding) {
            let filtered = !query.search.isEmpty || query.genre != nil || query.watch != .all
            SiloEmptyStateView(icon: "film", title: filtered ? "No matching movies" : "No movies available",
                               subtitle: filtered ? "Try changing the search or filters." : runtime.preparationError)
            if let onAddSource, runtime.providers.isEmpty, !filtered {
                Button("Add a source", action: onAddSource).buttonStyle(SiloSecondaryButtonStyle()).frame(width: 200)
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
        // Preserve the active scroll anchor on a catalog refresh, including on a later page.
        let limit = changedQuery ? 48 : max(48, records.count)
        do {
            let page = try await runtime.movies(query, limit: limit)
            guard !Task.isCancelled, request == requestID, generation == runtime.catalogGeneration else { return }
            records = page.items; genres = page.genres; next = page.nextOffset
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
            let page = try await runtime.movies(query, offset: offset)
            guard !Task.isCancelled, request == requestID, generation == runtime.catalogGeneration else { return }
            records += page.items; next = page.nextOffset
        } catch { if !Task.isCancelled, request == requestID { self.error = true } }
    }
}

struct MoviePosterLink: View {
    let item: UnifiedLibraryItem
    let runtime: UnifiedLibraryRuntime
    var providerID: UnifiedProviderID? = nil
    @State private var artwork: (key: String, item: MediaItem)?

    var body: some View {
        let availability = providerID.flatMap { provider in item.availability.first { $0.providerID == provider } }
            ?? runtime.displayAvailability(for: item)
        let key = "\(runtime.catalogGeneration)|\(availability?.id ?? "")"
        let loader = movieArtworkLoader(runtime, providerID: availability?.providerID)
        NavigationLink(value: MovieDetailRoute(movie: item)) {
            // The donor-style card already owns the title, year and accessibility label.
            SiloGridPosterCard(item: artwork.flatMap { $0.key == key ? $0.item : nil }
                                ?? runtime.mediaItem(item, availability: availability), loader: loader)
        }
        .buttonStyle(.plain)
        .accessibilityHint(item.availability.count > 1 ? "Available from \(item.availability.count) sources" : "")
        .task(id: key) {
            guard artwork?.key != key else { return }
            let resolved = await runtime.displayMediaItem(item, availability: availability)
            guard !Task.isCancelled else { return }
            artwork = (key, resolved)
        }
    }
}

@MainActor func movieArtworkLoader(_ runtime: UnifiedLibraryRuntime, providerID: UnifiedProviderID?) -> SiloArtworkLoader {
    guard let providerID, !providerID.rawValue.hasPrefix("xtream:") else { return .publicURL }
    return .homeProvider(runtime, providerID)
}
