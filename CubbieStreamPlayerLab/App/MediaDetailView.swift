import SwiftUI
import UIKit

// HayReel media detail page over LibraryService + PlaybackCoordinator.
// Behavior: hero, play/resume, secondary jumps, series episode rail, cast, facts, related.

struct MediaDetailView: View {
    let item: MediaItem
    let service: LibraryService
    var requiredSessionScope: String? = nil

    init(item: MediaItem, service: LibraryService, requiredSessionScope: String? = nil) {
        self.item = item
        self.service = service
        self.requiredSessionScope = requiredSessionScope
        _itemSessionScope = State(initialValue: service.artworkScope)
    }

    @Environment(PlaybackCoordinator.self) private var playback
    @Environment(HayReelDownloadStore.self) private var downloads
    @Environment(HayReelWatchTogetherStore.self) private var watchTogether
    @Environment(HayReelRequestStore.self) private var requests
    @Environment(ProfileSession.self) private var profiles
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var seasons: [MediaItem] = []
    @State private var episodes: [MediaItem] = []
    @State private var selectedSeasonID: String?
    @State private var isLoadingEpisodes = false
    @State private var isPreparingPlayback = false
    @State private var detailError: String?
    @State private var itemSessionScope: String
    @State private var fetchedNextUp: MediaItem?
    @State private var nextUpPhase: DetailFetchPhase = .pending
    @State private var nextUpScope: String?
    @State private var seasonPhase: DetailFetchPhase = .pending
    @State private var premierePhase: DetailFetchPhase = .pending
    @State private var premiereEpisodes: [MediaItem] = []
    @State private var premiereScope: String?
    @State private var episodeListScope: String?
    @State private var titleCredits = TMDBTitleCredits.empty
    @State private var showsNavigationBar = false
    @State private var relatedTMDBID: Int?
    @State private var seasonRequests = SeriesSeasonRequestGuard()
    /// Episode the viewer picked in the rail; nil follows the policy pick.
    @State private var selectedEpisodeID: String?
    @State private var hostedWatchTogether: HayReelWatchTogetherSession?

    private var librarySessionMatches: Bool {
        itemSessionScope == service.artworkScope &&
        (requiredSessionScope == nil || requiredSessionScope == service.artworkScope)
    }

