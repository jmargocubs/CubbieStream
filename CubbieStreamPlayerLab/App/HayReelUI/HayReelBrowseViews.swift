import SwiftUI

// HayReel page-oriented library browse: sort/filter controls, poster grid, filter sheet.
// Product behavior: page through a LibraryBrowseDataSource, constrain controls by
// LibraryBrowseCapabilities, persist choices when allowed, load more near the end.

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

/// Provider-neutral browse grid over a `LibraryBrowseDataSource` with a caller-supplied card.
struct LibraryBrowseScreen<Source: LibraryBrowseDataSource, Card: View>: View {
    let title: String
    let kind: MediaKind
    let source: Source
    @ViewBuilder let card: (MediaItem, Int) -> Card
    var emptyIcon = "rectangle.stack"
    /// Optional page chrome (source selector / tabs) that scrolls with the posters.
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
    private var offersGenre: Bool {
        capabilities.offersGenre(for: query) && (capabilities.genres == .moviesOnly || !genres.isEmpty)
    }
    private var offersFilter: Bool { offersGenre || capabilities.offersWatchFilter }

    private var items: [MediaItem] { source.loadedItems(for: kind) }
    private var total: Int { source.totalCount(for: kind) }
    private var loadingMore: Bool { source.isLoadingMore(for: kind) }
    private var columns: [GridItem] { HayReelPosterGrid.columns(accessibilitySize: dynamicTypeSize.isAccessibilitySize) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: HayReelMetrics.spacing) {
                if let pageControls { pageControls } else { titleRow }
                if capabilities.offersSort || offersFilter { toolbar }
                if !query.hayChips.isEmpty { chipStrip }
                content.padding(.horizontal, HayReelMetrics.padding)
            }
            .padding(.bottom, HomeFeedMetrics.bottomRunway)
        }
        .id(query.key)
        .background(HayReelColor.background)
        .scrollIndicators(.hidden)
        .toolbar(.hidden, for: .navigationBar)
        .refreshable {
            if let onRefresh { await onRefresh() }
            else { await source.loadPage(query.constrained(by: capabilities), reset: true) }
        }
        .sheet(isPresented: $showFilters) {
            HayReelFilterSheet(query: $query, genres: genres, offersGenre: offersGenre,
                               watchFilters: capabilities.offersWatchFilter ? capabilities.watchFilters : [])
        }
        .task(id: "\(query.key)|\(source.browseIdentity)") {
            if capabilities.persistsChoices { preferences.save(query) }
            await source.loadPage(query.constrained(by: capabilities), reset: true)
        }
    }

    private var titleRow: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.hayTitle)
                .foregroundStyle(HayReelColor.onSurface)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 12)
            if total > 0 {
                Text("\(total.formatted())")
                    .font(.hayCaption.weight(.semibold))
                    .foregroundStyle(HayReelColor.secondaryText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(HayReelColor.chromeRestingFill))
                    .accessibilityLabel("\(total) titles")
            }
        }
        .padding(.horizontal, HayReelMetrics.padding)
        .padding(.top, HayReelMetrics.smallPadding)
    }

    private var toolbar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                sortControl
                filterControl
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 10) {
                sortControl
                filterControl
            }
        }
        .padding(.horizontal, HayReelMetrics.padding)
    }

    @ViewBuilder private var sortControl: some View {
        if capabilities.offersSort {
            Menu {
                ForEach(capabilities.sorts) { sort in
                    Button {
                        query.sort = sort
                    } label: {
                        if query.sort == sort {
                            Label(sort.hayLabel, systemImage: "checkmark")
                        } else {
                            Text(sort.hayLabel)
                        }
                    }
                }
            } label: {
                HayReelControlChip(icon: "arrow.up.arrow.down", text: query.sort.hayLabel,
                                   trailing: query.sort.hayDirectionLabel)
            }
            .accessibilityLabel("Sort by \(query.sort.hayLabel)")
        }
    }

    @ViewBuilder private var filterControl: some View {
        if offersFilter {
            Button { showFilters = true } label: {
                HayReelControlChip(icon: "line.3.horizontal.decrease", text: "Filter",
                                   badge: query.hayActiveFacetCount)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(query.hayActiveFacetCount > 0
                                ? "Filter, \(query.hayActiveFacetCount) active" : "Filter")
        }
    }

    private var chipStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(query.hayChips) { chip in
                    Button {
                        query = query.removing(chip)
                    } label: {
                        HStack(spacing: 6) {
                            Text(chip.label)
                                .font(.hayCaption.weight(.semibold))
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .bold))
                        }
                        .foregroundStyle(HayReelColor.onSurface)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(HayReelColor.surfaceElevated))
                        .overlay(Capsule().stroke(HayReelColor.outline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove \(chip.label)")
                }
            }
            .padding(.horizontal, HayReelMetrics.padding)
        }
    }

    @ViewBuilder private var content: some View {
        if items.isEmpty {
            if source.isLoading || loadingMore {
                LazyVGrid(columns: columns, spacing: HayReelPosterGrid.rowSpacing) {
                    ForEach(0..<(columns.count * 4), id: \.self) { _ in HayReelPosterSkeletonCard() }
                }
            } else if query.isDefault || query.hayChips.isEmpty {
                VStack(spacing: HayReelMetrics.spacing) {
                    HayReelEmptyStateView(icon: emptyIcon, title: "This library is empty",
                                          subtitle: source.errorMessage ?? "There is nothing in this library yet.")
                    if let onRefresh {
                        Button("Refresh") { Task { await onRefresh() } }
                            .buttonStyle(HayReelSecondaryButtonStyle())
                            .frame(width: 200)
                    }
                }
                .frame(minHeight: 320)
            } else {
                VStack(spacing: HayReelMetrics.spacing) {
                    HayReelEmptyStateView(icon: "line.3.horizontal.decrease.circle",
                                          title: "No matching titles",
                                          subtitle: source.errorMessage ?? "Try clearing filters.")
                    Button("Clear filters") { query = query.cleared }
                        .buttonStyle(HayReelPrimaryButtonStyle())
                        .frame(width: 200)
                }
                .frame(minHeight: 320)
            }
        } else {
            LazyVGrid(columns: columns, spacing: HayReelPosterGrid.rowSpacing) {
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
                ProgressView()
                    .tint(HayReelColor.onSurface)
                    .padding()
                    .frame(maxWidth: .infinity)
            }
        }
    }
}

