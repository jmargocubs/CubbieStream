import SwiftUI
import UIKit

// Presentation adapted from Silo (AGPL-3.0-or-later), Copyright (C) 2026 Silo Media L.L.C. and contributors.
// Donor: jmargocubs/Kyro @ ae62d49f8ecb7d4cd4f8ba7a76d98e15b46bf0ca
//   iosApp/iosApp/Screens/Detail/MovieDetailContent.swift   (page: surface → hero(actions, overview, credit)
//                                                          → below fold: cast, details, more like this)
//   iosApp/iosApp/Screens/Detail/SeriesDetailContent.swift  (series: primary "Resume S1·E2", episodes section
//                                                          first below the fold, then cast and details)
//   iosApp/iosApp/Screens/Detail/Phone/* (see SiloUI/SiloDetailComponents.swift)
// Modified for Kyro X (2026-11-23): the data loading, session-scope guards, verified Next Up / premiere
// policy and the PlaybackSource → PlaybackCoordinator.start path below are Kyro X's own and unchanged;
// only the view hierarchy is Silo's. Silo's favourite/watchlist/watched/download actions are replaced
// by actions Kyro X can perform (Start Over, jump to Episodes / Cast / Details).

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
    /// The episode the viewer picked in the rail (Silo's NOW VIEWING); nil follows the policy pick.
    @State private var selectedEpisodeID: String?

    private var librarySessionMatches: Bool {
        itemSessionScope == service.artworkScope &&
        (requiredSessionScope == nil || requiredSessionScope == service.artworkScope)
    }

    var body: some View {
        GeometryReader { geometry in
            let heroHeight = SiloDetailScroll.heroHeight(width: geometry.size.width)
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 32) {
                        hero(width: geometry.size.width, proxy: proxy)
                        belowFold
                    }
                    .padding(.bottom, 40)
                }
                .coordinateSpace(name: SiloDetailScroll.name)
                .ignoresSafeArea(edges: .top)
                .kyroBottomClearance(base: 82)
                // Once the page scrolls past the hero, the bar gets a solid background so the back
                // button never sits over text; over the artwork it stays transparent.
                .onScrollGeometryChange(for: Bool.self) { scroll in
                    DetailNavigationChrome.showsBar(offset: scroll.contentOffset.y + scroll.contentInsets.top,
                                                    heroHeight: heroHeight, topInset: geometry.safeAreaInsets.top)
                } action: { _, shows in
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { showsNavigationBar = shows }
                }
            }
        }
        .background {
            SiloDetailPageSurface {
                SiloItemArtwork(item: item, loader: .library(service), style: .hero, targetPixelWidth: 420)
            }
        }
        .navigationTitle(showsNavigationBar ? item.title : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(SiloColor.background, for: .navigationBar)
        .toolbarBackground(showsNavigationBar ? .visible : .hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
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

    // MARK: - Hero (Silo PhoneDetailHero)

    private var seasonCount: Int? {
        let count = SeriesSeasonPresentation.ordered(seasons).filter { ($0.seasonNumber ?? 0) > 0 }.count
        return count > 0 ? count : nil
    }

    private var creditNames: SiloCreditNames {
        SiloCreditNames(directors: titleCredits.directors.map(\.name), writers: titleCredits.writers.map(\.name),
                        creators: titleCredits.creators.map(\.name),
                        cast: titleCredits.cast.isEmpty ? item.cast.map(\.name) : titleCredits.cast.map(\.name))
    }

    private func hero(width: CGFloat, proxy: ScrollViewProxy) -> some View {
        let facts = SiloDetailPresentation.factsLine(for: item, seasonCount: seasonCount)
        let tokens = SiloDetailPresentation.metadataTokens(facts: facts,
                                                           source: SiloDetailPresentation.sourceTokens(for: item))
        return SiloDetailHero(
            title: item.title,
            logo: item.logoURL.map { (urls: [$0], loader: SiloArtworkLoader.library(service)) },
            eyebrow: SiloDetailPresentation.eyebrow(for: item),
            metadata: tokens,
            overview: item.overview,
            creditText: SiloDetailPresentation.creditText(for: item.kind, credits: creditNames),
            width: width,
            artwork: { SiloItemArtwork(item: item, loader: .library(service), style: .hero, targetPixelWidth: 1200) },
            actions: { actionStack(proxy: proxy) },
            belowOverview: { errorBanner })
    }

    @ViewBuilder private var errorBanner: some View {
        if let detailError {
            Text(detailError)
                .font(.caption)
                .foregroundStyle(SiloColor.onSurface)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(SiloColor.error.opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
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
        return SiloEpisodeSelection.current(selectedID: selectedEpisodeID, loadedEpisodes: episodes, policyEpisode: policy)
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
                    .font(.subheadline).foregroundStyle(SiloColor.secondaryText).multilineTextAlignment(.center)
            } else if item.kind == .series, primaryPlayable == nil, case .unavailable(let availability) = seriesPrimary,
                      availability != .checking {
                Text(DetailPresentationPolicy.availabilityMessage(availability))
                    .font(.footnote).foregroundStyle(SiloColor.secondaryText).multilineTextAlignment(.center)
            }
            SiloLabeledActionRow {
                if let playable = primaryPlayable, DetailPresentationPolicy.hasResumeProgress(playable) {
                    SiloLabeledAction(icon: "arrow.counterclockwise", label: "Start Over",
                                      accessibilityLabelOverride: "Start over from the beginning") {
                        Task { await startPlayback(playable, fromStart: true) }
                    }
                }
                if item.kind == .series {
                    SiloLabeledAction(icon: "list.bullet.rectangle", label: "Episodes") {
                        withAnimation(reduceMotion ? nil : .easeInOut) { proxy.scrollTo(DetailAnchor.episodes, anchor: .top) }
                    }
                }
                if !castEntries.isEmpty {
                    SiloLabeledAction(icon: "person.2", label: "Cast") {
                        withAnimation(reduceMotion ? nil : .easeInOut) { proxy.scrollTo(DetailAnchor.cast, anchor: .top) }
                    }
                }
                SiloLabeledAction(icon: "info.circle", label: "Details") {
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
                ? SiloDetailPresentation.episodePlayLabel(playable, isResuming: resuming)
                : SiloDetailPresentation.itemPlayLabel(isResuming: resuming)
            SiloPrimaryPillButton(icon: isPreparingPlayback ? "hourglass" : "play.fill",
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
            SiloPrimaryPillButton(icon: "play.fill", title: checking ? "Loading episodes…" : "Play", action: {})
                .disabled(true)
                .opacity(0.55)
        }
    }

    // MARK: - Below the fold

    private enum DetailAnchor: Hashable { case episodes, cast, details }

    private var belowFold: some View {
        VStack(alignment: .leading, spacing: 36) {
            if item.kind == .series { episodeSection.id(DetailAnchor.episodes) }
            if !castEntries.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    SiloDetailSectionHeader(title: "Cast & Crew").padding(.horizontal, SiloMetrics.safePadding)
                    SiloCastRail(cast: castEntries, loader: .library(service), service: service)
                }
                .id(DetailAnchor.cast)
            }
            detailsSection.id(DetailAnchor.details)
            if let relatedTMDBID, let kind = RelatedTitleOrder.kind(for: item.kind) {
                RelatedTitlesSection(kind: kind, tmdbID: relatedTMDBID, title: item.title, service: service)
                    .padding(.horizontal, SiloMetrics.safePadding)
            }
        }
    }

    private var castEntries: [SiloCastEntry] {
        if !titleCredits.cast.isEmpty {
            return titleCredits.cast.map { member in
                SiloCastEntry(id: "tmdb-\(member.id)", name: member.name, role: member.role,
                              portrait: .tmdb(path: member.profilePath), tmdbPersonID: member.id)
            }
        }
        return item.cast.map { member in
            SiloCastEntry(id: member.id, name: member.name, role: member.role,
                          portrait: .server(member.imageURL), tmdbPersonID: nil)
        }
    }

    @ViewBuilder private var detailsSection: some View {
        let facts = SiloDetailPresentation.detailFacts(for: item, credits: creditNames, seasonCount: seasonCount)
        if !facts.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                SiloDetailSectionHeader(title: "Details")
                SiloDetailFactsList(facts: facts)
            }
            .padding(.horizontal, SiloMetrics.safePadding)
        }
    }

    private var episodeSection: some View {
        SeriesEpisodesSection(
            seasons: seasons, selectedSeasonID: selectedSeasonID, episodes: episodes,
            currentEpisodeID: currentEpisode?.id, currentIsViewerPick: currentIsViewerPick,
            isLoading: isLoadingEpisodes, isLoadingSeasons: seasonPhase == .pending,
            isPreparingPlayback: isPreparingPlayback, loader: .library(service),
            seriesFallback: SiloArtworkPlan.seriesStillFallback(item),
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
            let source = try await playback.prepareSource(for: playableItem) {
                try await service.playbackSource(for: playableItem)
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