    var body: some View {
        GeometryReader { geometry in
            let heroHeight = HayReelDetailScroll.heroHeight(width: geometry.size.width)
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 24) {
                        hero(width: geometry.size.width, proxy: proxy)
                        belowFold
                    }
                    .padding(.bottom, 48)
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
        }
        .background {
            HayReelDetailPageSurface {
                HayReelItemArtwork(item: item, loader: .library(service), style: .hero, targetPixelWidth: 420)
            }
        }
        .navigationTitle(showsNavigationBar ? item.title : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(HayReelColor.background, for: .navigationBar)
        .toolbarBackground(showsNavigationBar ? .visible : .hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .sheet(item: $hostedWatchTogether) { session in
            HayReelWatchTogetherHostSheet(session: session) {
                hostedWatchTogether = nil
            }
        }
        .task(id: "\(item.id)|\(service.artworkScope)") {
            guard librarySessionMatches, item.kind == .movie || item.kind == .episode else { return }
            await service.prewarmPlaybackSource(for: item)
        }
        .task(id: "\(item.id)|\(service.artworkScope)") {
            fetchedNextUp = nil
            nextUpPhase = .pending
            nextUpScope = nil
            seasonPhase = .pending
            premierePhase = .pending
            premiereEpisodes = []
            premiereScope = nil
            episodeListScope = nil
            seasonRequests.cancel()
            selectedEpisodeID = nil
            seasons = []
            episodes = []
            selectedSeasonID = nil
            detailError = nil
            guard item.kind == .series else {
                nextUpPhase = .ready
                seasonPhase = .ready
                premierePhase = .ready
                return
            }
            let scope = service.artworkScope
            guard librarySessionMatches else {
                nextUpPhase = .failed
                seasonPhase = .failed
                premierePhase = .failed
                return
            }
            isLoadingEpisodes = true
            async let nextUpResult = fetchNextUpResult()
            async let seasonResult = fetchSeasonResult()
            let nextUp = await nextUpResult
            let seasonLoaded = await seasonResult
            guard !Task.isCancelled, service.artworkScope == scope, librarySessionMatches else { return }
            switch nextUp {
            case .success(let fetched):
                fetchedNextUp = fetched
                nextUpPhase = .ready
                nextUpScope = scope
            case .failure:
                fetchedNextUp = nil
                nextUpPhase = .failed
            }
            switch seasonLoaded {
            case .failure(let error):
                seasonPhase = .failed
                premierePhase = .failed
                isLoadingEpisodes = false
                detailError = error.localizedDescription
            case .success(let rawSeasons):
                let loaded = SeriesSeasonPresentation.ordered(rawSeasons)
                seasons = loaded
                seasonPhase = .ready
                // Open the season holding the viewer's next episode, else the first season.
                let initial = SeriesSeasonPresentation.initialSeason(in: loaded, preferredNumber: fetchedNextUp?.seasonNumber)
                let premiere = loaded.first(where: { $0.seasonNumber == 1 })
                if let premiere {
                    do {
                        let loadedEpisodes = try await service.episodes(for: item, season: premiere)
                        guard !Task.isCancelled, service.artworkScope == scope, librarySessionMatches else { return }
                        premiereEpisodes = loadedEpisodes
                        premierePhase = .ready
                        premiereScope = scope
                        if initial?.id == premiere.id {
                            seasonRequests.begin(premiere.id)
                            episodes = loadedEpisodes
                            selectedSeasonID = premiere.id
                            episodeListScope = scope
                            isLoadingEpisodes = false
                        }
                    } catch {
                        guard !Task.isCancelled else { return }
                        premierePhase = .failed
                        isLoadingEpisodes = false
                        detailError = error.localizedDescription
                    }
                } else {
                    premiereEpisodes = []
                    premierePhase = .ready
                }
                if let initial, initial.id != premiere?.id {
                    await loadEpisodes(for: initial)
                } else {
                    isLoadingEpisodes = false
                }
            }
        }
        .task(id: "related|\(item.id)|\(service.artworkScope)") {
            relatedTMDBID = nil
            guard let kind = RelatedTitleOrder.kind(for: item.kind) else { return }
            let scope = service.artworkScope
            let identity = await service.tmdbID(for: item)
            guard !Task.isCancelled, scope == service.artworkScope,
                  librarySessionMatches, kind == .movie || kind == .tv else { return }
            relatedTMDBID = identity
        }
        .task(id: "\(item.kind.rawValue):\(item.tmdbID ?? 0)") {
            let kind: TrendingKind
            switch item.kind {
            case .movie: kind = .movie
            case .series: kind = .tv
            default: titleCredits = .empty; return
            }
            guard let id = item.tmdbID, id > 0 else { titleCredits = .empty; return }
            let result = await TMDBArtworkCatalog.shared.titleCredits(kind: kind, id: id) ?? .empty
            guard !Task.isCancelled else { return }
            titleCredits = result
        }
    }

    // MARK: - Hero

    private var seasonCount: Int? {
        let count = SeriesSeasonPresentation.ordered(seasons).filter { ($0.seasonNumber ?? 0) > 0 }.count
        return count > 0 ? count : nil
    }

    private var creditNames: HayReelCreditNames {
        HayReelCreditNames(directors: titleCredits.directors.map(\.name), writers: titleCredits.writers.map(\.name),
                           creators: titleCredits.creators.map(\.name),
                           cast: titleCredits.cast.isEmpty ? item.cast.map(\.name) : titleCredits.cast.map(\.name))
    }

    private func hero(width: CGFloat, proxy: ScrollViewProxy) -> some View {
        let facts = HayReelDetailPresentation.factsLine(for: item, seasonCount: seasonCount)
        let tokens = HayReelDetailPresentation.metadataTokens(
            facts: facts,
            source: HayReelDetailPresentation.sourceTokens(for: item)
        )
        return HayReelDetailHero(
            title: item.title,
            logo: item.logoURL.map { (urls: [$0], loader: HayReelArtworkLoader.library(service)) },
            eyebrow: HayReelDetailPresentation.eyebrow(for: item),
            metadata: tokens,
            overview: item.overview,
            creditText: HayReelDetailPresentation.creditText(for: item.kind, credits: creditNames),
            posterItem: (item: item, loader: HayReelArtworkLoader.library(service)),
            width: width,
            artwork: { HayReelItemArtwork(item: item, loader: .library(service), style: .hero, targetPixelWidth: 1200) },
            actions: { actionStack(proxy: proxy) },
            belowOverview: { errorBanner })
    }

    @ViewBuilder private var errorBanner: some View {
        if let detailError {
            Text(detailError)
                .font(.caption)
                .foregroundStyle(HayReelColor.onSurface)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(HayReelColor.error.opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private var seriesPrimary: DetailSeriesPrimary {
        DetailPresentationPolicy.seriesPrimaryAction(
            seriesID: item.id,
            sessionMatches: librarySessionMatches,
            nextUp: lookup(nextUpPhase, fetchedNextUp),
            seasons: lookup(seasonPhase, seasons),
            premiereEpisodes: lookup(premierePhase, premiereEpisodes))
    }

    private func lookup<T: Equatable>(_ phase: DetailFetchPhase, _ value: T) -> DetailLookup<T> {
        switch phase {
        case .pending: .pending
        case .failed: .failed
        case .ready: .ready(value)
        }
    }

    /// The episode the primary button plays on a series page: the viewer's pick from the rail, else
    /// the verified Next Up / premiere from `DetailPresentationPolicy`.
    private var currentEpisode: MediaItem? {
        let policy: MediaItem? = {
            if case .play(let episode) = seriesPrimary { return episode }
            return nil
        }()
        return HayReelEpisodeSelection.current(selectedID: selectedEpisodeID, loadedEpisodes: episodes, policyEpisode: policy)
    }

    private var currentIsViewerPick: Bool {
        guard let selectedEpisodeID else { return false }
        return currentEpisode?.id == selectedEpisodeID
    }

    /// The item the primary button plays: the movie/episode itself, or the series' current episode.
    private var primaryPlayable: MediaItem? {
        guard librarySessionMatches else { return nil }
        if item.kind == .series { return currentEpisode }
        return DetailPresentationPolicy.playableItem(for: item, verifiedNextEpisode: nil)
    }

    @ViewBuilder private func actionStack(proxy: ScrollViewProxy) -> some View {
        VStack(spacing: 14) {
            primaryButton
            if !librarySessionMatches {
                Text(DetailPresentationPolicy.availabilityMessage(.sessionChanged))
                    .font(.subheadline).foregroundStyle(HayReelColor.secondaryText).multilineTextAlignment(.center)
            } else if item.kind == .series, primaryPlayable == nil, case .unavailable(let availability) = seriesPrimary,
                      availability != .checking {
                Text(DetailPresentationPolicy.availabilityMessage(availability))
                    .font(.footnote).foregroundStyle(HayReelColor.secondaryText).multilineTextAlignment(.center)
            }
            HayReelLabeledActionRow {
                if let playable = primaryPlayable, DetailPresentationPolicy.hasResumeProgress(playable) {
                    HayReelLabeledAction(icon: "arrow.counterclockwise", label: "Start Over",
                                         accessibilityLabelOverride: "Start over from the beginning") {
                        Task { await startPlayback(playable, fromStart: true) }
                    }
                }
                if let playable = primaryPlayable, HayReelDownloadPresentation.canEnqueue(kind: playable.kind) {
                    HayReelLabeledAction(icon: downloadActionIcon(for: playable),
                                         label: downloadActionLabel(for: playable),
                                         accessibilityLabelOverride: downloadActionAccessibility(for: playable)) {
                        handleDownloadAction(for: playable)
                    }
                }
                if let playable = primaryPlayable,
                   HayReelWatchTogetherPresentation.canStart(kind: playable.kind) {
                    HayReelLabeledAction(icon: "person.2.wave.2",
                                         label: "Together",
                                         accessibilityLabelOverride: "Watch Together with nearby devices") {
                        startWatchTogether(for: playable)
                    }
                }
                if HayReelRequestPresentation.canRequest(kind: item.kind), item.tmdbID != nil {
                    HayReelLabeledAction(icon: requestActionIcon,
                                         label: requestActionLabel,
                                         accessibilityLabelOverride: requestActionAccessibility) {
                        Task { await submitRequest() }
                    }
                }
                if item.kind == .series {
                    HayReelLabeledAction(icon: "list.bullet.rectangle", label: "Episodes") {
                        withAnimation(reduceMotion ? nil : .easeInOut) { proxy.scrollTo(DetailAnchor.episodes, anchor: .top) }
                    }
                }
                if !castEntries.isEmpty {
                    HayReelLabeledAction(icon: "person.2", label: "Cast") {
                        withAnimation(reduceMotion ? nil : .easeInOut) { proxy.scrollTo(DetailAnchor.cast, anchor: .top) }
                    }
                }
                HayReelLabeledAction(icon: "info.circle", label: "Details") {
                    withAnimation(reduceMotion ? nil : .easeInOut) { proxy.scrollTo(DetailAnchor.details, anchor: .top) }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var primaryButton: some View {
        if let playable = primaryPlayable {
            let resuming = DetailPresentationPolicy.hasResumeProgress(playable)
            let title = item.kind == .series
                ? HayReelDetailPresentation.episodePlayLabel(playable, isResuming: resuming)
                : HayReelDetailPresentation.itemPlayLabel(isResuming: resuming)
            HayReelPrimaryPillButton(icon: isPreparingPlayback ? "hourglass" : "play.fill",
                                     title: isPreparingPlayback ? "Preparing…" : title,
                                     action: { Task { await startPlayback(playable) } },
                                     progress: resuming ? DetailPresentationPolicy.progressFraction(playable) : nil)
                .disabled(isPreparingPlayback)
                .accessibilityLabel([isPreparingPlayback ? "Preparing" : title,
                                     item.kind == .series ? DetailPresentationPolicy.episodeActionTitle(playable) : nil]
                    .compactMap { $0 }.joined(separator: ", "))
                .accessibilityHint("Starts playback immediately")
        } else {
            let checking = librarySessionMatches && item.kind == .series && seriesPrimary == .unavailable(.checking)
            HayReelPrimaryPillButton(icon: "play.fill", title: checking ? "Loading episodes…" : "Play", action: {})
                .disabled(true)
                .opacity(0.55)
        }
    }

    // MARK: - Below the fold

    private enum DetailAnchor: Hashable { case episodes, cast, details }

    private var belowFold: some View {
        VStack(alignment: .leading, spacing: 28) {
            if item.kind == .series { episodeSection.id(DetailAnchor.episodes) }
            if !castEntries.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    HayReelDetailSectionHeader(title: "Cast & Crew")
                        .padding(.horizontal, HayReelMetrics.safePadding)
                    HayReelCastRail(cast: castEntries, loader: .library(service), service: service)
                }
                .id(DetailAnchor.cast)
            }
            detailsSection.id(DetailAnchor.details)
            if let relatedTMDBID, let kind = RelatedTitleOrder.kind(for: item.kind) {
                RelatedTitlesSection(kind: kind, tmdbID: relatedTMDBID, title: item.title, service: service)
                    .padding(.horizontal, HayReelMetrics.safePadding)
            }
        }
    }

    private var castEntries: [HayReelCastEntry] {
        if !titleCredits.cast.isEmpty {
            return titleCredits.cast.map { member in
                HayReelCastEntry(id: "tmdb-\(member.id)", name: member.name, role: member.role,
                                 portrait: .tmdb(path: member.profilePath), tmdbPersonID: member.id)
            }
        }
        return item.cast.map { member in
            HayReelCastEntry(id: member.id, name: member.name, role: member.role,
                             portrait: .server(member.imageURL), tmdbPersonID: nil)
        }
    }

    @ViewBuilder private var detailsSection: some View {
        let facts = HayReelDetailPresentation.detailFacts(for: item, credits: creditNames, seasonCount: seasonCount)
        if !facts.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HayReelDetailSectionHeader(title: "Details")
                HayReelDetailFactsList(facts: facts)
            }
            .padding(.horizontal, HayReelMetrics.safePadding)
        }
    }

    private var episodeSection: some View {
        HayReelSeriesEpisodesSection(
            seasons: seasons, selectedSeasonID: selectedSeasonID, episodes: episodes,
            currentEpisodeID: currentEpisode?.id, currentIsViewerPick: currentIsViewerPick,
            isLoading: isLoadingEpisodes, isLoadingSeasons: seasonPhase == .pending,
            isPreparingPlayback: isPreparingPlayback, loader: .library(service),
            seriesFallback: HayReelArtworkPlan.seriesStillFallback(item),
            onSelectSeason: { season in Task { await loadEpisodes(for: season) } },
            onSelectEpisode: { episode in
                withAnimation(.easeOut(duration: 0.18)) { selectedEpisodeID = episode.id }
            },
            onPlay: { episode in Task { await startPlayback(episode) } })
    }

    private func fetchNextUpResult() async -> Result<MediaItem?, Error> {
        do { return .success(try await service.fetchNextUpEpisode(for: item)) }
        catch { return .failure(error) }
    }

    private func fetchSeasonResult() async -> Result<[MediaItem], Error> {
        do { return .success(try await service.seasons(for: item)) }
        catch { return .failure(error) }
    }

    /// Loads a season's episodes. The latest choice wins: a slower response for a season the
    /// viewer has already left never replaces the list for the season they chose last.
    @MainActor private func loadEpisodes(for season: MediaItem) async {
        let scope = service.artworkScope
        guard librarySessionMatches, itemSessionScope == scope else { return }
        seasonRequests.begin(season.id)
        selectedSeasonID = season.id
        episodes = []
        isLoadingEpisodes = true
        defer { if seasonRequests.accepts(season.id) { isLoadingEpisodes = false } }
        do {
            let loaded = try await service.episodes(for: item, season: season)
            guard service.artworkScope == scope, librarySessionMatches, itemSessionScope == scope,
                  seasonRequests.accepts(season.id) else { return }
            episodes = loaded
            episodeListScope = scope
        } catch {
            guard !Task.isCancelled, seasonRequests.accepts(season.id) else { return }
            detailError = error.localizedDescription
            episodes = []
        }
    }

    private func downloadRecord(for playable: MediaItem) -> HayReelDownloadRecord? {
        downloads.record(forMediaID: playable.id, scope: service.artworkScope)
    }

    private func handleDownloadAction(for playable: MediaItem) {
        if downloadRecord(for: playable)?.state == .ready {
            Task { await startPlayback(playable) }
            return
        }
        _ = downloads.enqueue(playable, providerScope: service.artworkScope)
    }

    private func startWatchTogether(for playable: MediaItem) {
        let name = profiles.activeProfile?.name ?? "Viewer"
        let session = watchTogether.host(
            item: playable, providerScope: service.artworkScope, displayName: name)
        hostedWatchTogether = session
    }

    private var requestRecordForItem: HayReelRequestRecord? {
        if let tmdbID = item.tmdbID,
           let kind = HayReelRequestPresentation.mediaKind(for: item.kind) {
            return requests.record(forTMDB: tmdbID, kind: kind)
        }
        return requests.record(forMediaID: item.id)
    }

    private var requestActionIcon: String {
        switch requestRecordForItem?.status {
        case .available: return "checkmark.circle.fill"
        case .pending, .approved, .processing, .draft: return "clock.fill"
        case .failed, .declined: return "exclamationmark.circle"
        default: return "plus.circle"
        }
    }

    private var requestActionLabel: String {
        switch requestRecordForItem?.status {
        case .available: return "Available"
        case .pending, .approved, .processing: return "Requested"
        case .draft: return "Draft"
        case .failed: return "Retry"
        case .declined: return "Declined"
        default: return "Request"
        }
    }

    private var requestActionAccessibility: String {
        switch requestRecordForItem?.status {
        case .available: return "Already available in the request service"
        case .pending, .approved, .processing: return "Request already submitted"
        case .draft: return "Draft request saved locally"
        case .failed: return "Retry media request"
        case .declined: return "Request was declined"
        default: return "Request this title for your library"
        }
    }

    private func submitRequest() async {
        if let existing = requestRecordForItem, existing.status.isOpen, existing.status != .failed {
            return
        }
        _ = await requests.requestLibraryItem(item, providerScope: service.artworkScope)
    }

    private func downloadActionIcon(for playable: MediaItem) -> String {
        switch downloadRecord(for: playable)?.state {
        case .ready: return "checkmark.circle.fill"
        case .downloading, .queued: return "arrow.down.circle.fill"
        case .failed, .unsupported: return "exclamationmark.arrow.circlepath"
        default: return "arrow.down.circle"
        }
    }

    private func downloadActionLabel(for playable: MediaItem) -> String {
        switch downloadRecord(for: playable)?.state {
        case .ready: return "Downloaded"
        case .downloading, .queued: return "Downloading"
        case .failed: return "Retry"
        case .unsupported: return "Unavailable"
        default: return "Download"
        }
    }

    private func downloadActionAccessibility(for playable: MediaItem) -> String {
        switch downloadRecord(for: playable)?.state {
        case .ready: return "Downloaded, available offline"
        case .downloading, .queued: return "Download in progress"
        case .failed: return "Retry download"
        case .unsupported: return "Offline download unavailable for this title"
        default: return "Download for offline viewing"
        }
    }

    @MainActor private func startPlayback(_ playableItem: MediaItem, fromStart: Bool = false) async {
        let sessionScope = service.artworkScope
        guard librarySessionMatches, itemSessionScope == sessionScope else { return }
        if playableItem.kind == .episode {
            let fromNextUp = nextUpPhase == .ready && nextUpScope == sessionScope && fetchedNextUp?.id == playableItem.id
            let fromPremiere = premiereScope == sessionScope && premiereEpisodes.contains { $0.id == playableItem.id }
            let fromList = episodeListScope == sessionScope && episodes.contains { $0.id == playableItem.id }
            let openedEpisode = item.kind == .episode && item.id == playableItem.id
            guard fromNextUp || fromPremiere || fromList || openedEpisode else { return }
        }
        if playback.isCurrent(itemID: playableItem.id), !fromStart {
            playback.expand()
            return
        }
        isPreparingPlayback = true
        detailError = nil
        defer {
            isPreparingPlayback = false
            playback.cancelSourcePreparation(itemID: playableItem.id)
        }
        do {
            let source = try await playback.prepareSource(for: playableItem, loader: .library(service)) {
                if let local = downloads.localPlaybackSource(mediaID: playableItem.id, providerScope: sessionScope) {
                    return local
                }
                return try await service.playbackSource(for: playableItem)
            }
            guard service.artworkScope == sessionScope,
                  requiredSessionScope == nil || requiredSessionScope == sessionScope else { return }
            // "Start Over" sends the same item with no saved position through the same path.
            let started = fromStart ? playableItem.startingOver() : playableItem
            playback.start(source: source, itemID: started.id, title: started.title, item: started)
        }
        catch { detailError = error.localizedDescription }
    }
}
