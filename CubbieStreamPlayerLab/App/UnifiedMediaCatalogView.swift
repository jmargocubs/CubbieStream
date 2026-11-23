import SwiftUI

/// Small mixed movie/series shelf used on Home; it reads only the first bounded index page.
struct UnifiedHomeShelf: View {
    let runtime: UnifiedLibraryRuntime
    let onBrowse: () -> Void
    @State private var items: [UnifiedLibraryItem] = []
    @State private var selected: UnifiedLibraryItem?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Your libraries").font(.headline).foregroundStyle(SiloColor.onSurface)
                Spacer()
                Button("Browse", action: onBrowse)
                    .font(.siloCaption).foregroundStyle(SiloColor.secondaryText)
            }
            if items.isEmpty {
                Text(runtime.isPreparing ? "Preparing connected catalogs…" : "Connect or import a source to see your library.")
                    .font(.siloCaption).foregroundStyle(SiloColor.secondaryText)
                    .padding(.horizontal, SiloMetrics.padding)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(items) { item in
                            Button { selected = item } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    RoundedRectangle(cornerRadius: 9).fill(SiloColor.surfaceVariant)
                                        .frame(width: 108, height: 148)
                                        .overlay(Image(systemName: item.kind == .movie ? "film" : "tv")
                                            .font(.title2).foregroundStyle(SiloColor.secondaryText))
                                    Text(item.title).font(.siloCaption).foregroundStyle(SiloColor.onSurface).lineLimit(2)
                                }
                                .frame(width: 108, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, SiloMetrics.padding)
                }
            }
        }
        .task(id: runtime.providers.map { $0.id.rawValue }.joined(separator: "|")) {
            do { items = try await runtime.query(UnifiedLibraryQuery(offset: 0, limit: 12)).items }
            catch { items = [] }
        }
        .sheet(item: $selected) { item in UnifiedMediaDetailView(item: item, runtime: runtime) }
    }
}

/// Default Movies/TV catalog across every connected saved media server and Xtream account.
/// Queries remain paged and provider scoped; search and filters never trigger re-imports.
struct UnifiedMediaCatalogView: View {
    let title: String
    let kind: MediaKind
    let runtime: UnifiedLibraryRuntime
    @State private var search = ""
    @State private var submittedSearch = ""
    @State private var providerFilter: UnifiedProviderID?
    @State private var items: [UnifiedLibraryItem] = []
    @State private var nextOffset: Int?
    @State private var selectedItem: UnifiedLibraryItem?
    @State private var isLoading = false
    @State private var error: String?
    @State private var loadGeneration = 0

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
                    Text("All connected sources").font(.siloCaption).foregroundStyle(SiloColor.secondaryText)
                    Spacer()
                    Menu {
                        Button("All connected sources") { providerFilter = nil }
                        ForEach(runtime.providers, id: \.id) { provider in
                            Button(provider.name) { providerFilter = provider.id }
                        }
                    } label: {
                        Label(providerFilter.flatMap { id in runtime.providers.first { $0.id == id }?.name } ?? "Sources",
                              systemImage: "line.3.horizontal.decrease.circle")
                    }
                    .font(.siloCaption)
                }
            }
            .padding(.horizontal, SiloMetrics.padding).padding(.vertical, 12)

            if let error {
                ContentUnavailableView("Catalog unavailable", systemImage: "exclamationmark.triangle",
                                       description: Text(error))
                Button("Retry") { Task { await load(reset: true) } }.buttonStyle(SiloSecondaryButtonStyle())
            } else if items.isEmpty && isLoading {
                ProgressView().tint(SiloColor.onSurface).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if items.isEmpty {
                ContentUnavailableView(search.isEmpty ? "No titles indexed" : "No matching titles",
                                       systemImage: kind == .movie ? "film" : "tv",
                                       description: Text(runtime.isPreparing ? "Preparing connected catalogs…" : "Connect a supported source or refresh its catalog."))
            } else {
                List {
                    ForEach(items) { item in
                        Button { selectedItem = item } label: {
                            HStack(spacing: 12) {
                                RoundedRectangle(cornerRadius: 8).fill(SiloColor.surfaceVariant)
                                    .frame(width: 58, height: 82)
                                    .overlay(Image(systemName: kind == .movie ? "film" : "tv").foregroundStyle(SiloColor.secondaryText))
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(item.title).font(.siloBody).foregroundStyle(SiloColor.onSurface).lineLimit(2)
                                    Text([item.year.map(String.init), "\(item.availability.count) sources"].compactMap { $0 }.joined(separator: " · "))
                                        .font(.siloCaption).foregroundStyle(SiloColor.secondaryText)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(SiloColor.secondaryText)
                            }
                            .padding(.vertical, 4)
                        }
                        .listRowBackground(SiloColor.background)
                        .onAppear {
                            if item.id == items.last?.id, nextOffset != nil { Task { await loadMore() } }
                        }
                    }
                    if isLoading { ProgressView().frame(maxWidth: .infinity).listRowBackground(SiloColor.background) }
                    if nextOffset != nil {
                        Button("Load more") { Task { await loadMore() } }.frame(maxWidth: .infinity)
                            .listRowBackground(SiloColor.background)
                    }
                }
                .listStyle(.plain)
                .refreshable { await load(reset: true) }
            }
        }
        .background(SiloColor.background)
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .sheet(item: $selectedItem) { item in
            UnifiedMediaDetailView(item: item, runtime: runtime)
                .presentationDetents([.medium, .large])
        }
        .task(id: "\(submittedSearch)|\(providerFilter?.rawValue ?? "all")|\(runtime.providers.count)") {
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
            self.error = "Couldn’t read the saved catalog index."
        }
    }

    @MainActor private func loadMore() async { await load(reset: false) }
}

