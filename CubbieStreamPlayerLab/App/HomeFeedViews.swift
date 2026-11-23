import SwiftUI

// Adapted from Silo (AGPL-3.0-or-later), Copyright (C) 2026 Silo Media L.L.C. and contributors.
// Donor: jmargocubs/Kyro @ ae62d49f8ecb7d4cd4f8ba7a76d98e15b46bf0ca
//   iosApp/iosApp/Screens/Browse/BrowseView.swift     (scroll container led by page controls, control bar
//                                                     with Sort / Filter chips, removable active-filter chips,
//                                                     empty reasons "This library is empty" / "No items match
//                                                     your current filters" + Clear filters, pull to refresh)
//   iosApp/iosApp/Screens/Browse/CatalogGrid.swift    (three-column phone grid, skeleton cards while the first
//                                                     page loads, load-more near the end, trailing spinner)
//   iosApp/iosApp/Screens/Browse/FilterView.swift     (plain-list sheet, check rows, drill-in category picker,
//                                                     Reset, medium/large detents, commit on dismiss)
//   iosApp/iosApp/Components/CatalogControlChip.swift (see SiloControlChip)
// Modified for Kyro X (2026-11-23): driven by the provider-neutral `LibraryBrowseDataSource` /
// `LibraryBrowseQuery` (Jellyfin/Silo through LibraryService, IPTV VOD through its bridge); controls are
// limited to `LibraryBrowseCapabilities`; Silo's facets (resolution, dynamic range, people, studios…),
// shuffle and server-side search shortcut are not ported. Kyro X's paging seam is Kyro-original.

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

// MARK: - Library tab (Silo BrowseView)

/// A provider-neutral, page-oriented browse grid. It reads a `LibraryBrowseDataSource` and draws
/// whatever `card` returns, so another catalog (for example paginated IPTV VOD) reuses it by
/// supplying a data source and a card builder. Only loaded pages are ever materialized.
struct LibraryBrowseScreen<Source: LibraryBrowseDataSource, Card: View>: View {
    let title: String
    let kind: MediaKind
    let source: Source
    @ViewBuilder let card: (MediaItem, Int) -> Card
    var emptyIcon = "rectangle.stack"
    /// The page's selector and tabs, drawn at the top of the scroll content (Silo's
    /// `LibraryPageScrollContainer`) so they scroll with the posters.
    var pageControls: AnyView?
    var onRefresh: (() async -> Void)?

    @State private var query: LibraryBrowseQuery
    @State private var showFilters = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private let preferences = LibraryBrowsePreferences()

    init(title: String, kind: MediaKind, source: Source, emptyIcon: String = "rectangle.stack",
         pageControls: AnyView? = nil, onRefresh: (() async -> Void)? = nil,
         @ViewBuilder card: @escaping (MediaItem, Int) -> Card) {
        self.title = title; self.kind = kind; self.source = source; self.card = card
        self.emptyIcon = emptyIcon; self.pageControls = pageControls; self.onRefresh = onRefresh
        let capabilities = source.browseCapabilities(for: kind)
        let stored = capabilities.persistsChoices ? LibraryBrowsePreferences().load(kind: kind) : LibraryBrowseQuery(kind: kind)
        _query = State(initialValue: stored.constrained(by: capabilities))
    }

    private var capabilities: LibraryBrowseCapabilities { source.browseCapabilities(for: kind) }
    private var genres: [String] { source.availableGenres(for: kind) }
    /// A provider-wide menu needs genres to offer; the movies menu keeps its place while they load.
    private var offersGenre: Bool {
        capabilities.offersGenre(for: query) && (capabilities.genres == .moviesOnly || !genres.isEmpty)
    }
    private var offersFilter: Bool { offersGenre || capabilities.offersWatchFilter }