// MARK: - Filter sheet

struct HayReelFilterSheet: View {
    @Binding var query: LibraryBrowseQuery
    let genres: [String]
    let offersGenre: Bool
    let watchFilters: [LibraryWatchFilter]

    @State private var draft: LibraryBrowseQuery
    @Environment(\.dismiss) private var dismiss

    init(query: Binding<LibraryBrowseQuery>, genres: [String], offersGenre: Bool,
         watchFilters: [LibraryWatchFilter]) {
        _query = query
        self.genres = genres
        self.offersGenre = offersGenre
        self.watchFilters = watchFilters
        _draft = State(initialValue: query.wrappedValue)
    }

    var body: some View {
        NavigationStack {
            List {
                if !watchFilters.isEmpty {
                    Section("Watch status") {
                        ForEach(watchFilters.filter { $0 != .all }) { filter in
                            row(filter.rawValue, selected: draft.watchFilter == filter) {
                                draft.watchFilter = draft.watchFilter == filter ? .all : filter
                            }
                        }
                    }
                }
                if offersGenre {
                    Section("Genre") {
                        NavigationLink {
                            genrePicker
                        } label: {
                            HStack {
                                Text("Choose genre")
                                    .foregroundStyle(HayReelColor.onSurface)
                                Spacer()
                                Text(draft.genre ?? "Any")
                                    .foregroundStyle(HayReelColor.secondaryText)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(HayReelColor.surface)
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Reset") {
                        draft.genreSelection = LibraryBrowseQuery.allGenres
                        draft.watchFilter = .all
                    }
                    .foregroundStyle(HayReelColor.secondaryText)
                    .disabled(draft.hayChips.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                        .foregroundStyle(HayReelColor.onSurface)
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
            row("Any genre", selected: draft.genre == nil) {
                draft.genreSelection = LibraryBrowseQuery.allGenres
            }
            ForEach(genres, id: \.self) { genre in
                row(genre, selected: draft.genre == genre) {
                    draft.genreSelection = genre
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(HayReelColor.surface)
        .navigationTitle("Genre")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(label).foregroundStyle(HayReelColor.onSurface)
                Spacer()
                if selected {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(HayReelColor.onSurface)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(HayReelColor.surfaceElevated)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

typealias SiloFilterSheet = HayReelFilterSheet
