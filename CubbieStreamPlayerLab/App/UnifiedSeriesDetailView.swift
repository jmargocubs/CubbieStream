import SwiftUI

// Uses the existing Silo-derived hero, PhoneSeasonChips and episode rail; see
// SeriesDetailViews.swift and docs/silo-agpl-compliance.md for donor attribution.
struct UnifiedSeriesDetailView: View {
    let series: UnifiedLibraryItem
    let runtime: UnifiedLibraryRuntime
    let initialEpisode: SeriesEpisodeSelection?

    @Environment(PlaybackCoordinator.self) private var playback
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var artwork: (key: String, item: MediaItem)?
    @State private var inventory = SeriesInventory()
    @State private var seasons: [MediaItem] = []
    @State private var season: Int?
    @State private var loaded = SeriesSeasonEpisodes()
    @State private var cards: [MediaItem] = []
    @State private var episodesByID: [String: UnifiedLibraryItem] = [:]
    @State private var artworkSources: [String: (provider: UnifiedProviderID, scope: String)] = [:]
    @State private var selectedEpisode: String?
    @State private var viewerPicked = false
    @State private var loadingSeasons = true
    @State private var loadingEpisodes = true
    @State private var showsBar = false
    @State private var showsSources = false
    @State private var expandedSourceEpisode: String?
    @State private var sourceSettings = UnifiedSourceSettingsModel()
    @State private var starting = false
    @State private var attemptID: UUID?
    @State private var error: String?
    @State private var revision = 0
    @State private var triedShelfPlay = false

    private var artworkSource: UnifiedAvailability? { runtime.displayAvailability(for: series) }
    private var artworkKey: String { runtime.artworkSourceKey(for: artworkSource) }
    private var display: MediaItem {
        artwork.flatMap { $0.key == artworkKey ? $0.item : nil } ?? runtime.mediaItem(series)
    }
    private var loader: HayReelArtworkLoader { .unified(runtime, providerID: artworkSource?.providerID) }
    private var current: UnifiedLibraryItem? { selectedEpisode.flatMap { episodesByID[$0] } }
    private var currentCard: MediaItem? { cards.first { $0.id == selectedEpisode } }
    private var showResume: Bool { current.flatMap(MoviePlaybackIntent.resumeSource(for:)) != nil }
    private var playable: Bool { !loadingEpisodes && !starting && current != nil }

