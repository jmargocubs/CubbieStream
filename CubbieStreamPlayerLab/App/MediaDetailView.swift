import SwiftUI
import UIKit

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

    private var librarySessionMatches: Bool {
        itemSessionScope == service.artworkScope &&
        (requiredSessionScope == nil || requiredSessionScope == service.artworkScope)
    }

    var body: some View {
        GeometryReader { geometry in
            let heroHeight = TMDBHeroLayout.height(width: geometry.size.width, topInset: geometry.safeAreaInsets.top)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    hero(width: geometry.size.width, topInset: geometry.safeAreaInsets.top)
                    VStack(alignment: .leading, spacing: 24) {
                        synopsis
                        metadata
                        castSection
                        if item.kind == .series { episodeSection }
                        if let relatedTMDBID, let kind = RelatedTitleOrder.kind(for: item.kind) {
                            RelatedTitlesSection(kind: kind, tmdbID: relatedTMDBID,
                                                 title: item.title, service: service)
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, 22)
                    .padding(.bottom, 36)
                }
            }
            .scrollIndicators(.hidden)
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
        .background(KyroTheme.background)
        .navigationTitle(showsNavigationBar ? item.title : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(KyroTheme.background, for: .navigationBar)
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
            case .success(let loaded):
                seasons = loaded
                seasonPhase = .ready
                if let premiere = loaded.first(where: { $0.seasonNumber == 1 }) {
                    do {
                        let loadedEpisodes = try await service.episodes(for: item, season: premiere)
                        guard !Task.isCancelled, service.artworkScope == scope, librarySessionMatches else { return }
                        premiereEpisodes = loadedEpisodes
                        premierePhase = .ready
                        premiereScope = scope
                        if loaded.first?.id == premiere.id {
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
                if let first = loaded.first, first.seasonNumber != 1 {
                    await loadEpisodes(for: first)
                } else if loaded.first?.seasonNumber == 1 {
                    isLoadingEpisodes = false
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

    private func hero(width: CGFloat, topInset: CGFloat) -> some View {
        let height = TMDBHeroLayout.height(width: width, topInset: topInset)
        return ZStack(alignment: .bottomLeading) {
            HeroArtworkView(item: item, service: service, topInset: topInset)
                .frame(width: width, height: height)
                .clipped()
            LinearGradient(
                stops: [.init(color: KyroTheme.background.opacity(0.42), location: 0),
                        .init(color: KyroTheme.background.opacity(0.06), location: 0.2),
                        .init(color: KyroTheme.background.opacity(0.08), location: 0.38),
                        .init(color: KyroTheme.background.opacity(0.72), location: 0.72),
                        .init(color: KyroTheme.background, location: 1)],
                startPoint: .top, endPoint: .bottom
            )
            VStack(alignment: .leading, spacing: 12) {
                Text(item.title)
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .tracking(-0.6)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    if let year = item.year { Text(DetailPresentationPolicy.year(year)) }
                    if let minutes = item.runtimeMinutes { Text("\(minutes) min") }
                    if item.kind == .series { Text("TV Series") }
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(KyroTheme.textSecondary)
                if !item.genres.isEmpty {
                    Text(item.genres.prefix(3).joined(separator: "  ·  "))
                        .font(.subheadline)
                        .foregroundStyle(KyroTheme.textSecondary)
                        .lineLimit(2)
                }
                if !librarySessionMatches {
                    Text(DetailPresentationPolicy.availabilityMessage(.sessionChanged))
                        .font(.subheadline).foregroundStyle(KyroTheme.textSecondary)
                } else if item.kind == .series {
                    seriesPrimaryControl
                        .padding(.top, 8)
                } else if let playable = DetailPresentationPolicy.playableItem(for: item, verifiedNextEpisode: nil) {
                    primaryAction(for: playable)
                        .padding(.top, 8)
                }
                if let detailError {
                    Text(detailError)
                        .font(.caption)
                        .foregroundStyle(KyroTheme.textPrimary)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.red.opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
                }
            }
            .foregroundStyle(KyroTheme.textPrimary)
            .padding(.horizontal, 22)
            .padding(.bottom, 28)
        }
        .frame(width: width, height: height)
    }

    @ViewBuilder private var seriesPrimaryControl: some View {
        switch seriesPrimary {
        case .play(let episode):
            primaryAction(for: episode)
        case .unavailable(let availability):
            HStack(spacing: 12) {
                if availability == .checking { ProgressView().tint(KyroTheme.highlight) }
                Text(DetailPresentationPolicy.availabilityMessage(availability))
                    .font(.subheadline)
                    .foregroundStyle(KyroTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.top, 2)
            .accessibilityElement(children: .combine)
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

    private func primaryAction(for playable: MediaItem) -> some View {
        let continuing = DetailPresentationPolicy.hasResumeProgress(playable)
        let title = primaryTitle(isContinuing: continuing, playable: playable)
        let episodeTitle = item.kind == .series ? DetailPresentationPolicy.episodeActionTitle(playable) : nil
        let accessibilityTitle = [isPreparingPlayback ? "Preparing" : title, episodeTitle]
            .compactMap { $0 }.joined(separator: ", ")
        let progress = continuing ? DetailPresentationPolicy.progressFraction(playable) : nil
        return VStack(alignment: .leading, spacing: 10) {
            Button { Task { await startPlayback(playable) } } label: {
                KyroPrimaryPill(title: isPreparingPlayback ? "Preparing…" : title,
                                systemImage: isPreparingPlayback ? "hourglass" : "play.fill")
            }
            .buttonStyle(KyroPressStyle())
            .disabled(isPreparingPlayback)
            .accessibilityLabel(accessibilityTitle)
            .accessibilityHint("Starts playback immediately")
            if progress != nil || episodeTitle != nil {
                HStack(spacing: 10) {
                    if let progress {
                        Capsule().fill(KyroTheme.textPrimary.opacity(0.22))
                            .frame(width: 56, height: 3)
                            .overlay(alignment: .leading) {
                                Capsule().fill(KyroTheme.textPrimary.opacity(0.9))
                                    .frame(width: max(3, 56 * progress), height: 3)
                            }
                            .accessibilityElement()
                            .accessibilityLabel("Playback progress")
                            .accessibilityValue("\(Int((progress * 100).rounded())) percent")
                    }
                    if let episodeTitle {
                        Text(episodeTitle)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(KyroTheme.textSecondary)
                            .lineLimit(1)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.leading, 4)
            }
        }
    }

    private func primaryTitle(isContinuing: Bool, playable: MediaItem) -> String {
        if item.kind == .series {
            return DetailPresentationPolicy.playbackActionTitle(for: playable, continuing: isContinuing)
        }
        if item.kind == .movie { return isContinuing ? "Continue Watching" : "Play Movie" }
        return isContinuing ? "Continue" : "Play Episode"
    }

    private var synopsis: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("About").font(.title3.weight(.bold))
            Text(item.overview?.isEmpty == false ? item.overview! : "No synopsis available.")
                .font(.body)
                .foregroundStyle(KyroTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let year = item.year {
                Text("Released \(DetailPresentationPolicy.year(year))")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(KyroTheme.textSecondary)
            }
        }
    }

    private var metadata: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Details").font(.title3.weight(.bold))
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: 14) {
                detailValue("Year", item.year.map(DetailPresentationPolicy.year))
                detailValue("Rating", item.rating.map { String(format: "%.1f / 10", $0) })
                detailValue("Runtime", item.runtimeMinutes.map { "\($0) min" })
                detailValue("Genres", item.genres.isEmpty ? nil : item.genres.prefix(2).joined(separator: " · "))
            }
        }
    }

    @ViewBuilder private func detailValue(_ label: String, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Text(label.uppercased()).font(.caption2.weight(.bold)).foregroundStyle(KyroTheme.textSecondary)
                Text(value).font(.subheadline.weight(.medium)).foregroundStyle(KyroTheme.textPrimary)
            }
        }
    }

    @ViewBuilder private var castSection: some View {
        if !titleCredits.cast.isEmpty || !item.cast.isEmpty || titleCredits.hasFilmmakers {
            VStack(alignment: .leading, spacing: 18) {
                if titleCredits.hasFilmmakers {
                    TMDBFilmmakerCredits(credits: titleCredits, service: service)
                }
                if !titleCredits.cast.isEmpty || !item.cast.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Cast").font(.title3.weight(.bold))
                        ScrollView(.horizontal, showsIndicators: false) {
                            // Lazy, so on-screen portraits load before the rest of a long cast.
                            LazyHStack(alignment: .top, spacing: 14) {
                                if !titleCredits.cast.isEmpty {
                                    ForEach(titleCredits.cast) { member in
                                        TMDBPersonCreditButton(person: member, service: service)
                                    }
                                } else {
                                    ForEach(item.cast, id: \.id) { member in
                                        VStack(alignment: .leading, spacing: 6) {
                                            RoundedRectangle(cornerRadius: 12).fill(KyroTheme.surface)
                                                .frame(width: 82, height: 108)
                                                .overlay { Image(systemName: "person.fill").foregroundStyle(KyroTheme.textSecondary.opacity(0.45)) }
                                            Text(member.name).font(.caption.weight(.semibold)).lineLimit(2)
                                            if let role = member.role { Text(role).font(.caption2).foregroundStyle(KyroTheme.textSecondary).lineLimit(1) }
                                        }
                                        .frame(width: 82, alignment: .leading)
                                        .accessibilityElement(children: .combine)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var episodeSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Episodes").font(.title3.weight(.bold))
                Spacer()
                if seasons.count > 1 {
                    Menu {
                        ForEach(seasons) { season in
                            Button(season.title) { Task { await loadEpisodes(for: season) } }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(seasons.first(where: { $0.id == selectedSeasonID })?.title ?? "Season")
                            Image(systemName: "chevron.down").font(.caption.weight(.bold))
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(KyroTheme.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(KyroTheme.surface, in: Capsule())
                    }
                }
            }
            if isLoadingEpisodes {
                ProgressView("Loading episodes…").tint(KyroTheme.textPrimary)
            } else if episodes.isEmpty {
                Text("No episodes available.").foregroundStyle(KyroTheme.textSecondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    // Lazy, so the visible episode stills are requested before offscreen ones.
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(episodes) { episode in
                            Button { Task { await startPlayback(episode) } } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    ArtworkView(item: episode, service: service, wide: true, targetPixelWidth: 440)
                                        .frame(width: 220, height: 124)
                                        .clipped()
                                    Text(episode.subtitle).font(.caption.weight(.medium)).foregroundStyle(KyroTheme.textSecondary)
                                    HStack {
                                        Text(episode.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                                        if episode.isPlayed { Image(systemName: "checkmark.circle.fill").foregroundStyle(KyroTheme.highlight) }
                                    }
                                    if let overview = episode.overview, !overview.isEmpty {
                                        Text(overview)
                                            .font(.caption)
                                            .foregroundStyle(KyroTheme.textSecondary)
                                            .lineLimit(3)
                                    }
                                }
                                .frame(width: 220, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .contentMargins(.trailing, 22)
            }
        }
    }

    private func fetchNextUpResult() async -> Result<MediaItem?, Error> {
        do { return .success(try await service.fetchNextUpEpisode(for: item)) }
        catch { return .failure(error) }
    }

    private func fetchSeasonResult() async -> Result<[MediaItem], Error> {
        do { return .success(try await service.seasons(for: item)) }
        catch { return .failure(error) }
    }

    @MainActor private func loadEpisodes(for season: MediaItem) async {
        let scope = service.artworkScope
        guard librarySessionMatches, itemSessionScope == scope else { return }
        selectedSeasonID = season.id
        isLoadingEpisodes = true
        defer { isLoadingEpisodes = false }
        do {
            let loaded = try await service.episodes(for: item, season: season)
            guard service.artworkScope == scope, librarySessionMatches, itemSessionScope == scope else { return }
            episodes = loaded
            episodeListScope = scope
        }
        catch { detailError = error.localizedDescription; episodes = [] }
    }

    @MainActor private func startPlayback(_ playableItem: MediaItem) async {
        let sessionScope = service.artworkScope
        guard librarySessionMatches, itemSessionScope == sessionScope else { return }
        if playableItem.kind == .episode {
            let fromNextUp = nextUpPhase == .ready && nextUpScope == sessionScope && fetchedNextUp?.id == playableItem.id
            let fromPremiere = premiereScope == sessionScope && premiereEpisodes.contains { $0.id == playableItem.id }
            let fromList = episodeListScope == sessionScope && episodes.contains { $0.id == playableItem.id }
            let openedEpisode = item.kind == .episode && item.id == playableItem.id
            guard fromNextUp || fromPremiere || fromList || openedEpisode else { return }
        }
        if playback.isCurrent(itemID: playableItem.id) {
            playback.expand()
            return
        }
        isPreparingPlayback = true
        detailError = nil
        defer { isPreparingPlayback = false }
        do {
            let source = try await service.playbackSource(for: playableItem)
            guard service.artworkScope == sessionScope,
                  requiredSessionScope == nil || requiredSessionScope == sessionScope else { return }
            playback.start(source: source, itemID: playableItem.id, title: playableItem.title, item: playableItem)
        }
        catch { detailError = error.localizedDescription }
    }
}

/// TMDB artwork is primary. When TMDB has no identity or no image for the title, the server's
/// own backdrop (then poster) is used, through the same composition as discovery details.
private struct HeroArtworkView: View {
    let item: MediaItem
    let service: LibraryService
    let topInset: CGFloat
    @State private var paths: TMDBArtworkPaths?
    @State private var settledIdentity: String?

    private var identity: String { "\(item.kind.rawValue):\(item.id):\(service.artworkScope)" }
    private var kind: TrendingKind? {
        switch item.kind { case .movie: .movie; case .series: .tv; default: nil }
    }

    var body: some View {
        Group {
            if let paths, paths.backdropPath != nil || paths.posterPath != nil {
                TrendingHeroView(backdropPath: paths.backdropPath, posterPath: paths.posterPath, topInset: topInset)
            } else if settledIdentity == identity {
                ServerHeroArtworkView(item: item, service: service, topInset: topInset)
            } else {
                // Identity is still resolving: the composition's own quiet background.
                LinearGradient(colors: [KyroTheme.burgundy.opacity(0.65), KyroTheme.background],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .task(id: identity) {
            paths = nil
            guard let kind, let id = await service.tmdbID(for: item) else {
                guard !Task.isCancelled else { return }
                settledIdentity = identity; return
            }
            var resolved = await TMDBArtworkCatalog.shared.paths(kind: kind, id: id)
            if resolved == nil, !Task.isCancelled {
                try? await Task.sleep(for: TMDBArtworkRetry.delay)
                guard !Task.isCancelled else { return }
                resolved = await TMDBArtworkCatalog.shared.paths(kind: kind, id: id)
            }
            guard !Task.isCancelled else { return }
            paths = resolved
            settledIdentity = identity
        }
    }
}

/// Server artwork for the hero, loaded through the authenticated library pipeline.
private struct ServerHeroArtworkView: View {
    let item: MediaItem
    let service: LibraryService
    let topInset: CGFloat
    @State private var image: UIImage?
    @State private var loadedID: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            DetailHeroComposition(sharp: loadedID == item.id ? image : nil, placeholder: nil,
                                  size: geometry.size, topInset: topInset)
        }
        .task(id: item.id) {
            for url in [item.backdropURL, item.thumbURL, item.imageURL].compactMap({ $0 }) {
                if let loaded = await ArtworkDecoding.image(at: url, service: service, targetPixelWidth: 1200) {
                    guard !Task.isCancelled else { return }
                    withAnimation(reduceMotion ? nil : KyroTheme.Motion.artworkFade) { image = loaded; loadedID = item.id }
                    return
                }
                guard !Task.isCancelled else { return }
            }
        }
    }
}
