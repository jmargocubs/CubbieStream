import SwiftUI

/// Unified, bounded Home shelves. Continue Watching and Next Up come from provider metadata;
/// catalog shelves come from the persistent cross-provider index.
struct UnifiedHomeShelf: View {
    let runtime: UnifiedLibraryRuntime
    let artworkService: LibraryService
    let onBrowse: () -> Void
    @State private var data = UnifiedHomeData()
    @State private var selected: UnifiedLibraryItem?
    @State private var artworkItems: [String: MediaItem] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Your libraries").font(.headline).foregroundStyle(SiloColor.onSurface)
                Spacer()
                Button("Browse", action: onBrowse)
                    .font(.siloCaption).foregroundStyle(SiloColor.secondaryText)
            }
            if data.movies.isEmpty && data.series.isEmpty && data.continueWatching.isEmpty && data.nextUp.isEmpty {
                Text(runtime.isPreparing ? "Preparing connected catalogs…" :
                     (runtime.preparationError ?? "Connect or import a source to see your library."))
                    .font(.siloCaption).foregroundStyle(SiloColor.secondaryText)
                    .padding(.horizontal, SiloMetrics.padding)
            } else {
                row("Continue Watching", items: data.continueWatching, stills: true, progress: true)
                row("Next Up", items: data.nextUp, stills: true, progress: false)
                row("Movies", items: data.movies, stills: false, progress: false)
                row("TV Shows", items: data.series, stills: false, progress: false)
            }
        }
        .task(id: "\(runtime.providers.map { $0.id.rawValue }.joined(separator: "|"))|\(runtime.catalogGeneration)") {
            data = await runtime.homeData()
            artworkItems = [:]
            // Home and Movies/TV use the same source identities. Resolve only bounded shelf
            // artwork after the indexed data is visible; each result updates its card in place.
            for item in (data.continueWatching + data.nextUp + data.movies + data.series).prefix(100) {
                guard !Task.isCancelled else { return }
                artworkItems[item.id] = await runtime.displayMediaItem(item)
            }
        }
        .sheet(item: $selected) { item in UnifiedMediaDetailView(item: item, runtime: runtime, artworkService: artworkService) }
    }

    @ViewBuilder private func row(_ title: String, items: [UnifiedLibraryItem], stills: Bool, progress: Bool) -> some View {
        if !items.isEmpty {
            let cards = items.map { artworkItems[$0.id] ?? runtime.mediaItem($0, availability: runtime.displayAvailability(for: $0)) }
            SiloFeedRow(title: title, items: cards, usesStills: stills, loader: .library(artworkService),
                        loaderForItem: { card in
                            guard let source = items.first(where: { $0.id == card.id }),
                                  runtime.displayAvailability(for: source)?.providerID.rawValue.hasPrefix("xtream:") == true
                            else { return .library(artworkService) }
                            return .publicURL
                        },
                        showsProgress: progress, hasMore: false,
                        onSelect: { card in selected = items.first { $0.id == card.id } })
        }
    }
}