    private var items: [MediaItem] { source.loadedItems(for: kind) }
    private var total: Int { source.totalCount(for: kind) }
    private var loadingMore: Bool { source.isLoadingMore(for: kind) }
    private var columns: [GridItem] { SiloPosterGrid.columns(accessibilitySize: dynamicTypeSize.isAccessibilitySize) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SiloMetrics.padding) {
                if let pageControls { pageControls } else { heading }
                if capabilities.offersSort || offersFilter { controlBar }
                if !query.siloChips.isEmpty { activeChips }
                content.padding(.horizontal, SiloMetrics.padding)
            }
            .padding(.bottom, HomeFeedMetrics.bottomRunway)
        }
        .id(query.key)
        .background(SiloColor.background)
        .scrollIndicators(.hidden)
        .toolbar(.hidden, for: .navigationBar)
        .refreshable {
            if let onRefresh { await onRefresh() } else { await source.loadPage(query.constrained(by: capabilities), reset: true) }
        }
        .sheet(isPresented: $showFilters) {
            SiloFilterSheet(query: $query, genres: genres, offersGenre: offersGenre,
                            watchFilters: capabilities.offersWatchFilter ? capabilities.watchFilters : [])
        }
        // Reloads from page one when the query or what is being browsed changes (for example the
        // signed-in session becoming available), and never because a page load started or ended.
        .task(id: "\(query.key)|\(source.browseIdentity)") {
            if capabilities.persistsChoices { preferences.save(query) }
            await source.loadPage(query.constrained(by: capabilities), reset: true)
        }
    }

    private var heading: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.siloTitle).foregroundStyle(SiloColor.onSurface)
            Spacer()
            if total > 0 { Text("\(total) titles").font(.siloCaption).foregroundStyle(SiloColor.secondaryText) }
        }
        .padding(.horizontal, SiloMetrics.padding)
        .padding(.top, SiloMetrics.smallPadding)
    }

    /// Sort + Filter chips; stacked at accessibility sizes instead of breaking labels mid-word.
    private var controlBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 9) {
                sortMenu; filterButton; Spacer(minLength: 0)
                if total > 0 { countLabel }
            }
            VStack(alignment: .leading, spacing: 9) { sortMenu; filterButton }
        }
        .padding(.horizontal, SiloMetrics.padding)
    }

    private var countLabel: some View {
        Text("\(total) titles").font(.siloCaption).foregroundStyle(SiloColor.secondaryText).lineLimit(1)
    }

    @ViewBuilder private var sortMenu: some View {
        if capabilities.offersSort {
            Menu {
                ForEach(capabilities.sorts) { sort in
                    Button {
                        query.sort = sort
                    } label: {
                        if query.sort == sort { Label(sort.siloLabel, systemImage: "checkmark") } else { Text(sort.siloLabel) }
                    }
                }
            } label: {
                SiloControlChip(icon: "arrow.up.arrow.down", text: query.sort.siloLabel,
                                trailing: query.sort.siloDirectionLabel)
            }
            .accessibilityLabel("Sort by \(query.sort.siloLabel)")
        }
    }

    @ViewBuilder private var filterButton: some View {
        if offersFilter {
            Button { showFilters = true } label: {
                SiloControlChip(icon: "line.3.horizontal.decrease", text: "Filter", badge: query.siloActiveFacetCount)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(query.siloActiveFacetCount > 0 ? "Filter, \(query.siloActiveFacetCount) active" : "Filter")
        }
    }

    private var activeChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(query.siloChips) { chip in
                    HStack(spacing: 4) {
                        Text(chip.label).font(.siloCaption).foregroundStyle(SiloColor.onSurface)
                        Button { query = query.removing(chip) } label: {
                            Image(systemName: "xmark.circle.fill").font(.system(size: 14))
                                .foregroundStyle(SiloColor.secondaryText)
                        }
                        .accessibilityLabel("Remove \(chip.label)")
                    }
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .siloGlassCapsule()
                }
            }
            .padding(.horizontal, SiloMetrics.padding)
        }
    }

    @ViewBuilder private var content: some View {
        if items.isEmpty {
            if source.isLoading || loadingMore {
                // First page still loading: the grid's own shape, unfilled.
                LazyVGrid(columns: columns, spacing: SiloPosterGrid.rowSpacing) {
                    ForEach(0..<(columns.count * 4), id: \.self) { _ in SiloPosterSkeletonCard() }
                }
            } else if query.isDefault || query.siloChips.isEmpty {
                VStack(spacing: SiloMetrics.padding) {
                    SiloEmptyStateView(icon: emptyIcon, title: "This library is empty",
                                       subtitle: source.errorMessage ?? "There is nothing in this library yet.")
                    if let onRefresh {
                        Button("Refresh") { Task { await onRefresh() } }
                            .buttonStyle(SiloSecondaryButtonStyle()).frame(width: 200)
                    }
                }
                .frame(minHeight: 320)
            } else {
                VStack(spacing: SiloMetrics.padding) {
                    SiloEmptyStateView(icon: "line.3.horizontal.decrease.circle",
                                       title: "No items match your current filters",
                                       subtitle: source.errorMessage)
                    Button("Clear filters") { query = query.cleared }
                        .buttonStyle(SiloPrimaryButtonStyle()).frame(width: 200)
                }
                .frame(minHeight: 320)
            }
        } else {
            LazyVGrid(columns: columns, spacing: SiloPosterGrid.rowSpacing) {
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
            if loadingMore {
                ProgressView().tint(SiloColor.onSurface).padding().frame(maxWidth: .infinity)
            }
        }
    }
}

