import SwiftUI

/// Movies-only route using the same phone hero, action and below-fold components as Kyro's
/// native detail. The selected provider is a playback reference, not the navigation identity.
struct MovieCinematicDetailView: View {
    let movie: UnifiedLibraryItem
    let runtime: UnifiedLibraryRuntime
    var autoplayResume = false
    @Environment(PlaybackCoordinator.self) private var playback
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var metadata: [String: MediaItem] = [:]
    @State private var artworkScopes: [String: String] = [:]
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
    @State private var attemptedAutoplay = false
    @State private var trailers: [TMDBTrendingClient.Trailer] = []
    @AppStorage("hayreel.detail.favorites") private var favoriteIDs = ""
    @AppStorage("hayreel.detail.watchlist") private var watchlistIDs = ""
    @AppStorage("hayreel.detail.watched") private var watchedIDs = ""

    private var detailKey: String { movie.externalIDs.tmdb.map { "tmdb-\($0)" } ?? movie.id }
    private func contains(_ list: String) -> Bool {
        list.split(separator: ",").contains { $0 == detailKey }
    }
    private func toggle(_ list: inout String) {
        var ids = list.split(separator: ",").map(String.init)
        if ids.contains(detailKey) { ids.removeAll { $0 == detailKey } } else { ids.append(detailKey) }
        list = ids.joined(separator: ",")
    }
    private var isFavorite: Bool { contains(favoriteIDs) || display.isFavorite }
    private var isWatchlisted: Bool { contains(watchlistIDs) }
    private var isWatched: Bool { contains(watchedIDs) || display.isPlayed }