    var body: some View {
        GeometryReader { geometry in
            let height = HayReelDetailScroll.heroHeight(width: geometry.size.width)
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 32) {
                        hero(width: geometry.size.width, proxy: proxy)
                        episodesSection.id("episodes")
                        if !display.genres.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                HayReelDetailSectionHeader(title: "Genres")
                                Text(display.genres.joined(separator: " · ")).font(.hayBody)
                                    .foregroundStyle(HayReelColor.secondaryText)
                            }.padding(.horizontal, HayReelMetrics.safePadding)
                        }
                    }.padding(.bottom, 40)
                }
                .coordinateSpace(name: HayReelDetailScroll.name)
                .ignoresSafeArea(edges: .top)
                .kyroBottomClearance(base: 82)
                .onScrollGeometryChange(for: Bool.self) { scroll in
                    DetailNavigationChrome.showsBar(offset: scroll.contentOffset.y + scroll.contentInsets.top,
                                                    heroHeight: height, topInset: geometry.safeAreaInsets.top)
                } action: { _, value in
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { showsBar = value }
                }
            }
        }
        .background { HayReelDetailPageSurface { heroArtwork(width: 420) } }
        .navigationTitle(showsBar ? series.title : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(HayReelColor.background, for: .navigationBar)
        .toolbarBackground(showsBar ? .visible : .hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .task(id: "\(artworkKey)|\(runtime.catalogGeneration)") {
            let source = artworkSource
            let key = runtime.artworkSourceKey(for: source)
            let item = await runtime.displayMediaItem(series, availability: source)
            if !Task.isCancelled, key == artworkKey { artwork = (key, item) }
        }
        .task(id: runtime.catalogGeneration) { await loadInventory() }
        .task(id: SeasonLoadKey(season: season, revision: revision, generation: runtime.catalogGeneration)) {
            guard let season else { return }
            await loadSeason(season)
        }
        .onChange(of: playback.presentation) { previous, current in
            if previous == .fullscreen && current != .fullscreen { revision &+= 1 }
        }
        .sheet(isPresented: $showsSources) { sourcesSheet }
    }

    private struct SeasonLoadKey: Hashable {
        let season: Int?
        let revision: Int
        let generation: Int
    }

    private func heroArtwork(width: CGFloat) -> some View {
        HayReelItemArtwork(item: display, loader: loader, style: .hero, targetPixelWidth: width)
    }

    private func hero(width: CGFloat, proxy: ScrollViewProxy) -> some View {
        HayReelDetailHero(title: series.title, logo: display.logoURL.map { (urls: [$0], loader: loader) },
                       eyebrow: HayReelDetailPresentation.eyebrow(for: display),
                       metadata: HayReelDetailPresentation.metadataTokens(
                        facts: HayReelDetailPresentation.factsLine(for: display),
                        source: SeriesSeasonPresentation.seasonCountText(seasons).map { [$0] } ?? []),
                       overview: display.overview ?? series.overview, creditText: nil,
                       posterItem: (item: display, loader: loader),
                       width: width, artwork: { heroArtwork(width: 1200) }, actions: {
            VStack(spacing: 14) {
                HayReelPrimaryPillButton(icon: "play.fill", title: playTitle, action: {
                    if let current { begin(current) }
                }, progress: currentCard.flatMap(SeriesEpisodeCaption.progress(for:))).disabled(!playable)
                HStack(spacing: 28) {
                    HayReelLabeledAction(icon: "list.bullet", label: "Episodes") {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { proxy.scrollTo("episodes", anchor: .top) }
                    }
                    HayReelLabeledAction(icon: "square.stack", label: "Sources") { openSources() }
                }
            }
        }) {
            if let error {
                Text(error).font(.hayCaption).foregroundStyle(HayReelColor.onSurface)
                    .padding(10).background(HayReelColor.error.opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private var playTitle: String {
        if loadingSeasons || loadingEpisodes { return "Loading Episodes" }
        guard let identity = current?.episode else { return "No Episode Available" }
        return "\(showResume ? "Resume" : "Play") \(SeriesEpisodeCaption.code(season: identity.seasonNumber, episode: identity.episodeNumber))"
    }

    private var episodesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SeriesEpisodesSection(
                seasons: seasons, selectedSeasonID: season.map(String.init), episodes: cards,
                currentEpisodeID: selectedEpisode, currentIsViewerPick: viewerPicked,
                isLoading: loadingEpisodes, isLoadingSeasons: loadingSeasons, isPreparingPlayback: starting,
                loader: loader, episodeLoader: { card in
                    let source = artworkSources[card.id]
                    return .unified(runtime, providerID: source?.provider, expectedScope: source?.scope)
                },
                episodeTitleLineLimit: 2,
                currentIsVerifiedNextUp: current.map { episode in
                    inventory.nextUp.contains { hint in episode.availability.contains { $0.id == hint.sourceID } }
                } ?? false,
                errorMessage: (inventory.partial || loaded.partial) ? "Some episode sources couldn’t be reached." : nil,
                onRetry: { Task { await loadInventory() } },
                onSelectSeason: { item in selectSeason(item.seasonNumber) },
                onSelectEpisode: { item in selectedEpisode = item.id; viewerPicked = true },
                onPlay: { item in
                    selectedEpisode = item.id
                    viewerPicked = true
                    if let episode = episodesByID[item.id] { begin(episode) }
                })
            if (inventory.partial || loaded.partial), !cards.isEmpty {
                Text("Some episode sources couldn’t be reached.").font(.hayCaption)
                    .foregroundStyle(HayReelColor.secondaryText).padding(.horizontal, HayReelMetrics.safePadding)
            }
        }
    }

    private func selectSeason(_ number: Int?) {
        guard season != number else { return }
        season = number
        selectedEpisode = nil
        expandedSourceEpisode = nil
        viewerPicked = false
        loadingEpisodes = number != nil
        cards = []
        loaded = SeriesSeasonEpisodes()
    }

    private func openSources() {
        expandedSourceEpisode = selectedEpisode
        showsSources = true
    }

    private func loadInventory() async {
        loadingSeasons = true
        let result = await runtime.seriesInventory(series)
        guard !Task.isCancelled else { return }
        inventory = result
        seasons = SeriesSeasonPresentation.ordered(result.seasons.keys.map { number in
            MediaItem(id: String(number), title: "", subtitle: "", kind: .series, imageURL: nil,
                      accent: "purple", seasonNumber: number)
        })
        let preferred = season ?? initialEpisode?.season ?? result.nextUp.first?.season
        season = SeriesSeasonPresentation.initialSeason(in: seasons, preferredNumber: preferred)?.seasonNumber
        loadingSeasons = false
        if season == nil { loadingEpisodes = false }
        else { revision &+= 1 }
    }

    private func loadSeason(_ number: Int) async {
        loadingEpisodes = true
        let scopes = (inventory.seasons[number] ?? []).reduce(into: [UnifiedProviderID: String]()) {
            $0[$1.series.providerID] = runtime.homeArtworkScope(for: $1.series.providerID)
        }
        let result = await runtime.seriesSeason(number, inventory: inventory, seriesID: series.id)
        guard !Task.isCancelled, season == number else { return }
        loaded = result
        episodesByID = Dictionary(uniqueKeysWithValues: result.items.map { ($0.id, $0) })
        artworkSources = [:]
        cards = result.items.map { episode in
            let source = runtime.displayAvailability(for: episode)
            if let provider = source?.providerID, let scope = scopes[provider] {
                artworkSources[episode.id] = (provider, scope)
            }
            let raw = source.flatMap { result.providerItems[$0.id] }
            let fallback = runtime.mediaItem(episode, availability: source)
            return MediaItem(id: episode.id, title: raw?.title ?? episode.title, subtitle: "", kind: .episode,
                             imageURL: raw?.imageURL, backdropURL: raw?.backdropURL, thumbURL: raw?.thumbURL,
                             accent: "purple", overview: raw?.overview ?? episode.overview, year: raw?.year ?? episode.year,
                             runtimeMinutes: raw?.runtimeMinutes ?? episode.runtimeMinutes,
                             isPlayed: raw?.isPlayed ?? fallback.isPlayed, resumePositionTicks: fallback.resumePositionTicks,
                             seriesName: series.title, seasonNumber: fallback.seasonNumber, episodeNumber: fallback.episodeNumber)
        }
        let shelf = initialEpisode.flatMap { match($0.sourceID, in: result.items) }
        if selectedEpisode.flatMap({ episodesByID[$0] }) == nil {
            selectedEpisode = shelf?.id
                ?? result.items.first(where: { MoviePlaybackIntent.resumeSource(for: $0) != nil })?.id
                ?? inventory.nextUp.lazy.compactMap { match($0.sourceID, in: result.items) }.first?.id
                ?? result.items.first(where: { !$0.availability.contains { $0.progress?.isPlayed == true } })?.id
                ?? result.items.first?.id
        }
        loadingEpisodes = false
        if let shelf, initialEpisode?.autoplay == true, !triedShelfPlay {
            triedShelfPlay = true
            begin(shelf)
        }
    }

    private func match(_ id: String, in items: [UnifiedLibraryItem]) -> UnifiedLibraryItem? {
        items.first { $0.availability.contains { $0.id == id } }
    }

    private var sourcesSheet: some View {
        NavigationStack {
            List {
                Section("Series availability") {
                    ForEach(series.availability) { source in
                        let numbers = inventory.seasons.keys.sorted().filter { number in
                            inventory.seasons[number]?.contains(where: { $0.series.id == source.id }) == true
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(providerName(source.providerID))
                            Text(numbers.isEmpty ? "No seasons confirmed" : numbers.map(seasonLabel).joined(separator: " · "))
                                .font(.hayCaption).foregroundStyle(HayReelColor.secondaryText)
                        }
                    }
                }
                if seasons.count > 1 {
                    Picker("Season", selection: Binding(get: { season }, set: selectSeason)) {
                        ForEach(seasons) { item in
                            Text(SeriesSeasonPresentation.label(for: item)).tag(item.seasonNumber)
                        }
                    }
                }
                if let season, !loadingEpisodes {
                    Section("\(seasonLabel(season)) episodes") {
                        ForEach(cards) { card in
                            if let episode = episodesByID[card.id] {
                                DisclosureGroup(SeriesEpisodeCaption.railTitle(for: card), isExpanded: Binding(
                                    get: { expandedSourceEpisode == episode.id },
                                    set: { open in
                                        expandedSourceEpisode = open ? episode.id : nil
                                    })) {
                                        ForEach(episode.availability) { source in
                                            Button {
                                                selectedEpisode = episode.id
                                                viewerPicked = true
                                                showsSources = false
                                                begin(episode, exact: source)
                                            } label: {
                                                Label {
                                                    VStack(alignment: .leading, spacing: 4) {
                                                        Text(providerName(source.providerID))
                                                        let facts = sourceFacts(source)
                                                        if !facts.isEmpty {
                                                            Text(facts).font(.hayCaption).foregroundStyle(HayReelColor.secondaryText)
                                                        }
                                                    }
                                                } icon: { Image(systemName: "play.fill") }
                                            }.disabled(starting || !source.isPlayable)
                                        }
                                    }
                            }
                        }
                    }
                }
                if loadingSeasons || loadingEpisodes { ProgressView() }
            }
            .scrollContentBackground(.hidden)
            .background(HayReelColor.background)
            .navigationTitle("Sources")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showsSources = false } } }
        }
    }

    private func seasonLabel(_ number: Int) -> String { number == 0 ? "Specials" : "Season \(number)" }

    private func providerName(_ providerID: UnifiedProviderID) -> String {
        runtime.providers.first { $0.id == providerID }?.name ?? "Connected source"
    }

    private func sourceFacts(_ source: UnifiedAvailability) -> String {
        let item = loaded.providerItems[source.id]
        let metadata = item?.movieMetadata
        let seconds = MoviePlaybackIntent.position(for: source)
        let progress = seconds > 0 ? "Resume \(Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond)))"
            : (source.progress?.isPlayed == true ? "Watched" : nil)
        let facts = [metadata?.height.map { "\($0)p" }, MovieProviderMetadata.videoRangeLabel(metadata?.videoRange),
                     metadata?.audioCodec?.uppercased(), item?.runtimeMinutes.map { "\($0) min" }, progress]
        return facts.compactMap { $0 }.joined(separator: " · ")
    }

    private func begin(_ episode: UnifiedLibraryItem, exact: UnifiedAvailability? = nil) {
        guard !starting else { return }
        var candidateEpisode = episode
        let resumable = episode.availability.filter { source in
            let position = MoviePlaybackIntent.position(for: source)
            let duration = loaded.providerItems[source.id]?.runtimeMinutes ?? episode.runtimeMinutes
            return source.isPlayable && position > 0 && duration.map { position < Double($0) * 60 } != false
        }
        if exact == nil, !resumable.isEmpty { candidateEpisode.availability = resumable }
        let controller = UnifiedPlaybackFallbackController(playable: candidateEpisode, preferences: sourceSettings.preferences,
                                                            isManualSelection: exact != nil)
        let playable = candidateEpisode.availability.filter(\.isPlayable)
        let primary: UnifiedAvailability?
        if let exact { primary = playable.first { $0.id == exact.id } }
        else { primary = playable.count == 1 ? playable.first : controller.initialSelection() }
        guard let primary else {
            selectedEpisode = episode.id
            openSources()
            return
        }
        error = nil
        launch(primary, controller: controller)
    }

    private func launch(_ source: UnifiedAvailability, controller: UnifiedPlaybackFallbackController) {
        starting = true
        let token = UUID()
        attemptID = token
        let episode = controller.playable
        var playable = episode
        playable.runtimeMinutes = loaded.providerItems[source.id]?.runtimeMinutes ?? episode.runtimeMinutes
        let intent: MoviePlaybackIntent = playable.runtimeMinutes.map {
            MoviePlaybackIntent.position(for: source) >= Double($0) * 60
        } == true ? .startOver : .resume
        let item = runtime.mediaItem(playable, availability: intent.availability(source))
        let sessionID = "shows|\(episode.id)|\(source.id)"
        Task {
            do {
                let resolved = try await playback.prepareSource(for: item, artwork: display, loader: loader) { try await runtime.playbackSource(for: source) }
                guard attemptID == token else { return }
                runtime.recordStart(providerID: source.providerID, succeeded: true)
                starting = false
                playback.start(source: resolved, itemID: sessionID, title: episode.title, item: item) { reason in
                    failed(source, controller: controller, token: token, reason: reason)
                }
            } catch {
                failed(source, controller: controller, token: token, reason: error.localizedDescription)
            }
        }
    }

    private func failed(_ source: UnifiedAvailability, controller: UnifiedPlaybackFallbackController,
                        token: UUID, reason: String) {
        guard attemptID == token else { return }
        attemptID = nil
        runtime.recordStart(providerID: source.providerID, succeeded: false)
        guard !controller.isManualSelection, controller.playable.availability.count > 1 else {
            starting = false; error = reason; return
        }
        switch controller.handleStartupFailure(error: reason) {
        case .start(let next, _): launch(next, controller: controller)
        case .manualPrompt(let message), .exhausted(let message):
            starting = false; error = message
        }
    }
}
