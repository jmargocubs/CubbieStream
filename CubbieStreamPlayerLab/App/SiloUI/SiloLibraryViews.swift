import SwiftUI

// Adapted from Silo (AGPL-3.0-or-later), Copyright (C) 2026 Silo Media L.L.C. and contributors.
// Donor: jmargocubs/Kyro @ ae62d49f8ecb7d4cd4f8ba7a76d98e15b46bf0ca
//   iosApp/iosApp/Screens/Browse/LibrariesTabView.swift  (LibrarySelectorButton: title + chevron over a type
//                                                        caption; LibraryPickerSheet; header stack of selector
//                                                        then tab chips, scrolling with the content)
//   iosApp/iosApp/Screens/Browse/BrowseView.swift        (LibraryPageTabSelector capsule chips;
//                                                        LibraryRecommendedView rows; empty/error states)
//   iosApp/iosApp/Screens/Collections/CollectionsView.swift, CollectionDetailView.swift (poster grid of
//                                                        collections, collection detail grid)
// Modified for Kyro X (2026-11-23): sources are Kyro X catalogs (the signed-in media server, or an Xtream
// IPTV VOD provider), never merged; Recommended rows are rebuilt from neutral provider queries
// (`SiloRecommendedPlan`); collections come from the optional `MediaServerAdapter` collections API.

// MARK: - Page controls

/// Library selector: the catalog name with a chevron, above a type caption.
struct SiloLibrarySelectorButton: View {
    let title: String
    let caption: String
    let canSwitch: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(title).font(.siloTitle).foregroundStyle(SiloColor.onSurface).lineLimit(1)
                    if canSwitch {
                        Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(SiloColor.onSurface)
                    }
                }
                if !caption.isEmpty {
                    Text(caption).font(.siloCaption).foregroundStyle(SiloColor.secondaryText).lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canSwitch)
        .accessibilityLabel("\(title), \(caption)")
        .accessibilityHint(canSwitch ? "Choose another source" : "")
    }
}

/// Recommended / Library / Collections capsule chips.
struct SiloLibraryTabSelector: View {
    @Binding var selectedTab: SiloLibraryTab
    let tabs: [SiloLibraryTab]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(tabs) { tab in
                    let selected = selectedTab == tab
                    Button {
                        withAnimation(.easeInOut(duration: SiloMetrics.normalDuration)) { selectedTab = tab }
                    } label: {
                        Text(tab.title)
                            .font(.siloCaption).fontWeight(selected ? .semibold : .regular)
                            .foregroundStyle(selected ? SiloColor.background : SiloColor.secondaryText)
                            .padding(.horizontal, 16).padding(.vertical, 8)
                            .background(Capsule().fill(selected ? SiloColor.onSurface : SiloColor.surfaceElevated))
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.horizontal, SiloMetrics.padding)
        }
    }
}

/// The page header: selector row (with optional trailing accessory) and the tab chips.
struct SiloLibraryPageControls<Trailing: View>: View {
    let title: String
    let caption: String
    let canSwitch: Bool
    let onSwitch: () -> Void
    @Binding var selectedTab: SiloLibraryTab
    let tabs: [SiloLibraryTab]
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                SiloLibrarySelectorButton(title: title, caption: caption, canSwitch: canSwitch, onTap: onSwitch)
                Spacer(minLength: 8)
                trailing()
            }
            .padding(.horizontal, SiloMetrics.padding)
            .padding(.top, SiloMetrics.smallPadding)
            .padding(.bottom, SiloMetrics.smallPadding)
            if tabs.count > 1 {
                SiloLibraryTabSelector(selectedTab: $selectedTab, tabs: tabs)
                    .padding(.bottom, SiloMetrics.smallPadding)
            }
        }
    }
}

// MARK: - Source picker sheet

struct SiloSourceOption: Identifiable, Hashable {
    let id: String
    let title: String
    let caption: String
    let icon: String
}

struct SiloSourcePickerSheet: View {
    let options: [SiloSourceOption]
    let selectedID: String?
    let onSelect: (SiloSourceOption) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(options) { option in
                Button {
                    onSelect(option); dismiss()
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: option.icon).font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(SiloColor.onSurface).frame(width: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(option.title).font(.body.weight(.semibold)).foregroundStyle(SiloColor.onSurface)
                            Text(option.caption).font(.siloCaption).foregroundStyle(SiloColor.secondaryText)
                        }
                        Spacer()
                        if option.id == selectedID {
                            Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(SiloColor.onSurface)
                        }
                    }
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .accessibilityAddTraits(option.id == selectedID ? .isSelected : [])
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(SiloColor.surfaceVariant)
            .navigationTitle("Sources")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
        .preferredColorScheme(.dark)
    }
}

