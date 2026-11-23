import SwiftUI

// Provenance: Kyro X views adapting the screen hierarchy of the Silo Apple client's Home feed
// (HomeFeedRow / HomeStillCard / HomePosterCard / HomeSectionHeader in
// iosApp/iosApp/Screens/Home/Feed/HomeFeedKit.swift and HomeFeedRow.swift) and Browse screen
// (BrowseView.swift, CatalogGrid.swift), AGPL-3.0-or-later, jmargocubs/Kyro @ ae62d49. The layout
// structure (header, resume stills with progress rail and "time left", poster shelves, control bar,
// active-filter chips, three-up poster grid) is adapted; the code is rewritten against Kyro X's
// `MediaItem` and `LibraryService`. See docs/silo-agpl-compliance.md.

extension LibraryService: LibraryBrowseDataSource {
    /// The session scope: changes on sign-in, account or server switch, never while pages load.
    var browseIdentity: String { artworkScope }
    func loadedItems(for kind: MediaKind) -> [MediaItem] { kind == .movie ? movies : shows }
    func totalCount(for kind: MediaKind) -> Int { kind == .movie ? movieTotal : showTotal }
    func isLoadingMore(for kind: MediaKind) -> Bool { kind == .movie ? isLoadingMoreMovies : isLoadingMoreShows }
    func availableGenres(for kind: MediaKind) -> [String] { kind == .movie ? availableMovieGenres : [] }
    func loadPage(_ query: LibraryBrowseQuery, reset: Bool) async {
        await loadLibraryPage(kind: query.kind, sort: query.sort, genre: query.genre,
                              watchFilter: query.watchFilter, reset: reset)
    }
}

// MARK: - Home feed

struct HomeSectionHeader: View {
    let title: String
    var icon: String?
    var body: some View {
        HStack(spacing: 7) {
            if let icon {
                Image(systemName: icon).font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
            }
            Text(title).font(.title3.weight(.bold)).tracking(-0.3).lineLimit(1)
            Spacer(minLength: 8)
        }
        .padding(.horizontal, HomeFeedMetrics.gutter)
        .accessibilityAddTraits(.isHeader)
    }
}

struct HomeFeedSectionView: View {
    let section: HomeFeedSection
    let service: LibraryService
    let onSelect: (MediaItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: HomeFeedMetrics.headerGap) {
            HomeSectionHeader(title: section.title, icon: section.icon)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: HomeFeedMetrics.cardSpacing) {
                    ForEach(Array(section.items.enumerated()), id: \.element.id) { index, item in
                        Group {
                            switch section.style {
                            case .still: HomeStillCard(item: item, service: service, showsProgress: true) { onSelect(item) }
                            case .poster: HomePosterCard(item: item, service: service) { onSelect(item) }
                            }
                        }
                        .onAppear {
                            ArtworkPrefetch.prefetch(items: section.items, around: index, service: service,
                                                     wide: section.style == .still,
                                                     targetPixelWidth: section.style == .still ? 720 : 360)
                        }
                    }
                    if section.hasMore {
                        ProgressView().frame(width: 50, height: HomeFeedMetrics.stillHeight())
                            .onAppear { Task { await service.loadMoreDiscovery(section.kind) } }
                    }
                }
                .padding(.horizontal, HomeFeedMetrics.gutter)
            }
        }
    }
}