/// Default Movies/TV catalog across every connected saved media server and Xtream account.
/// Queries remain paged and provider scoped; search and filters never trigger re-imports.
struct UnifiedMediaCatalogView: View {
    let title: String
    let kind: MediaKind
    let runtime: UnifiedLibraryRuntime
    let artworkService: LibraryService
    @State private var search = ""
    @State private var submittedSearch = ""
    @State private var providerFilter: UnifiedProviderID?
    @State private var items: [UnifiedLibraryItem] = []
    @State private var nextOffset: Int?
    @State private var selectedItem: UnifiedLibraryItem?
    @State private var isLoading = false
    @State private var error: String?
    @State private var loadGeneration = 0
    @State private var isRefreshing = false
    @State private var refreshMessage: String?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var mediaKind: UnifiedMediaKind { kind == .movie ? .movie : .series }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 12) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(SiloColor.secondaryText)
                    TextField("Search titles", text: $search)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .submitLabel(.search)
                    if !search.isEmpty {
                        Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                    }
                }
                .padding(12).background(SiloColor.surfaceVariant, in: RoundedRectangle(cornerRadius: 12))
                HStack {
                    Text(isRefreshing ? "Refreshing catalogs…" : (refreshMessage ?? "All connected sources"))
                        .font(.siloCaption).foregroundStyle(SiloColor.secondaryText)
                    Spacer()
                    Menu {
                        Button("All connected sources") { providerFilter = nil }
                        Button("Refresh all providers") { Task { await refreshAll() } }
                        Divider()
                        ForEach(runtime.providers, id: \.id) { provider in
                            Menu {
                                Button("Browse this provider") { providerFilter = provider.id }
                                Button("Refresh index") { Task { await refresh(provider.id) } }
                            } label: { Text(provider.name) }
                        }
                    } label: {
                        Label(providerFilter.flatMap { id in runtime.providers.first { $0.id == id }?.name } ?? "Sources",
                              systemImage: "line.3.horizontal.decrease.circle")
                    }
                    .font(.siloCaption)
                }
            }
            .padding(.horizontal, SiloMetrics.padding).padding(.vertical, 12)

            if let error, items.isEmpty {
                ContentUnavailableView("Catalog unavailable", systemImage: "exclamationmark.triangle",
                                       description: Text(error))
                Button("Retry") { Task { await load(reset: true) } }.buttonStyle(SiloSecondaryButtonStyle())
            } else if items.isEmpty && (isLoading || runtime.isPreparing) {
                ProgressView().tint(SiloColor.onSurface).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if items.isEmpty {
                ContentUnavailableView(search.isEmpty ? "No titles indexed" : "No matching titles",
                                       systemImage: kind == .movie ? "film" : "tv",
                                       description: Text(runtime.preparationError ?? "Connect a supported source or refresh its catalog."))
            } else {
                ScrollView {
                    LazyVGrid(columns: SiloPosterGrid.columns(accessibilitySize: dynamicTypeSize.isAccessibilitySize),
                              spacing: SiloPosterGrid.rowSpacing) {
                        ForEach(items) { item in
                            Button { selectedItem = item } label: {
                                UnifiedPosterCard(item: item, runtime: runtime, artworkService: artworkService)
                            }
                            .buttonStyle(.plain)
                            .onAppear { if item.id == items.last?.id, nextOffset != nil { Task { await loadMore() } } }
                        }
                        if isLoading { ProgressView().frame(maxWidth: .infinity) }
                    }
                    .padding(.horizontal, SiloMetrics.padding).padding(.top, 8)
                    .padding(.bottom, HomeFeedMetrics.bottomRunway)
                }
                .scrollIndicators(.hidden)
                .refreshable { await refreshAll() }
            }
        }
        .background(SiloColor.background)
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .sheet(item: $selectedItem) { item in
            UnifiedMediaDetailView(item: item, runtime: runtime, artworkService: artworkService)
                .presentationDetents([.medium, .large])
        }
        .task(id: "\(submittedSearch)|\(providerFilter?.rawValue ?? "all")|\(runtime.catalogGeneration)|\(runtime.isPreparing)") {
            await load(reset: true)
        }
        .task(id: search) {
            if !search.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
            guard !Task.isCancelled else { return }
            submittedSearch = search.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    @MainActor private func load(reset: Bool) async {
        guard reset || !isLoading else { return }
        if reset {
            loadGeneration &+= 1
            items = []; nextOffset = nil
        }
        let generation = loadGeneration
        isLoading = true; error = nil
        defer { if generation == loadGeneration { isLoading = false } }
        do {
            let offset = reset ? 0 : (nextOffset ?? 0)
            let page = try await runtime.query(UnifiedLibraryQuery(kind: mediaKind, providerID: providerFilter,
                                                                   searchText: submittedSearch, offset: offset, limit: 40))
            guard generation == loadGeneration else { return }
            if reset { items = page.items } else { items.append(contentsOf: page.items) }
            nextOffset = page.nextOffset
        } catch {
            guard generation == loadGeneration else { return }
            self.error = "Couldn’t read the saved catalog index. Refresh this source to retry."
        }
    }

    @MainActor private func loadMore() async { await load(reset: false) }

    @MainActor private func refresh(_ id: UnifiedProviderID) async {
        isRefreshing = true; error = nil
        defer { isRefreshing = false }
        do { try await runtime.refresh(providerID: id); await load(reset: true) }
        catch { refreshMessage = "Refresh failed; the previous index remains available." }
    }

    @MainActor private func refreshAll() async {
        for provider in runtime.providers { await refresh(provider.id) }
    }
}