struct UnifiedMediaDetailView: View {
    let item: UnifiedLibraryItem
    let runtime: UnifiedLibraryRuntime
    @Environment(PlaybackCoordinator.self) private var playback
    @State private var episodes: [UnifiedLibraryItem] = []
    @State private var isLoadingEpisodes = false
    @State private var asksForSource = false
    @State private var pendingPlayable: UnifiedLibraryItem?
    @State private var error: String?
    @State private var sourceSettings = UnifiedSourceSettingsModel()

    private var preferences: UnifiedSourcePreferences { sourceSettings.preferences }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(item.title).font(.title2.bold())
                    if let year = item.year { Text(String(year)).foregroundStyle(SiloColor.secondaryText) }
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
        catch { error = "Couldn’t load episodes from the available providers." }
    }

    @MainActor private func start(_ playable: UnifiedLibraryItem, override: UnifiedProviderID?) {
        guard let decision = UnifiedSourceSelectionPolicy.decide(among: playable.availability, preferences: preferences) else {
            error = "No playable source is available."; return
        }
        if override == nil, case .ask = decision { pendingPlayable = playable; asksForSource = true; return }
        if override == nil, case .preferredUnavailable = decision { pendingPlayable = playable; asksForSource = true; return }
        let primary: UnifiedAvailability?
        switch decision {
        case .ask(let scores):
            primary = scores.first(where: { $0.providerID == override }).flatMap { score in playable.availability.first { $0.providerID == score.providerID } }
        case .selected(let score, _):
            primary = override.flatMap { id in UnifiedSourceSelectionPolicy.manualOverride(providerID: id, among: playable.availability) }
                ?? playable.availability.first { $0.providerID == score.providerID }
        case .preferredUnavailable(_, let scores):
            primary = override.flatMap { id in UnifiedSourceSelectionPolicy.manualOverride(providerID: id, among: playable.availability) }
                ?? scores.first.flatMap { score in playable.availability.first { $0.providerID == score.providerID } }
        }
        guard let primary else { error = "No playable source is available."; return }
        let candidates = playable.availability
        let fallback = UnifiedSourceSelectionPolicy.fallback(afterFailedProvider: primary.providerID,
                                                               among: candidates, preferences: preferences)
        let itemModel = runtime.mediaItem(playable)
        Task {
            var resolvedProvider = primary.providerID
            do {
                let source = try await playback.prepareSource(for: itemModel) {
                    do { return try await runtime.playbackSource(for: primary) }
                    catch {
                        runtime.recordStart(providerID: primary.providerID, succeeded: false)
                        guard let fallback, fallback.providerID != primary.providerID else { throw error }
                        resolvedProvider = fallback.providerID
                        return try await runtime.playbackSource(for: fallback)
                    }
                }
                runtime.recordStart(providerID: resolvedProvider, succeeded: true)
                playback.start(source: source, itemID: itemModel.id, title: itemModel.title, item: itemModel)
            } catch {
                if resolvedProvider != primary.providerID { runtime.recordStart(providerID: resolvedProvider, succeeded: false) }
                self.error = "Couldn’t start playback from the available sources."
            }
        }
    }
}