// MARK: - Recommended tab

/// Rows of the library rebuilt from provider queries: Continue Watching, Next Up (TV), Recently
/// Added, Unwatched, Top Rated, Latest Releases, then a few genre rows. Empty rows are dropped.
struct SiloRecommendedView: View {
    let kind: MediaKind
    let service: LibraryService
    let pageControls: AnyView
    let onSelect: (MediaItem) -> Void
    var onPlay: ((MediaItem) -> Void)? = nil

    @State private var shelves: [LoadedShelf] = []
    @State private var phase: Phase = .loading
    @State private var reload = 0

    private enum Phase: Equatable { case loading, ready, failed(String) }

    private struct LoadedShelf: Identifiable {
        let spec: SiloShelfSpec
        let items: [MediaItem]
        var id: String { spec.id }
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                pageControls
                switch phase {
                case .loading where shelves.isEmpty:
                    SiloPosterRowsSkeleton(leadingStillRow: true).padding(.top, SiloMetrics.smallPadding)
                case .failed(let message) where shelves.isEmpty:
                    SiloErrorView(message: message) { reload += 1 }.padding(.top, 60)
                default:
                    if shelves.isEmpty {
                        SiloEmptyStateView(icon: kind == .movie ? "film" : "tv", title: "Nothing to recommend yet",
                                           subtitle: "Titles appear here once your library has some.")
                            .padding(.top, 80)
                    } else {
                        LazyVStack(alignment: .leading, spacing: HomeFeedMetrics.sectionSpacing) {
                            ForEach(shelves) { shelf in
                                SiloFeedRow(title: shelf.spec.title,
                                            icon: shelf.spec.source == .continueWatching ? "play.circle.fill" : nil,
                                            items: shelf.items, usesStills: shelf.spec.usesStills,
                                            loader: .library(service),
                                            showsProgress: shelf.spec.source == .continueWatching,
                                            onAppearItem: { index in
                                                ArtworkPrefetch.prefetch(items: shelf.items, around: index, service: service,
                                                                         wide: shelf.spec.usesStills,
                                                                         targetPixelWidth: shelf.spec.usesStills ? 720 : 360)
                                            },
                                            onSelect: onSelect,
                                            onPlay: shelf.spec.usesStills ? onPlay : nil)
                            }
                        }
                        .padding(.top, SiloMetrics.smallPadding)
                    }
                }
            }
            .padding(.bottom, HomeFeedMetrics.bottomRunway)
        }
        .background(SiloColor.background)
        .refreshable { reload += 1 }
        .task(id: "\(service.artworkScope)|\(kind.rawValue)|\(reload)|\(service.discoveryRows.count)|\(service.nextUpEpisodes.count)") {
            await load()
        }
    }

    @MainActor private func load() async {
        let scope = service.artworkScope
        if shelves.isEmpty { phase = .loading }
        let specs = SiloRecommendedPlan.shelves(for: kind, genres: service.availableMovieGenres)
        var loaded: [String: [MediaItem]] = [:]
        var failures = 0
        let service = self.service
        let kind = self.kind
        await withTaskGroup(of: (String, [MediaItem]?).self) { group in
            for spec in specs {
                switch spec.source {
                case .continueWatching:
                    let resume = service.discoveryRows.first { $0.kind == .continueWatching }?.items ?? []
                    loaded[spec.id] = SiloRecommendedPlan.continueWatching(resume, for: kind)
                case .nextUp:
                    loaded[spec.id] = service.nextUpEpisodes
                case .query(let sort, let genre, let watch):
                    group.addTask { @MainActor in
                        let page = try? await service.libraryShelf(kind: kind, sort: sort, genre: genre, watchFilter: watch)
                        return (spec.id, page?.items)
                    }
                }
            }
            for await (id, items) in group {
                if let items { loaded[id] = items } else { failures += 1 }
            }
        }
        guard !Task.isCancelled, scope == service.artworkScope else { return }
        shelves = specs.compactMap { spec in
            guard let items = loaded[spec.id], !items.isEmpty else { return nil }
            return LoadedShelf(spec: spec, items: Array(items.prefix(30)))
        }
        let queryCount = specs.filter { if case .query = $0.source { true } else { false } }.count
        phase = shelves.isEmpty && failures == queryCount && queryCount > 0
            ? .failed(service.errorMessage ?? "Recommendations could not be loaded.") : .ready
    }
}

