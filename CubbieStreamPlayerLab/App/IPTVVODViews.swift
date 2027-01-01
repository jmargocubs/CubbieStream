import SwiftUI

// HayReel IPTV VOD browse + detail over IPTVVODBrowsing / IPTVService.
// Movies/TV tab may show this or the media-server catalog; this view owns no tab state.

struct IPTVVODBrowseView: View {
    let service: IPTVService
    let kind: IPTVVODKind
    var pageControls: AnyView?
    @State private var browse: IPTVVODBrowsing
    @State private var selectedProviderID: UUID?
    @State private var searchText = ""
    @State private var submittedSearch = ""

    init(service: IPTVService, kind: IPTVVODKind, providerID: UUID? = nil, pageControls: AnyView? = nil) {
        self.service = service
        self.kind = kind
        self.pageControls = pageControls
        _browse = State(initialValue: IPTVVODBrowsing(service: service))
        _selectedProviderID = State(initialValue: providerID)
    }

    private var xtreamProviders: [IPTVProvider] { service.providers.filter { $0.kind == .xtream } }

    private var catalogStateKey: String {
        switch browse.catalogState {
        case .notImported: "not-imported"
        case .importing: "importing"
        case .ready: "ready"
        case .partial(let message): "partial:\(message)"
        case .failed(let message): "failed:\(message)"
        }
    }

    var body: some View {
        Group {
            if let selectedProviderID, browse.providerID == selectedProviderID {
                LibraryBrowseScreen(title: kind == .movie ? "Movies" : "TV Shows", kind: kind.mediaKind,
                                    source: browse, emptyIcon: kind == .movie ? "film" : "tv",
                                    pageControls: AnyView(header),
                                    onRefresh: { await browse.refresh() }) { item, _ in
                    NavigationLink {
                        IPTVVODDetailView(item: item, browse: browse)
                    } label: {
                        HayReelGridPosterCard(item: item, loader: .publicURL)
                    }
                    .buttonStyle(.plain)
                }
            } else {
                ScrollView {
                    VStack(spacing: HayReelMetrics.padding) {
                        header
                        if xtreamProviders.isEmpty {
                            HayReelEmptyStateView(icon: "play.rectangle", title: "Choose an IPTV provider",
                                                  subtitle: "Add or select an Xtream account to browse its catalog.")
                                .padding(.top, 60)
                        } else {
                            LazyVGrid(columns: HayReelPosterGrid.columns(accessibilitySize: false),
                                      spacing: HayReelPosterGrid.rowSpacing) {
                                ForEach(0..<12, id: \.self) { _ in HayReelPosterSkeletonCard() }
                            }
                            .padding(.horizontal, HayReelMetrics.padding)
                        }
                    }
                }
                .background(HayReelColor.background)
            }
        }
        .background(HayReelColor.background)
        .task(id: "\(selectedProviderID?.uuidString ?? "none")|\(kind.rawValue)|\(submittedSearch)") {
            if selectedProviderID == nil { selectedProviderID = xtreamProviders.first?.id }
            guard let selectedProviderID else { return }
            let category = browse.providerID == selectedProviderID ? browse.categoryID : nil
            await browse.select(providerID: selectedProviderID, kind: kind,
                                categoryID: category, query: submittedSearch)
        }
        .task(id: searchText) {
            // Debounced like Silo's search field; an empty field applies at once.
            if !searchText.isEmpty { try? await Task.sleep(for: .milliseconds(350)) }
            guard !Task.isCancelled else { return }
            submittedSearch = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        .onChange(of: catalogStateKey) { oldState, newState in
            guard oldState == "importing",
                  newState == "ready" || newState.hasPrefix("partial:"),
                  let selectedProviderID, selectedProviderID == browse.providerID,
                  browse.items.isEmpty else { return }
            Task {
                await browse.select(providerID: selectedProviderID, kind: kind,
                                    categoryID: browse.categoryID, query: submittedSearch)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: HayReelMetrics.smallPadding) {
            if let pageControls { pageControls }
            searchField
            if let statusMessage {
                HStack(spacing: 10) {
                    Text(statusMessage).font(.hayCaption).foregroundStyle(HayReelColor.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button { Task { await browse.refresh() } } label: {
                        HayReelControlChip(icon: "arrow.clockwise", text: isFailed ? "Retry" : "Refresh")
                    }
                    .buttonStyle(.plain)
                    .disabled(selectedProviderID == nil || browse.isLoading)
                }
                .padding(.horizontal, HayReelMetrics.padding)
            }
        }
    }

    private var isFailed: Bool {
        if case .failed = browse.catalogState { return true }
        return false
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(HayReelColor.secondaryText)
            TextField("", text: $searchText, prompt: Text("Search titles").foregroundStyle(HayReelColor.secondaryText))
                .foregroundStyle(HayReelColor.onSurface)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !searchText.isEmpty {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(HayReelColor.secondaryText)
                }
                .accessibilityLabel("Clear search")
            }
        }
        .font(.hayBody)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: HayReelMetrics.cornerRadius).fill(HayReelColor.surfaceVariant)
            .overlay(RoundedRectangle(cornerRadius: HayReelMetrics.cornerRadius).stroke(HayReelColor.outline, lineWidth: 1)))
        .padding(.horizontal, HayReelMetrics.padding)
    }

    private var statusMessage: String? {
        switch browse.catalogState {
        case .notImported: "Catalog not imported yet. Refresh to try again."
        case .importing: "Importing catalog… Saved titles remain available."
        case .ready: nil
        case .partial(let message): message + " Refresh to retry."
        case .failed(let message): "Refresh failed: " + message
        }
    }
}

