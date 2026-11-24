import SwiftUI

/// Movies-only route using the same phone hero, action and below-fold components as Kyro's
/// native detail. The selected provider is a playback reference, not the navigation identity.
struct MovieCinematicDetailView: View {
    let movie: UnifiedLibraryItem
    let runtime: UnifiedLibraryRuntime
    @Environment(PlaybackCoordinator.self) private var playback
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var metadata: [String: MediaItem] = [:]
    @State private var credits = TMDBTitleCredits.empty
    @State private var related: [UnifiedLibraryItem] = []
    @State private var showsNavigationBar = false
    @State private var sourceIntent: MoviePlaybackIntent?
    @State private var showsSources = false
    @State private var error: String?
    @State private var starting = false
    @State private var attemptID: UUID?
    @State private var revision = 0
    @State private var sourceSettings = UnifiedSourceSettingsModel()

    private var sources: [UnifiedAvailability] {
        let connected = Set(runtime.providers.map(\.id))
        return movie.availability.filter { $0.isPlayable && connected.contains($0.providerID) }.map { source in
            var value = source
            if let item = metadata[source.id] {
                value.progress = UnifiedPlaybackProgress(positionSeconds: Double(item.resumePositionTicks) / 10_000_000,
                                                        isPlayed: item.isPlayed)
            }
            return value
        }
    }

    private var resumable: [UnifiedAvailability] { sources.filter { resumePosition($0) > 0 } }
    private var displayedSource: UnifiedAvailability? {
        (resumable + sources).first { metadata[$0.id] != nil } ?? sources.first
    }
    private var display: MediaItem {
        displayedSource.flatMap { metadata[$0.id] } ?? runtime.mediaItem(movie)
    }
    private var loader: SiloArtworkLoader {
        movieArtworkLoader(runtime, providerID: displayedSource?.providerID)
    }