/// Resolve artwork from the exact source only for visible cards. The index deliberately keeps
/// credential-bearing artwork URLs off disk, so a synchronous index-to-card conversion cannot
/// supply images. Lazy grid tasks bound the number of provider detail requests in flight.
private struct UnifiedPosterCard: View {
    let item: UnifiedLibraryItem
    let runtime: UnifiedLibraryRuntime
    let artworkService: LibraryService
    @State private var displayItem: MediaItem?

    var body: some View {
        SiloGridPosterCard(item: displayItem ?? runtime.mediaItem(item, availability: runtime.displayAvailability(for: item)),
                           loader: loader)
            .task(id: item.id) { displayItem = await runtime.displayMediaItem(item) }
    }

    private var loader: SiloArtworkLoader {
        guard let providerID = runtime.displayAvailability(for: item)?.providerID,
              providerID.rawValue.hasPrefix("xtream:") else { return .library(artworkService) }
        return .publicURL
    }
}

struct UnifiedMediaDetailView: View {
    let item: UnifiedLibraryItem
    let runtime: UnifiedLibraryRuntime
    let artworkService: LibraryService
    @Environment(PlaybackCoordinator.self) private var playback
    @State private var episodes: [UnifiedLibraryItem] = []
    @State private var isLoadingEpisodes = false
    @State private var asksForSource = false
    @State private var pendingPlayable: UnifiedLibraryItem?
    @State private var error: String?
    @State private var sourceSettings = UnifiedSourceSettingsModel()
    @State private var artworkItem: MediaItem?

