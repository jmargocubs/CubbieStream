import SwiftUI

// HayReel library chrome: source selector, tabs, recommended shelves, collections.
// Product behavior: switch catalog source, Recommended / Library / Collections tabs,
// provider-driven recommendation rails, collection grids. Original HayReel layout.

// MARK: - Page controls

/// Source selector: catalog name with optional switch chevron and type caption.
struct HayReelLibrarySelectorButton: View {
    let title: String
    let caption: String
    let canSwitch: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 10) {
                Image(systemName: "rectangle.stack.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(HayReelColor.onSurface)
                    .frame(width: 34, height: 34)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(HayReelColor.surfaceElevated)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.hayTitle)
                            .foregroundStyle(HayReelColor.onSurface)
                            .lineLimit(1)
                        if canSwitch {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(HayReelColor.secondaryText)
                        }
                    }
                    if !caption.isEmpty {
                        Text(caption)
                            .font(.hayCaption)
                            .foregroundStyle(HayReelColor.secondaryText)
                            .lineLimit(1)
                    }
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

/// Underline-style Recommended / Library / Collections tabs.
struct HayReelLibraryTabSelector: View {
    @Binding var selectedTab: HayReelLibraryTab
    let tabs: [HayReelLibraryTab]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(tabs) { tab in
                    let selected = selectedTab == tab
                    Button {
                        withAnimation(.easeInOut(duration: HayReelMetrics.normalDuration)) {
                            selectedTab = tab
                        }
                    } label: {
                        VStack(spacing: 8) {
                            Text(tab.title)
                                .font(.subheadline.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? HayReelColor.onSurface : HayReelColor.secondaryText)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 36)
                            Rectangle()
                                .fill(selected ? HayReelColor.onSurface : Color.clear)
                                .frame(height: 2)
                                .padding(.horizontal, 8)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.horizontal, HayReelMetrics.padding)
        }
    }
}

/// Page header: selector row (optional trailing accessory) plus tab strip.
struct HayReelLibraryPageControls<Trailing: View>: View {
    let title: String
    let caption: String
    let canSwitch: Bool
    let onSwitch: () -> Void
    @Binding var selectedTab: HayReelLibraryTab
    let tabs: [HayReelLibraryTab]
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                HayReelLibrarySelectorButton(
                    title: title,
                    caption: caption,
                    canSwitch: canSwitch,
                    onTap: onSwitch
                )
                Spacer(minLength: 8)
                trailing()
            }
            .padding(.horizontal, HayReelMetrics.padding)
            .padding(.top, HayReelMetrics.smallPadding)
            .padding(.bottom, 4)
            if tabs.count > 1 {
                HayReelLibraryTabSelector(selectedTab: $selectedTab, tabs: tabs)
                    .padding(.bottom, 4)
            }
        }
    }
}

// MARK: - Source picker sheet

struct HayReelSourceOption: Identifiable, Hashable {
    let id: String
    let title: String
    let caption: String
    let icon: String
}

struct HayReelSourcePickerSheet: View {
    let options: [HayReelSourceOption]
    let selectedID: String?
    let onSelect: (HayReelSourceOption) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(options) { option in
                Button {
                    onSelect(option)
                    dismiss()
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: option.icon)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(HayReelColor.onSurface)
                            .frame(width: 36, height: 36)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(HayReelColor.surfaceElevated)
                            )
                        VStack(alignment: .leading, spacing: 2) {
                            Text(option.title)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(HayReelColor.onSurface)
                            Text(option.caption)
                                .font(.hayCaption)
                                .foregroundStyle(HayReelColor.secondaryText)
                        }
                        Spacer()
                        if option.id == selectedID {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(HayReelColor.onSurface)
                        }
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .accessibilityAddTraits(option.id == selectedID ? .isSelected : [])
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(HayReelColor.surface)
            .navigationTitle("Sources")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .preferredColorScheme(.dark)
    }
}

// MARK: - Recommended tab