    var body: some View {
        GeometryReader { geometry in
            let heroHeight = SiloDetailScroll.heroHeight(width: geometry.size.width)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 32) {
                    hero(width: geometry.size.width)
                    belowFold
                }
                .padding(.bottom, 40)
            }
            .coordinateSpace(name: SiloDetailScroll.name)
            .ignoresSafeArea(edges: .top)
            .kyroBottomClearance(base: 82)
            .onScrollGeometryChange(for: Bool.self) { scroll in
                DetailNavigationChrome.showsBar(offset: scroll.contentOffset.y + scroll.contentInsets.top,
                                                heroHeight: heroHeight, topInset: geometry.safeAreaInsets.top)
            } action: { _, shows in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { showsNavigationBar = shows }
            }
        }
        .background { SiloDetailPageSurface { artwork(width: 420) } }
        .navigationTitle(showsNavigationBar ? movie.title : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(SiloColor.background, for: .navigationBar)
        .toolbarBackground(showsNavigationBar ? .visible : .hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .task(id: "\(movie.id)|\(runtime.catalogGeneration)|\(revision)") { await loadMetadata() }
        .task(id: movie.externalIDs.tmdb) { await loadCreditsAndRelated() }
        .onChange(of: playback.presentation) { previous, current in
            if previous == .fullscreen && current != .fullscreen { revision &+= 1 }
        }
        .confirmationDialog("Choose a playback source", isPresented: $showsSources, titleVisibility: .visible) {
            ForEach(candidates(for: sourceIntent ?? .play)) { source in
                Button(sourceLabel(source)) { begin(sourceIntent ?? .play, selected: source) }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func artwork(width: CGFloat) -> some View {
        SiloItemArtwork(item: display, loader: loader, style: .hero, targetPixelWidth: width)
    }

    private var creditNames: SiloCreditNames {
        SiloCreditNames(directors: credits.directors.map(\.name), writers: credits.writers.map(\.name),
                        cast: credits.cast.isEmpty ? display.cast.map(\.name) : credits.cast.map(\.name))
    }

    private func hero(width: CGFloat) -> some View {
        let item = display
        return SiloDetailHero(title: movie.title, logo: item.logoURL.map { (urls: [$0], loader: loader) },
                              eyebrow: SiloDetailPresentation.eyebrow(for: item),
                              metadata: SiloDetailPresentation.metadataTokens(
                                facts: SiloDetailPresentation.factsLine(for: item),
                                source: SiloDetailPresentation.sourceTokens(for: item)),
                              overview: item.overview ?? movie.overview,
                              creditText: SiloDetailPresentation.creditText(for: .movie, credits: creditNames),
                              width: width, artwork: { artwork(width: 1200) }, actions: { actions }) {
            if let error {
                Text(error).font(.siloCaption).foregroundStyle(SiloColor.onSurface)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(SiloColor.error.opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private var actions: some View {
        let intent: MoviePlaybackIntent = resumable.isEmpty ? .play : .resume
        return VStack(spacing: 14) {
            SiloPrimaryPillButton(icon: "play.fill", title: intent.rawValue,
                                  action: { begin(intent) }, progress: resumeFraction)
                .disabled(starting || sources.isEmpty)
            if !resumable.isEmpty || sources.count > 1 {
                HStack(alignment: .top, spacing: 20) {
                    if !resumable.isEmpty {
                        SiloLabeledAction(icon: "arrow.counterclockwise", label: "Start Over") { begin(.startOver) }
                    }
                    if sources.count > 1 {
                        SiloLabeledAction(icon: "square.stack", label: "Sources") { choose(.play) }
                    }
                }.disabled(starting)
            }
        }
    }

    private var resumeFraction: Double? {
        guard let source = resumable.first, let duration = metadata[source.id]?.runtimeMinutes ?? movie.runtimeMinutes,
              duration > 0 else { return nil }
        return min(1, resumePosition(source) / (Double(duration) * 60))
    }

    private var cast: [SiloCastEntry] {
        if !credits.cast.isEmpty {
            return credits.cast.map { SiloCastEntry(id: "tmdb-\($0.id)", name: $0.name, role: $0.role,
                                                      portrait: .tmdb(path: $0.profilePath), tmdbPersonID: $0.id) }
        }
        return display.cast.map { SiloCastEntry(id: $0.id, name: $0.name, role: $0.role,
                                                 portrait: .server($0.imageURL), tmdbPersonID: nil) }
    }

    private var belowFold: some View {
        VStack(alignment: .leading, spacing: 32) {
            if !cast.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    SiloDetailSectionHeader(title: "Cast & Crew").padding(.horizontal, SiloMetrics.safePadding)
                    SiloCastRail(cast: cast, loader: loader, service: nil)
                }
            }
            let facts = SiloDetailPresentation.detailFacts(for: display, credits: creditNames)
            if !facts.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    SiloDetailSectionHeader(title: "Details")
                    SiloDetailFactsList(facts: facts)
                }.padding(.horizontal, SiloMetrics.safePadding)
            }
            if !related.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    SiloDetailSectionHeader(title: "More Like This").padding(.horizontal, SiloMetrics.safePadding)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(related) { item in
                                MoviePosterLink(item: item, runtime: runtime).frame(width: HomeFeedMetrics.posterWidth)
                            }
                        }.padding(.horizontal, SiloMetrics.safePadding)
                    }
                }
            }
        }
    }

    private func loadMetadata() async {
        let current = sources
        var resolved = metadata.filter { key, _ in current.contains { $0.id == key } }
        for source in current {
            guard !Task.isCancelled else { return }
            if let item = await runtime.movieMetadata(for: source), !Task.isCancelled {
                resolved[source.id] = item
                metadata = resolved
            }
        }
    }

    private func loadCreditsAndRelated() async {
        guard let id = movie.externalIDs.tmdb.flatMap(Int.init), id > 0 else { return }
        async let titleCredits = TMDBArtworkCatalog.shared.titleCredits(kind: .movie, id: id)
        async let recommendations = TMDBTrendingClient().relatedMovies(tmdbID: id, route: "recommendations", limit: 12)
        if let result = await titleCredits, !Task.isCancelled { credits = result }
        guard let titles = try? await recommendations, !Task.isCancelled else { return }
        let ids = titles.map { String($0.tmdbID) }
        guard !ids.isEmpty,
              let page = try? await runtime.movies(MoviesBrowseQuery(tmdbIDs: Set(ids)), limit: 24),
              !Task.isCancelled else { return }
        related = ids.flatMap { id in page.items.filter { $0.id != movie.id && $0.externalIDs.tmdb == id } }
    }

    private func candidates(for intent: MoviePlaybackIntent) -> [UnifiedAvailability] {
        intent == .resume ? resumable : sources
    }

    private func sourceLabel(_ source: UnifiedAvailability) -> String {
        let name = runtime.providers.first { $0.id == source.providerID }?.name ?? "Source"
        let position = resumePosition(source)
        return position > 0 ? "\(name) · Resume" : name
    }

    private func resumePosition(_ source: UnifiedAvailability) -> Double {
        guard let ticks = PlaybackResumePolicy.ticks(seconds: MoviePlaybackIntent.position(for: source)) else { return 0 }
        return PlaybackResumePolicy.seconds(ticks: ticks,
                                            runtimeMinutes: metadata[source.id]?.runtimeMinutes ?? movie.runtimeMinutes,
                                            isPlayed: source.progress?.isPlayed == true) ?? 0
    }

    private func choose(_ intent: MoviePlaybackIntent) {
        sourceIntent = intent; showsSources = true
    }

    private func begin(_ intent: MoviePlaybackIntent, selected: UnifiedAvailability? = nil) {
        guard !starting else { return }
        var playable = movie
        playable.availability = candidates(for: intent)
        guard !playable.availability.isEmpty else { return }
        let preferences = sourceSettings.preferences
        let controller = UnifiedPlaybackFallbackController(playable: playable, preferences: preferences,
                                                            isManualSelection: selected != nil)
        let primary = selected.flatMap { exact in playable.availability.first { $0.id == exact.id } }
            ?? (playable.availability.count == 1 ? playable.availability.first : controller.initialSelection())
        guard let primary else { choose(intent); return }
        error = nil; starting = true
        launch(primary, intent: intent, controller: controller)
    }

    private func launch(_ source: UnifiedAvailability, intent: MoviePlaybackIntent,
                        controller: UnifiedPlaybackFallbackController) {
        let attempt = UUID()
        attemptID = attempt
        let sessionID = "movies|\(movie.id)|\(source.id)"
        if intent == .startOver && playback.isCurrent(itemID: sessionID) { playback.close() }
        let item = runtime.mediaItem(movie, availability: (resumePosition(source) > 0 ? intent : .startOver).availability(source))
        Task {
            do {
                let resolved = try await playback.prepareSource(for: item) { try await runtime.playbackSource(for: source) }
                runtime.recordStart(providerID: source.providerID, succeeded: true)
                starting = false
                playback.start(source: resolved, itemID: sessionID, title: movie.title, item: item) { reason in
                    failed(source, intent: intent, controller: controller, attempt: attempt, reason: reason)
                }
            } catch {
                failed(source, intent: intent, controller: controller, attempt: attempt, reason: error.localizedDescription)
            }
        }
    }

    private func failed(_ source: UnifiedAvailability, intent: MoviePlaybackIntent,
                        controller: UnifiedPlaybackFallbackController, attempt: UUID, reason: String) {
        guard attemptID == attempt else { return }
        attemptID = nil
        runtime.recordStart(providerID: source.providerID, succeeded: false)
        // The single-source and manual paths bypass policy selection on purpose; never retry
        // the same source or switch a manual selection behind the viewer's back.
        guard !controller.isManualSelection, controller.playable.availability.count > 1 else {
            starting = false; error = reason; return
        }
        switch controller.handleStartupFailure(error: reason) {
        case .start(let next, _): starting = true; launch(next, intent: intent, controller: controller)
        case .manualPrompt(let message), .exhausted(let message):
            starting = false; error = message
        }
    }
}