struct HomeStillCard: View {
    let item: MediaItem
    let service: LibraryService
    var showsProgress = true
    let open: () -> Void
    private var width: CGFloat { HomeFeedMetrics.stillWidth }

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 8) {
                ArtworkView(item: item, service: service, wide: true, targetPixelWidth: 720)
                    .frame(width: width, height: HomeFeedMetrics.stillHeight())
                    .clipShape(RoundedRectangle(cornerRadius: HomeFeedMetrics.stillRadius))
                    .overlay(alignment: .topTrailing) {
                        if HomeCardPresentation.showsWatchedCheck(item) { HomeWatchedCheck().padding(6) }
                    }
                    .overlay(alignment: .bottom) {
                        if showsProgress, let fraction = HomeFeedMeta.progress(for: item) {
                            GeometryReader { proxy in
                                ZStack(alignment: .leading) {
                                    Rectangle().fill(.black.opacity(0.45))
                                    Rectangle().fill(KyroTheme.highlight).frame(width: proxy.size.width * fraction)
                                }
                            }
                            .frame(height: 3)
                            .clipShape(RoundedRectangle(cornerRadius: HomeFeedMetrics.stillRadius))
                        }
                    }
                Text(HomeFeedMeta.cardTitle(for: item)).font(.footnote.weight(.semibold)).lineLimit(1)
                Text(secondLine).font(.caption2).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
            }
            .frame(width: width, alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HomeCardPresentation.accessibilityLabel(for: item, includesResume: showsProgress))
        .accessibilityAddTraits(.isButton)
    }

    private var secondLine: String {
        showsProgress ? (HomeFeedMeta.resumeCaption(for: item) ?? HomeFeedMeta.cardSecondLine(for: item))
                      : HomeFeedMeta.cardSecondLine(for: item)
    }
}

struct HomePosterCard: View {
    let item: MediaItem
    let service: LibraryService
    let open: () -> Void
    private var width: CGFloat { HomeFeedMetrics.posterWidth }

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 8) {
                ArtworkView(item: item, service: service, wide: false, targetPixelWidth: 360)
                    .frame(width: width, height: HomeFeedMetrics.posterHeight())
                    .clipShape(RoundedRectangle(cornerRadius: HomeFeedMetrics.posterRadius))
                    .overlay(alignment: .topTrailing) {
                        if HomeCardPresentation.showsWatchedCheck(item) { HomeWatchedCheck().padding(6) }
                    }
                Text(HomeFeedMeta.cardTitle(for: item)).font(.footnote.weight(.semibold)).lineLimit(1)
                Text(HomeFeedMeta.cardSecondLine(for: item)).font(.caption2)
                    .foregroundStyle(.white.opacity(0.6)).lineLimit(1)
            }
            .frame(width: width, alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HomeCardPresentation.accessibilityLabel(for: item, includesResume: false))
        .accessibilityAddTraits(.isButton)
    }
}

/// Small top-trailing check on finished titles.
struct HomeWatchedCheck: View {
    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 9, weight: .bold)).foregroundStyle(.black)
            .frame(width: 18, height: 18).background(Circle().fill(Color.white))
            .accessibilityHidden(true)
    }
}

// MARK: - Movies / TV Shows browse

/// A provider-neutral, page-oriented browse screen. It reads a `LibraryBrowseDataSource` and draws
/// whatever `card` returns, so another catalog (for example paginated IPTV VOD) can reuse it by
/// supplying a data source and a card builder. Only loaded pages are ever materialized.
struct LibraryBrowseScreen<Source: LibraryBrowseDataSource, Card: View>: View {
    let title: String
    let kind: MediaKind
    let source: Source
    @ViewBuilder let card: (MediaItem, Int) -> Card
    var emptyIcon = "rectangle.stack"

    @State private var query: LibraryBrowseQuery
    private let preferences = LibraryBrowsePreferences()

    init(title: String, kind: MediaKind, source: Source, emptyIcon: String = "rectangle.stack",
         @ViewBuilder card: @escaping (MediaItem, Int) -> Card) {
        self.title = title; self.kind = kind; self.source = source; self.card = card
        self.emptyIcon = emptyIcon
        let capabilities = source.browseCapabilities(for: kind)
        let stored = capabilities.persistsChoices ? LibraryBrowsePreferences().load(kind: kind) : LibraryBrowseQuery(kind: kind)
        _query = State(initialValue: stored.constrained(by: capabilities))
    }

    private var capabilities: LibraryBrowseCapabilities { source.browseCapabilities(for: kind) }
    /// A provider-wide menu needs genres to offer; the movies menu keeps its place while they load.
    private var showsGenreMenu: Bool {
        capabilities.offersGenre(for: query) && (capabilities.genres == .moviesOnly || !source.availableGenres(for: kind).isEmpty)
    }