    private var sources: [UnifiedAvailability] {
        let connected = Set(runtime.providers.map(\.id))
        return movie.availability.filter { $0.isPlayable && connected.contains($0.providerID) }.map { source in
            var value = source
            if let item = metadata[source.id] {
                value.progress = UnifiedPlaybackProgress(positionSeconds: Double(item.resumePositionTicks) / 10_000_000,
                                                        isPlayed: item.isPlayed)
                if let height = item.movieMetadata?.height, height > 0 {
                    value.quality = UnifiedQuality(height: height, bitrate: source.quality?.bitrate)
                }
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
    private var loader: HayReelArtworkLoader {
        let source = displayedSource
        return .unified(runtime, providerID: source?.providerID, expectedScope: source.flatMap { artworkScopes[$0.id] })
    }

    var body: some View {
        GeometryReader { geometry in
            let heroHeight = HayReelDetailScroll.heroHeight(width: geometry.size.width)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 32) {
                    hero(width: geometry.size.width)
                    belowFold
                }
                .padding(.bottom, 40)
            }
            .coordinateSpace(name: HayReelDetailScroll.name)
            .ignoresSafeArea(edges: .top)
            .kyroBottomClearance(base: 82)
            .onScrollGeometryChange(for: Bool.self) { scroll in
                DetailNavigationChrome.showsBar(offset: scroll.contentOffset.y + scroll.contentInsets.top,
                                                heroHeight: heroHeight, topInset: geometry.safeAreaInsets.top)
            } action: { _, shows in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { showsNavigationBar = shows }
            }
        }
        .background { HayReelDetailPageSurface { artwork(width: 420) } }
        .navigationTitle(showsNavigationBar ? movie.title : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(HayReelColor.background, for: .navigationBar)
        .toolbarBackground(showsNavigationBar ? .visible : .hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .task(id: "\(movie.id)|\(runtime.catalogGeneration)|\(revision)") { await loadMetadata() }
        .task(id: "\(movie.id)|\(runtime.catalogGeneration)") { await runtime.prewarmNativeMovieDetail(movie) }
        .task(id: movie.externalIDs.tmdb) { await loadCreditsAndRelated() }
        .task {
            guard autoplayResume, !attemptedAutoplay else { return }
            attemptedAutoplay = true
            if !resumable.isEmpty { begin(.resume) }
        }
        .onChange(of: playback.presentation) { previous, current in
            if previous == .fullscreen && current != .fullscreen { revision &+= 1 }
        }
        .sheet(isPresented: $showsSources) { sourcePicker }
    }

    private func artwork(width: CGFloat) -> some View {
        HayReelItemArtwork(item: display, loader: loader, style: .hero, targetPixelWidth: width)
    }

    private var creditNames: HayReelCreditNames {
        HayReelCreditNames(directors: credits.directors.map(\.name), writers: credits.writers.map(\.name),
                        cast: credits.cast.isEmpty ? display.cast.map(\.name) : credits.cast.map(\.name))
    }

    private func hero(width: CGFloat) -> some View {
        let item = display
        return HayReelDetailHero(title: movie.title, logo: item.logoURL.map { (urls: [$0], loader: loader) },
                              eyebrow: HayReelDetailPresentation.eyebrow(for: item),
                              metadata: HayReelDetailPresentation.metadataTokens(
                                facts: HayReelDetailPresentation.factsLine(for: item),
                                source: HayReelDetailPresentation.sourceTokens(for: item)
                                    + (item.movieMetadata?.criticRating.map { ["\(Int($0.rounded()))% critics"] } ?? [])),
                              overview: item.overview ?? movie.overview,
                              creditText: HayReelDetailPresentation.creditText(for: .movie, credits: creditNames),
                              posterItem: (item: item, loader: loader),
                              width: width, artwork: { artwork(width: 1200) }, actions: { actions }) {
            if let error {
                Text(error).font(.hayCaption).foregroundStyle(HayReelColor.onSurface)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(HayReelColor.error.opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private var actions: some View {
        let intent: MoviePlaybackIntent = resumable.isEmpty ? .play : .resume
        return VStack(spacing: 14) {
            HayReelPrimaryPillButton(icon: "play.fill", title: intent.rawValue,
                                  action: { begin(intent) }, progress: resumeFraction)
                .disabled(starting || sources.isEmpty)
            HStack(alignment: .top, spacing: 12) {
                HayReelLabeledAction(icon: isFavorite ? "heart.fill" : "heart", label: "Favorite") {
                    toggle(&favoriteIDs)
                }
                HayReelLabeledAction(icon: isWatchlisted ? "bookmark.fill" : "bookmark", label: "Watchlist") {
                    toggle(&watchlistIDs)
                }
                HayReelLabeledAction(icon: isWatched ? "checkmark.circle.fill" : "checkmark.circle", label: "Watched") {
                    toggle(&watchedIDs)
                }
                Menu {
                    if !resumable.isEmpty {
                        Button { begin(.startOver) } label: {
                            Label("Start Over", systemImage: "arrow.counterclockwise")
                        }
                    }
                    if sources.count > 1 {
                        Button { choose(.play) } label: {
                            Label("Choose Source", systemImage: "square.stack")
                        }
                    }
                    ShareLink(item: movie.title) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                } label: {
                    VStack(spacing: 8) {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(HayReelColor.onSurface)
                            .frame(width: 46, height: 46)
                            .background(HayReelColor.surfaceElevated,
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(HayReelColor.outline, lineWidth: 1))
                        Text("More").font(.caption2.weight(.medium))
                            .foregroundStyle(HayReelColor.secondaryText)
                    }
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .contentShape(Rectangle())
                }
            }.disabled(starting)
        }
    }

    private var resumeFraction: Double? {
        guard let source = resumable.first, let duration = metadata[source.id]?.runtimeMinutes ?? movie.runtimeMinutes,
              duration > 0 else { return nil }
        return min(1, resumePosition(source) / (Double(duration) * 60))
    }

    private var cast: [HayReelCastEntry] {
        if !credits.cast.isEmpty {
            return credits.cast.map { HayReelCastEntry(id: "tmdb-\($0.id)", name: $0.name, role: $0.role,
                                                      portrait: .tmdb(path: $0.profilePath), tmdbPersonID: $0.id) }
        }
        return display.cast.map { HayReelCastEntry(id: $0.id, name: $0.name, role: $0.role,
                                                 portrait: .server($0.imageURL), tmdbPersonID: nil) }
    }

    private var belowFold: some View {
        VStack(alignment: .leading, spacing: 32) {
            versionSection
            if !cast.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    HayReelDetailSectionHeader(title: "Cast & Crew").padding(.horizontal, HayReelMetrics.safePadding)
                    HayReelCastRail(cast: cast, loader: loader, service: nil)
                }
            }
            if !trailers.isEmpty { trailersSection }
            if !related.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    HayReelDetailSectionHeader(title: "More Like This").padding(.horizontal, HayReelMetrics.safePadding)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(related) { item in
                                MoviePosterLink(item: item, runtime: runtime).frame(width: HomeFeedMetrics.posterWidth)
                            }
                        }.padding(.horizontal, HayReelMetrics.safePadding)
                    }
                }
            }
            let facts = HayReelDetailPresentation.detailFacts(for: display, credits: creditNames)
            if !facts.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    HayReelDetailSectionHeader(title: "Details")
                    HayReelDetailFactsList(facts: facts)
                }.padding(.horizontal, HayReelMetrics.safePadding)
            }
            mediaInfoSection
        }
    }

    @ViewBuilder private var versionSection: some View {
        if !sources.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                HayReelDetailSectionHeader(title: "Version")
                VStack(spacing: 0) {
                    ForEach(sources) { source in
                        HStack(spacing: 12) {
                            Image(systemName: "play.rectangle.fill")
                                .foregroundStyle(KyroTheme.highlight)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(runtime.providers.first { $0.id == source.providerID }?.name ?? "Connected source")
                                    .font(.haySubheadline).foregroundStyle(HayReelColor.onSurface)
                                let facts = sourceFacts(source)
                                Text(facts.isEmpty ? "Direct play" : facts.joined(separator: " · "))
                                    .font(.hayCaption).foregroundStyle(HayReelColor.secondaryText)
                            }
                            Spacer()
                            Button { begin(resumable.contains(source) ? .resume : .play, selected: source) } label: {
                                Image(systemName: "play.fill")
                                    .foregroundStyle(HayReelColor.onSurface)
                                    .frame(width: 40, height: 40)
                                    .background(HayReelColor.chromeRestingFill, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .disabled(starting)
                            .accessibilityLabel("Play this version")
                        }
                        .padding(.vertical, 12)
                        if source.id != sources.last?.id { Divider().overlay(HayReelColor.outline) }
                    }
                    Divider().overlay(HayReelColor.outline)
                    infoRow(icon: "speaker.wave.2.fill", title: "Audio", value: audioSummary)
                    Divider().overlay(HayReelColor.outline)
                    infoRow(icon: "captions.bubble.fill", title: "Subtitles",
                            value: "Selectable in the player when available")
                }
                .padding(.horizontal, 16)
                .background(HayReelColor.surfaceVariant, in: RoundedRectangle(cornerRadius: 18))
            }
            .padding(.horizontal, HayReelMetrics.safePadding)
        }
    }

    private var audioSummary: String {
        let details = display.movieMetadata
        var parts: [String] = []
        if let codec = details?.audioCodec?.trimmingCharacters(in: .whitespacesAndNewlines), !codec.isEmpty {
            parts.append(codec.uppercased())
        }
        if let channels = details?.audioChannels, channels > 0 {
            parts.append(channels == 6 ? "5.1" : channels == 8 ? "7.1" : "\(channels) channels")
        }
        return parts.isEmpty ? "Original audio" : parts.joined(separator: " · ")
    }

    private func infoRow(icon: String, title: String, value: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(KyroTheme.highlight)
            Text(title).font(.haySubheadline).foregroundStyle(HayReelColor.onSurface)
            Spacer()
            Text(value).font(.hayCaption).foregroundStyle(HayReelColor.secondaryText)
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 12)
    }

    private var trailersSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HayReelDetailSectionHeader(title: "Trailers").padding(.horizontal, HayReelMetrics.safePadding)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(trailers) { trailer in
                        if let url = trailer.url {
                            Link(destination: url) {
                                VStack(alignment: .leading, spacing: 8) {
                                    ZStack {
                                        AsyncImage(url: trailer.thumbnailURL) { image in
                                            image.resizable().scaledToFill()
                                        } placeholder: {
                                            HayReelColor.surfaceVariant
                                        }
                                        .frame(width: 240, height: 135)
                                        .clipped()
                                        Image(systemName: "play.circle.fill")
                                            .font(.system(size: 44))
                                            .foregroundStyle(.white.opacity(0.92))
                                            .shadow(radius: 8)
                                    }
                                    .clipShape(RoundedRectangle(cornerRadius: 14))
                                    Text(trailer.name)
                                        .font(.hayCaption).foregroundStyle(HayReelColor.secondaryText)
                                        .lineLimit(2).frame(width: 240, alignment: .leading)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }.padding(.horizontal, HayReelMetrics.safePadding)
            }
        }
    }

    private var mediaInfoRows: [(String, String)] {
        let details = display.movieMetadata
        var rows: [(String, String)] = []
        if let width = details?.width, let height = details?.height, width > 0, height > 0 {
            rows.append(("Resolution", "\(width) × \(height)"))
        }
        if let range = MovieProviderMetadata.videoRangeLabel(details?.videoRange) {
            rows.append(("Video", range))
        }
        rows.append(("Audio", audioSummary))
        if let runtime = HayReelDetailPresentation.runtime(minutes: display.runtimeMinutes ?? movie.runtimeMinutes) {
            rows.append(("Runtime", runtime))
        }
        if !display.genres.isEmpty { rows.append(("Genres", display.genres.joined(separator: ", "))) }
        if let provider = displayedSource.flatMap({ source in
            runtime.providers.first { $0.id == source.providerID }?.name
        }) { rows.append(("Source", provider)) }
        return rows
    }

    @ViewBuilder private var mediaInfoSection: some View {
        let rows = mediaInfoRows
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                HayReelDetailSectionHeader(title: "Media Info")
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        HStack {
                            Text(row.0).font(.haySubheadline).foregroundStyle(HayReelColor.secondaryText)
                            Spacer()
                            Text(row.1).font(.haySubheadline).foregroundStyle(HayReelColor.onSurface)
                                .multilineTextAlignment(.trailing)
                        }
                        .padding(.vertical, 11)
                        if index != rows.count - 1 { Divider().overlay(HayReelColor.outline) }
                    }
                }
                .padding(.horizontal, 16)
                .background(HayReelColor.surfaceVariant, in: RoundedRectangle(cornerRadius: 18))
            }
            .padding(.horizontal, HayReelMetrics.safePadding)
        }
    }

    private func loadMetadata() async {
        let current = sources
        let order = ([displayedSource].compactMap { $0 } + current.filter { $0.id != displayedSource?.id })
        metadata = metadata.filter { key, _ in current.contains { $0.id == key } }
        for source in order {
            if Task.isCancelled { return }
            let scope = runtime.homeArtworkScope(for: source.providerID)
            if let item = await runtime.movieMetadata(for: source), !Task.isCancelled,
               scope == runtime.homeArtworkScope(for: source.providerID) {
                artworkScopes[source.id] = scope
                metadata[source.id] = item
            }
        }
    }

    private func loadCreditsAndRelated() async {
        guard let id = movie.externalIDs.tmdb.flatMap(Int.init), id > 0 else { return }
        async let titleCredits = TMDBArtworkCatalog.shared.titleCredits(kind: .movie, id: id)
        async let titleTrailers = TMDBTrendingClient().trailers(kind: .movie, tmdbID: id)
        if let result = try? await titleTrailers, !Task.isCancelled { trailers = result }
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

    private var sourcePicker: some View {
        let intent = sourceIntent ?? .play
        return NavigationStack {
            List(candidates(for: intent)) { source in
                Button {
                    showsSources = false
                    begin(intent, selected: source)
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(runtime.providers.first { $0.id == source.providerID }?.name ?? "Source")
                                .font(.haySubheadline).foregroundStyle(HayReelColor.onSurface)
                            let facts = sourceFacts(source)
                            if !facts.isEmpty {
                                Text(facts.joined(separator: " · "))
                                    .font(.hayCaption).foregroundStyle(HayReelColor.secondaryText)
                            }
                            if resumePosition(source) > 0, intent != .startOver {
                                let seconds = Int(resumePosition(source))
                                Text(seconds >= 60 ? "Resume at \(HomeFeedMeta.runtime(minutes: seconds / 60))" : "Resume at \(seconds)s")
                                    .font(.hayCaption).foregroundStyle(HayReelColor.secondaryText)
                            }
                        }
                        Spacer()
                        Image(systemName: "play.fill").foregroundStyle(HayReelColor.onSurface).accessibilityHidden(true)
                    }
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
            .navigationTitle("Sources").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showsSources = false } } }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func sourceFacts(_ source: UnifiedAvailability) -> [String] {
        let details = metadata[source.id]?.movieMetadata
        var facts: [String] = []
        if let height = source.quality?.height, height > 0 {
            if let width = details?.width, width > 0 { facts.append("\(width) × \(height)") }
            else { facts.append("\(height)p") }
        }
        if let range = MovieProviderMetadata.videoRangeLabel(details?.videoRange) { facts.append(range) }
        if let codec = details?.audioCodec?.trimmingCharacters(in: .whitespacesAndNewlines), !codec.isEmpty {
            facts.append(codec.uppercased())
        }
        if let channels = details?.audioChannels, channels > 0 { facts.append("\(channels) ch") }
        return facts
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
                let resolved = try await playback.prepareSource(for: item, artwork: display, loader: loader) { try await runtime.playbackSource(for: source) }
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