// MARK: - Collections tab

struct SiloCollectionsView: View {
    let service: LibraryService
    let pageControls: AnyView

    @State private var collections: [MediaCollection] = []
    @State private var phase: Phase = .loading
    @State private var reload = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private enum Phase: Equatable { case loading, ready, failed(String) }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: SiloMetrics.padding) {
                pageControls
                Group {
                    switch phase {
                    case .loading where collections.isEmpty:
                        grid { ForEach(0..<12, id: \.self) { _ in SiloPosterSkeletonCard() } }
                    case .failed(let message) where collections.isEmpty:
                        SiloErrorView(message: message) { reload += 1 }.padding(.top, 60)
                    default:
                        if collections.isEmpty {
                            SiloEmptyStateView(icon: "square.stack", title: "No collections",
                                               subtitle: "Collections from your server appear here.")
                                .padding(.top, 80)
                        } else {
                            grid {
                                ForEach(collections) { collection in
                                    NavigationLink {
                                        SiloCollectionDetailView(collection: collection, service: service)
                                    } label: {
                                        SiloCollectionCard(collection: collection, loader: .library(service))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, SiloMetrics.padding)
            }
            .padding(.bottom, HomeFeedMetrics.bottomRunway)
        }
        .background(SiloColor.background)
        .refreshable { reload += 1 }
        .task(id: "\(service.artworkScope)|\(reload)") {
            let scope = service.artworkScope
            if collections.isEmpty { phase = .loading }
            do {
                let loaded = try await service.collections()
                guard !Task.isCancelled, scope == service.artworkScope else { return }
                collections = loaded.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                phase = .ready
            } catch {
                guard !Task.isCancelled else { return }
                phase = .failed(error.localizedDescription)
            }
        }
    }

    private func grid<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        LazyVGrid(columns: SiloPosterGrid.columns(accessibilitySize: dynamicTypeSize.isAccessibilitySize),
                  spacing: SiloPosterGrid.rowSpacing, content: content)
    }
}

struct SiloCollectionDetailView: View {
    let collection: MediaCollection
    let service: LibraryService

    @State private var items: [MediaItem] = []
    @State private var phase: Phase = .loading
    @State private var reload = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private enum Phase: Equatable { case loading, ready, failed(String) }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: SiloMetrics.padding) {
                Text(collection.title).font(.title.bold()).foregroundStyle(SiloColor.onSurface)
                if let overview = collection.overview, !overview.isEmpty {
                    Text(overview).font(.subheadline).foregroundStyle(SiloColor.onSurface.opacity(0.8))
                        .lineLimit(4)
                }
                switch phase {
                case .loading where items.isEmpty:
                    LazyVGrid(columns: SiloPosterGrid.columns(accessibilitySize: dynamicTypeSize.isAccessibilitySize),
                              spacing: SiloPosterGrid.rowSpacing) {
                        ForEach(0..<6, id: \.self) { _ in SiloPosterSkeletonCard() }
                    }
                case .failed(let message) where items.isEmpty:
                    SiloErrorView(message: message) { reload += 1 }.padding(.top, 40)
                default:
                    if items.isEmpty {
                        SiloEmptyStateView(icon: "square.stack", title: "This collection is empty").padding(.top, 60)
                    } else {
                        LazyVGrid(columns: SiloPosterGrid.columns(accessibilitySize: dynamicTypeSize.isAccessibilitySize),
                                  spacing: SiloPosterGrid.rowSpacing) {
                            ForEach(items) { item in
                                NavigationLink(value: HomeSelection.library(item)) {
                                    SiloGridPosterCard(item: item, loader: .library(service))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, SiloMetrics.padding)
            .padding(.bottom, HomeFeedMetrics.bottomRunway)
        }
        .background(SiloColor.background)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(SiloColor.background, for: .navigationBar)
        .task(id: "\(collection.id)|\(service.artworkScope)|\(reload)") {
            let scope = service.artworkScope
            do {
                let loaded = try await service.collectionItems(collection)
                guard !Task.isCancelled, scope == service.artworkScope else { return }
                items = loaded.sorted { ($0.year ?? 0, $0.title) < ($1.year ?? 0, $1.title) }
                phase = .ready
            } catch {
                guard !Task.isCancelled else { return }
                phase = .failed(error.localizedDescription)
            }
        }
    }
}