    private var items: [MediaItem] { source.loadedItems(for: kind) }
    private var total: Int { source.totalCount(for: kind) }
    private var loadingMore: Bool { source.isLoadingMore(for: kind) }
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 3)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                heading
                controlBar
                if !query.activeFilters.isEmpty { activeChips }
                content
            }
            .padding(.horizontal, HomeFeedMetrics.gutter).padding(.top, 12).padding(.bottom, HomeFeedMetrics.bottomRunway)
        }
        .id(query.key)
        .background(AppPalette.background)
        .scrollIndicators(.hidden)
        .toolbar(.hidden, for: .navigationBar)
        // Reloads from page one when the query or what is being browsed changes (for example the
        // signed-in session becoming available), and never because a page load started or ended.
        .task(id: "\(query.key)|\(source.browseIdentity)") {
            if capabilities.persistsChoices { preferences.save(query) }
            await source.loadPage(query.constrained(by: capabilities), reset: true)
        }
    }

    private var heading: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.largeTitle.bold())
            Spacer()
            if total > 0 { Text("\(total) titles").font(.caption).foregroundStyle(.white.opacity(0.55)) }
        }
    }

    private var controlBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if capabilities.offersSort {
                    Menu {
                        Picker("Sort", selection: $query.sort) {
                            ForEach(capabilities.sorts) { Text($0.rawValue).tag($0) }
                        }
                    } label: { BrowseChip(title: query.sort.rawValue, icon: "arrow.up.arrow.down") }
                }
                if showsGenreMenu {
                    Menu {
                        Button(LibraryBrowseQuery.allGenres) { query.genreSelection = LibraryBrowseQuery.allGenres }
                        ForEach(source.availableGenres(for: kind), id: \.self) { genre in
                            Button(genre) { query.genreSelection = genre }
                        }
                    } label: { BrowseChip(title: query.genreSelection, icon: "square.grid.2x2") }
                }
                if capabilities.offersWatchFilter {
                    Menu {
                        Picker("Watched", selection: $query.watchFilter) {
                            ForEach(capabilities.watchFilters) { Text($0.rawValue).tag($0) }
                        }
                    } label: { BrowseChip(title: query.watchFilter.rawValue, icon: "eye") }
                }
            }
        }
    }

    private var activeChips: some View {
        HStack(spacing: 8) {
            ForEach(query.activeFilters, id: \.self) { chip in
                Text(chip).font(.caption.weight(.medium)).padding(.horizontal, 10).padding(.vertical, 5)
                    .background(KyroTheme.highlight.opacity(0.18), in: Capsule())
            }
            Button("Clear") { query = query.cleared }.font(.caption.weight(.semibold))
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var content: some View {
        if items.isEmpty {
            if source.isLoading || loadingMore {
                LazyVGrid(columns: columns, spacing: 20) {
                    ForEach(0..<12, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: HomeFeedMetrics.posterRadius).fill(AppPalette.surface)
                            .aspectRatio(2 / 3, contentMode: .fit)
                    }
                }
            } else {
                VStack(spacing: 12) {
                    EmptyState(title: query.isDefault ? "Nothing here yet" : "No items match your filters",
                               message: source.errorMessage ?? "Try another filter or refresh your library.",
                               icon: emptyIcon)
                    if !query.isDefault { Button("Clear filters") { query = query.cleared }.buttonStyle(.borderedProminent) }
                }
            }
        } else {
            LazyVGrid(columns: columns, spacing: 20) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    card(item, index)
                        .onAppear {
                            if LibraryBrowseQuery.shouldLoadMore(appearingIndex: index, loaded: items.count,
                                                                  total: total, isLoading: loadingMore) {
                                Task { await source.loadPage(query, reset: false) }
                            }
                        }
                }
            }
            if loadingMore { ProgressView().frame(maxWidth: .infinity) }
        }
    }
}

struct BrowseChip: View {
    let title: String
    let icon: String
    var body: some View {
        Label(title, systemImage: icon)
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(AppPalette.surface, in: Capsule())
            .overlay(Capsule().stroke(KyroTheme.surfaceBorder))
    }
}