// MARK: - Filter sheet (Silo FilterView)

struct SiloFilterSheet: View {
    @Binding var query: LibraryBrowseQuery
    let genres: [String]
    let offersGenre: Bool
    let watchFilters: [LibraryWatchFilter]

    @State private var draft: LibraryBrowseQuery
    @Environment(\.dismiss) private var dismiss

    init(query: Binding<LibraryBrowseQuery>, genres: [String], offersGenre: Bool, watchFilters: [LibraryWatchFilter]) {
        _query = query
        self.genres = genres; self.offersGenre = offersGenre; self.watchFilters = watchFilters
        _draft = State(initialValue: query.wrappedValue)
    }

    var body: some View {
        NavigationStack {
            List {
                if !watchFilters.isEmpty {
                    Section {
                        ForEach(watchFilters.filter { $0 != .all }) { filter in
                            checkRow(filter.rawValue, isOn: draft.watchFilter == filter) {
                                draft.watchFilter = draft.watchFilter == filter ? .all : filter
                            }
                        }
                    }
                }
                if offersGenre {
                    Section {
                        NavigationLink {
                            genrePicker
                        } label: {
                            HStack {
                                Text("Genre").foregroundStyle(SiloColor.onSurface)
                                Spacer()
                                Text(draft.genre ?? "Any").foregroundStyle(SiloColor.secondaryText).lineLimit(1)
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 50)
            .background(SiloColor.surfaceVariant)
            .navigationTitle("Filter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Reset") { draft.genreSelection = LibraryBrowseQuery.allGenres; draft.watchFilter = .all }
                        .foregroundStyle(SiloColor.secondaryText)
                        .disabled(draft.siloChips.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.foregroundStyle(SiloColor.onSurface)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .preferredColorScheme(.dark)
        .onDisappear { if draft != query { query = draft } }
    }

    private var genrePicker: some View {
        List {
            checkRow("Any genre", isOn: draft.genre == nil) { draft.genreSelection = LibraryBrowseQuery.allGenres }
            ForEach(genres, id: \.self) { genre in
                checkRow(genre, isOn: draft.genre == genre) { draft.genreSelection = genre }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(SiloColor.surfaceVariant)
        .navigationTitle("Genre")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func checkRow(_ label: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(label).foregroundStyle(SiloColor.onSurface)
                Spacer()
                if isOn { Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(SiloColor.onSurface) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