/// IPTV VOD detail in Silo's layout. All playable items resolve through IPTVService's
/// PlaybackSource and the existing coordinator; series never start a second playback engine.
struct IPTVVODDetailView: View {
    let item: MediaItem
    let browse: IPTVVODBrowsing
    @Environment(PlaybackCoordinator.self) private var playback
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPreparingPlayback = false
    @State private var playbackError: String?
    @State private var selectedSeasonNumber: Int?
    @State private var selectedEpisodeID: String?
    @State private var showsNavigationBar = false

    private var shown: MediaItem { browse.detail ?? item }

    /// Seasons as neutral items so the shared chips/order rules apply (specials last).
    private var seasons: [MediaItem] {
        let numbers = Set(browse.episodes.compactMap(\.seasonNumber))
        let items = numbers.map { number in
            MediaItem(id: "iptv-season-\(number)", title: "", subtitle: "", kind: .series, imageURL: nil,
                      accent: "orange", seasonNumber: number)
        }
        return SeriesSeasonPresentation.ordered(items)
    }

    private var activeSeasonNumber: Int? { selectedSeasonNumber ?? seasons.first?.seasonNumber }

    private var seasonEpisodes: [MediaItem] {
        guard let activeSeasonNumber else { return browse.episodes }
        return browse.episodes.filter { $0.seasonNumber == activeSeasonNumber }
    }

    private var currentEpisode: MediaItem? {
        HayReelEpisodeSelection.current(selectedID: selectedEpisodeID, loadedEpisodes: browse.episodes,
                                        policyEpisode: seasonEpisodes.first ?? browse.episodes.first)
    }

    private var playable: MediaItem? { item.kind == .movie ? shown : currentEpisode }