    private var preferences: UnifiedSourcePreferences { sourceSettings.preferences }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    SiloItemArtwork(item: artworkItem ?? runtime.mediaItem(item, availability: runtime.displayAvailability(for: item)),
                                    loader: runtime.displayAvailability(for: item)?.providerID.rawValue.hasPrefix("xtream:") == true
                                        ? .publicURL : .library(artworkService), style: .hero, targetPixelWidth: 1200)
                        .frame(height: 210).clipShape(RoundedRectangle(cornerRadius: 12))
                    Text(item.title).font(.title2.bold())
                    let metadata = [item.year.map(String.init), item.rating.map { String(format: "%.1f", $0) },
                                    item.runtimeMinutes.map { "\($0) min" }].compactMap { $0 }.joined(separator: " · ")
                    if !metadata.isEmpty { Text(metadata).foregroundStyle(SiloColor.secondaryText) }
                    if let overview = item.overview, !overview.isEmpty { Text(overview).font(.subheadline) }
                    if let genres = item.genres, !genres.isEmpty {
                        Text(genres.joined(separator: " · ")).font(.caption).foregroundStyle(SiloColor.secondaryText)
                    }
                }
                Section("Available sources") {
                    ForEach(item.availability) { availability in
                        Button {
                            pendingPlayable = item
                            start(item, override: preferences.mode == .ask ? nil : availability.providerID)
                        } label: {
                            HStack {
                                Text(runtime.providers.first { $0.id == availability.providerID }?.name ?? "Connected source")
                                Spacer(); Image(systemName: "play.fill")
                            }
                        }
                        .disabled(!availability.isPlayable || item.kind == .series)
                    }
                }
                Section("Playback source policy") {
                    Picker("Mode", selection: $sourceSettings.preferences.mode) {
                        Text("Ask Every Time").tag(UnifiedSourceMode.ask)
                        Text("Preferred Source").tag(UnifiedSourceMode.preferred)
                        Text("Smart Auto").tag(UnifiedSourceMode.smartAuto)
                    }
                    if sourceSettings.preferences.mode == .preferred {
                        Picker("Preferred", selection: $sourceSettings.preferences.preferredProviderID) {
                            Text("None").tag(UnifiedProviderID?.none)
                            ForEach(runtime.providers) { Text($0.name).tag(Optional($0.id)) }
                        }
                        Toggle("Allow fallback", isOn: $sourceSettings.preferences.allowsFallback)
                    }
                    Picker("Smart Auto priority", selection: $sourceSettings.preferences.priority) {
                        Text("Quality").tag(UnifiedSourcePriority.quality)
                        Text("Compatibility").tag(UnifiedSourcePriority.compatibility)
                        Text("Data saving").tag(UnifiedSourcePriority.dataSaving)
                    }
                }
                if item.kind == .series {
                    Section("Episodes") {
                        if isLoadingEpisodes { ProgressView() }
                        ForEach(episodes) { episode in
                            Button { start(episode, override: nil) } label: {
                                VStack(alignment: .leading) {
                                    Text(episode.title)
                                    if let identity = episode.episode {
                                        Text("Season \(identity.seasonNumber) · Episode \(identity.episodeNumber)")
                                            .font(.caption).foregroundStyle(SiloColor.secondaryText)
                                    }
                                }
                            }
                        }
                    }
                }
                if let error { Section { Text(error).foregroundStyle(.red) } }
            }
            .scrollContentBackground(.hidden).background(SiloColor.background)
            .navigationTitle("Details").navigationBarTitleDisplayMode(.inline)
            .task(id: item.id) { if item.kind == .series { await loadEpisodes() } }
            .task(id: item.id) { artworkItem = await runtime.displayMediaItem(item) }
            .confirmationDialog("Choose a source", isPresented: $asksForSource, titleVisibility: .visible) {
                ForEach(pendingPlayable?.availability ?? []) { availability in
                    Button(runtime.providers.first { $0.id == availability.providerID }?.name ?? "Source") {
                        if let pendingPlayable { start(pendingPlayable, override: availability.providerID) }
                    }
                }
                Button("Cancel", role: .cancel) { pendingPlayable = nil }
            }
        }
    }

    @MainActor private func loadEpisodes() async {
        isLoadingEpisodes = true; defer { isLoadingEpisodes = false }
        do { episodes = try await runtime.episodes(for: item) }
        catch { self.error = "Couldn’t load episodes from the available providers." }
    }

    @MainActor private func start(_ playable: UnifiedLibraryItem, override: UnifiedProviderID?) {
        let isManual = (override != nil) || (preferences.mode == .ask)
        let controller = UnifiedPlaybackFallbackController(playable: playable, preferences: preferences, isManualSelection: isManual)
        guard let primary = controller.initialSelection(override: override) else {
            pendingPlayable = playable
            asksForSource = true
            return
        }
        launchPlayback(controller: controller, availability: primary)
    }

    @MainActor private func launchPlayback(controller: UnifiedPlaybackFallbackController, availability: UnifiedAvailability) {
        let itemModel = runtime.mediaItem(controller.playable, availability: availability)
        Task {
            do {
                let source = try await playback.prepareSource(for: itemModel) {
                    try await runtime.playbackSource(for: availability)
                }
                runtime.recordStart(providerID: availability.providerID, succeeded: true)
                playback.start(source: source, itemID: itemModel.id, title: itemModel.title, item: itemModel) { startupError in
                    self.runtime.recordStart(providerID: availability.providerID, succeeded: false)
                    switch controller.handleStartupFailure(error: startupError) {
                    case .start(let nextCandidate, _):
                        self.launchPlayback(controller: controller, availability: nextCandidate)
                    case .manualPrompt(let reason):
                        self.error = reason
                        self.pendingPlayable = controller.playable
                        self.asksForSource = true
                    case .exhausted(let lastError):
                        self.error = "All available playback sources failed: \(lastError)"
                        self.pendingPlayable = controller.playable
                        self.asksForSource = true
                    }
                }
            } catch {
                runtime.recordStart(providerID: availability.providerID, succeeded: false)
                switch controller.handleStartupFailure(error: error.localizedDescription) {
                case .start(let nextCandidate, _):
                    launchPlayback(controller: controller, availability: nextCandidate)
                case .manualPrompt(let reason):
                    self.error = reason
                    self.pendingPlayable = controller.playable
                    self.asksForSource = true
                case .exhausted(let lastError):
                    self.error = "Could not resolve playback source: \(lastError)"
                    self.pendingPlayable = controller.playable
                    self.asksForSource = true
                }
            }
        }
    }
}