/// Provider-driven shelves: Continue Watching, Next Up, Recently Added, Unwatched, Top Rated,
/// Latest Releases, then genre rows. Empty shelves are omitted.
struct HayReelRecommendedView: View {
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
        let spec: HayReelShelfSpec
        let items: [MediaItem]
        var id: String { spec.id }
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                pageControls
                switch phase {
                case .loading where shelves.isEmpty:
                    HayReelPosterRowsSkeleton(leadingStillRow: true)
                        .padding(.top, HayReelMetrics.smallPadding)
                case .failed(let message) where shelves.isEmpty:
                    HayReelErrorView(message: message) { reload += 1 }
                        .padding(.top, 60)
                default:
                    if shelves.isEmpty {
                        HayReelEmptyStateView(
                            icon: kind == .movie ? "film" : "tv",
                            title: "Nothing to recommend yet",
                            subtitle: "Titles appear here once your library has some."
                        )
                        .padding(.top, 80)
                    } else {
                        LazyVStack(alignment: .leading, spacing: HomeFeedMetrics.sectionSpacing) {
                            ForEach(shelves) { shelf in
                                HayReelFeedRow(
                                    title: shelf.spec.title,
                                    icon: shelf.spec.source == .continueWatching ? "play.circle.fill" : nil,
                                    items: shelf.items,
                                    usesStills: shelf.spec.usesStills,
                                    loader: .library(service),
                                    showsProgress: shelf.spec.source == .continueWatching,
                                    onAppearItem: { index in
                                        ArtworkPrefetch.prefetch(
                                            items: shelf.items,
                                            around: index,
                                            service: service,
                                            wide: shelf.spec.usesStills,
                                            targetPixelWidth: shelf.spec.usesStills ? 720 : 360
                                        )
                                    },
                                    onSelect: onSelect,
                                    onPlay: shelf.spec.usesStills ? onPlay : nil
                                )
                            }
                        }
                        .padding(.top, HayReelMetrics.smallPadding)
                    }
                }
            }
            .padding(.bottom, HomeFeedMetrics.bottomRunway)
        }
        .background(HayReelColor.background)
        .refreshable { reload += 1 }
        .task(id: "\(service.artworkScope)|\(kind.rawValue)|\(reload)|\(service.discoveryRows.count)|\(service.nextUpEpisodes.count)") {
            await load()
        }
    }

    @MainActor private func load() async {
        let scope = service.artworkScope
        if shelves.isEmpty { phase = .loading }
        let specs = HayReelRecommendedPlan.shelves(for: kind, genres: service.availableMovieGenres)
        var loaded: [String: [MediaItem]] = [:]
        var failures = 0
        let service = self.service
        let kind = self.kind
        await withTaskGroup(of: (String, [MediaItem]?).self) { group in
            for spec in specs {
                switch spec.source {
                case .continueWatching:
                    let resume = service.discoveryRows.first { $0.kind == .continueWatching }?.items ?? []
                    loaded[spec.id] = HayReelRecommendedPlan.continueWatching(resume, for: kind)
                case .nextUp:
                    loaded[spec.id] = service.nextUpEpisodes
                case .query(let sort, let genre, let watch):
                    group.addTask { @MainActor in
                        let page = try? await service.libraryShelf(
                            kind: kind,
                            sort: sort,
                            genre: genre,
                            watchFilter: watch
                        )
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
        let queryCount = specs.filter {
            if case .query = $0.source { return true }
            return false
        }.count
        phase = shelves.isEmpty && failures == queryCount && queryCount > 0
            ? .failed(service.errorMessage ?? "Recommendations could not be loaded.")
            : .ready
    }
}

// MARK: - Collections tab

struct HayReelCollectionsView: View {
    let service: LibraryService
    let pageControls: AnyView

    @State private var collections: [MediaCollection] = []
    @State private var phase: Phase = .loading
    @State private var reload = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private enum Phase: Equatable { case loading, ready, failed(String) }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: HayReelMetrics.padding) {
                pageControls
                Group {
                    switch phase {
                    case .loading where collections.isEmpty:
                        grid { ForEach(0..<12, id: \.self) { _ in HayReelPosterSkeletonCard() } }
                    case .failed(let message) where collections.isEmpty:
                        HayReelErrorView(message: message) { reload += 1 }
                            .padding(.top, 60)
                    default:
                        if collections.isEmpty {
                            HayReelEmptyStateView(
                                icon: "square.stack",
                                title: "No collections",
                                subtitle: "Collections from your server appear here."
                            )
                            .padding(.top, 80)
                        } else {
                            grid {
                                ForEach(collections) { collection in
                                    NavigationLink {
                                        HayReelCollectionDetailView(collection: collection, service: service)
                                    } label: {
                                        HayReelCollectionCard(collection: collection, loader: .library(service))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, HayReelMetrics.padding)
            }
            .padding(.bottom, HomeFeedMetrics.bottomRunway)
        }
        .background(HayReelColor.background)
        .refreshable { reload += 1 }
        .task(id: "\(service.artworkScope)|\(reload)") {
            let scope = service.artworkScope
            if collections.isEmpty { phase = .loading }
            do {
                let loaded = try await service.collections()
                guard !Task.isCancelled, scope == service.artworkScope else { return }
                collections = loaded.sorted {
                    $0.title.localizedStandardCompare($1.title) == .orderedAscending
                }
                phase = .ready
            } catch {
                guard !Task.isCancelled else { return }
                phase = .failed(error.localizedDescription)
            }
        }
    }

    private func grid<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        LazyVGrid(
            columns: HayReelPosterGrid.columns(accessibilitySize: dynamicTypeSize.isAccessibilitySize),
            spacing: HayReelPosterGrid.rowSpacing,
            content: content
        )
    }
}

struct HayReelCollectionDetailView: View {
    let collection: MediaCollection
    let service: LibraryService

    @State private var items: [MediaItem] = []
    @State private var phase: Phase = .loading
    @State private var reload = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private enum Phase: Equatable { case loading, ready, failed(String) }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: HayReelMetrics.padding) {
                Text(collection.title)
                    .font(.title.bold())
                    .foregroundStyle(HayReelColor.onSurface)
                if let overview = collection.overview, !overview.isEmpty {
                    Text(overview)
                        .font(.subheadline)
                        .foregroundStyle(HayReelColor.onSurface.opacity(0.8))
                        .lineLimit(5)
                }
                switch phase {
                case .loading where items.isEmpty:
                    LazyVGrid(
                        columns: HayReelPosterGrid.columns(accessibilitySize: dynamicTypeSize.isAccessibilitySize),
                        spacing: HayReelPosterGrid.rowSpacing
                    ) {
                        ForEach(0..<6, id: \.self) { _ in HayReelPosterSkeletonCard() }
                    }
                case .failed(let message) where items.isEmpty:
                    HayReelErrorView(message: message) { reload += 1 }
                        .padding(.top, 40)
                default:
                    if items.isEmpty {
                        HayReelEmptyStateView(icon: "square.stack", title: "This collection is empty")
                            .padding(.top, 60)
                    } else {
                        LazyVGrid(
                            columns: HayReelPosterGrid.columns(accessibilitySize: dynamicTypeSize.isAccessibilitySize),
                            spacing: HayReelPosterGrid.rowSpacing
                        ) {
                            ForEach(items) { item in
                                NavigationLink(value: HomeSelection.library(item)) {
                                    HayReelGridPosterCard(item: item, loader: .library(service))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, HayReelMetrics.padding)
            .padding(.bottom, HomeFeedMetrics.bottomRunway)
        }
        .background(HayReelColor.background)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(HayReelColor.background, for: .navigationBar)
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

typealias SiloLibrarySelectorButton = HayReelLibrarySelectorButton
typealias SiloLibraryTabSelector = HayReelLibraryTabSelector
typealias SiloLibraryPageControls = HayReelLibraryPageControls
typealias SiloSourceOption = HayReelSourceOption
typealias SiloSourcePickerSheet = HayReelSourcePickerSheet
typealias SiloRecommendedView = HayReelRecommendedView
typealias SiloCollectionsView = HayReelCollectionsView
typealias SiloCollectionDetailView = HayReelCollectionDetailView