    var body: some View {
        GeometryReader { geometry in
            let heroHeight = HayReelDetailScroll.heroHeight(width: geometry.size.width)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 24) {
                    hero(width: geometry.size.width)
                    if item.kind != .movie { episodes }
                    let facts = HayReelDetailPresentation.detailFacts(
                        for: shown,
                        credits: .empty,
                        seasonCount: seasons.filter { ($0.seasonNumber ?? 0) > 0 }.count
                    )
                    if !facts.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            HayReelDetailSectionHeader(title: "Details")
                            HayReelDetailFactsList(facts: facts)
                        }
                        .padding(.horizontal, HayReelMetrics.safePadding)
                    }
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
        .background {
            HayReelDetailPageSurface {
                HayReelItemArtwork(item: shown, loader: .publicURL, style: .hero, targetPixelWidth: 420)
            }
        }
        .navigationTitle(showsNavigationBar ? shown.title : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(HayReelColor.background, for: .navigationBar)
        .toolbarBackground(showsNavigationBar ? .visible : .hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .task(id: item.id) {
            selectedEpisodeID = nil
            selectedSeasonNumber = nil
            await browse.openDetail(item)
        }
    }

    private func hero(width: CGFloat) -> some View {
        let facts = HayReelDetailPresentation.factsLine(
            for: shown,
            seasonCount: item.kind == .movie ? nil : seasons.filter { ($0.seasonNumber ?? 0) > 0 }.count
        )
        return HayReelDetailHero(
            title: shown.title,
            metadata: HayReelDetailPresentation.metadataTokens(
                facts: facts,
                source: HayReelDetailPresentation.sourceTokens(for: shown)
            ),
            overview: shown.overview,
            width: width,
            artwork: { HayReelItemArtwork(item: shown, loader: .publicURL, style: .hero, targetPixelWidth: 1200) },
            actions: { actions },
            belowOverview: { messages })
    }

    @ViewBuilder private var actions: some View {
        if let playable {
            let title = item.kind == .movie
                ? HayReelDetailPresentation.itemPlayLabel(isResuming: false)
                : HayReelDetailPresentation.episodePlayLabel(playable, isResuming: false)
            HayReelPrimaryPillButton(
                icon: isPreparingPlayback ? "hourglass" : "play.fill",
                title: isPreparingPlayback ? "Preparing…" : title,
                action: { Task { await play(playable) } }
            )
            .disabled(isPreparingPlayback)
            .accessibilityHint("Starts playback immediately")
        } else {
            HayReelPrimaryPillButton(
                icon: "play.fill",
                title: browse.detailError == nil ? "Loading episodes…" : "Unavailable",
                action: {}
            )
            .disabled(true).opacity(0.55)
        }
    }

    @ViewBuilder private var messages: some View {
        if let error = browse.detailError {
            VStack(alignment: .leading, spacing: 8) {
                Text(error).font(.footnote).foregroundStyle(HayReelColor.onSurface)
                Button("Retry loading details") { Task { await browse.openDetail(item) } }
                    .buttonStyle(HayReelSecondaryButtonStyle())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        if let playbackError {
            Text(playbackError).font(.caption).foregroundStyle(HayReelColor.onSurface).padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(HayReelColor.error.opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private var episodes: some View {
        HayReelSeriesEpisodesSection(
            seasons: seasons,
            selectedSeasonID: activeSeasonNumber.map { "iptv-season-\($0)" },
            episodes: seasonEpisodes,
            currentEpisodeID: currentEpisode?.id,
            currentIsViewerPick: selectedEpisodeID != nil && currentEpisode?.id == selectedEpisodeID,
            isLoading: browse.episodes.isEmpty && browse.detailError == nil,
            isLoadingSeasons: browse.episodes.isEmpty && browse.detailError == nil,
            isPreparingPlayback: isPreparingPlayback,
            loader: .publicURL,
            seriesFallback: HayReelArtworkPlan.seriesStillFallback(shown),
            onSelectSeason: { season in selectedSeasonNumber = season.seasonNumber },
            onSelectEpisode: { episode in withAnimation(.easeOut(duration: 0.18)) { selectedEpisodeID = episode.id } },
            onPlay: { episode in Task { await play(episode) } })
    }

    private func play(_ playable: MediaItem) async {
        if playback.isCurrent(itemID: playable.id) { playback.expand(); return }
        isPreparingPlayback = true; playbackError = nil
        defer { isPreparingPlayback = false }
        do {
            let source = try await playback.prepareSource(for: playable, artwork: shown, loader: .publicURL) {
                try await browse.playbackSource(for: playable)
            }
            defer { playback.cancelSourcePreparation(itemID: playable.id) }
            guard !Task.isCancelled else { return }
            playback.start(source: source, itemID: playable.id, title: playable.title, item: playable)
        } catch { playbackError = error.localizedDescription }
    }
}
