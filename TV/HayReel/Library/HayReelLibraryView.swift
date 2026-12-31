import SwiftUI

/// Focus-first Library for Apple TV: Movies, TV Shows, Collections, Continue Watching,
/// and favorites — fresh HayReel UI over shared `MediaItem` / `MediaCollection` types.
private enum HayReelLibraryFilter: String, CaseIterable, Identifiable {
    case all, movies, series, collections
    var id: Self { self }
    var title: String {
        switch self {
        case .all: "All"
        case .movies: "Movies"
        case .series: "TV Shows"
        case .collections: "Collections"
        }
    }
}

struct HayReelLibraryView: View {
    @Environment(HayReelSession.self) private var session
    @State private var filter: HayReelLibraryFilter = .all

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 32) {
                header
                kindFilters
                if filter == .all, !session.continueWatching.isEmpty {
                    HayReelLibraryShelf(title: "Continue Watching") {
                        ForEach(session.continueWatching.prefix(12)) { item in
                            poster(for: item, badge: "RESUME")
                        }
                    }
                }
                if filter == .all, !session.favoriteLibraryItems.isEmpty {
                    HayReelLibraryShelf(title: "Favorites") {
                        ForEach(session.favoriteLibraryItems.prefix(16)) { item in
                            poster(for: item)
                        }
                    }
                }
                if filter == .all || filter == .movies {
                    HayReelLibraryShelf(
                        title: "Movies",
                        subtitle: "\(session.movies.count) titles"
                    ) {
                        ForEach(session.movies) { item in
                            poster(for: item)
                        }
                    }
                }
                if filter == .all || filter == .series {
                    HayReelLibraryShelf(
                        title: "TV Shows",
                        subtitle: "\(session.series.count) series"
                    ) {
                        ForEach(session.series) { item in
                            poster(for: item)
                        }
                    }
                }
                if filter == .all || filter == .collections {
                    HayReelLibraryShelf(
                        title: "Collections",
                        subtitle: session.collections.isEmpty ? "No collections yet." : nil
                    ) {
                        ForEach(session.collections) { collection in
                            HayReelCollectionCard(
                                title: collection.title,
                                subtitle: collection.overview
                            ) {
                                session.openLibraryDetail(collectionID: collection.id)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 60)
            .padding(.vertical, 36)
        }
        .background(HayReelBackdrop())
        .navigationTitle("Library")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Library")
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(HayReelTheme.textPrimary)
            Text(session.usingPreviewCatalog
                 ? "Preview catalog — open a title for detail and AetherEngine playback."
                 : "Movies, TV shows, and collections from your providers.")
                .font(.title3)
                .foregroundStyle(HayReelTheme.textSecondary)
        }
        .focusSection()
    }

    private var kindFilters: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 16) {
                ForEach(HayReelLibraryFilter.allCases) { option in
                    filterChip(title: option.title, selected: filter == option) {
                        filter = option
                    }
                }
            }
            .padding(.vertical, 8)
        }
        .focusSection()
    }

    private func filterChip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
        }
        .buttonStyle(.card)
        .tint(selected ? HayReelTheme.accent : HayReelTheme.textSecondary)
    }

    private func poster(for item: MediaItem, badge: String? = nil) -> some View {
        HayReelPosterCard(
            title: item.title,
            subtitle: posterSubtitle(item),
            badge: badge,
            accentHex: item.accent
        ) {
            session.openLibraryDetail(itemID: item.id)
        }
    }

    private func posterSubtitle(_ item: MediaItem) -> String? {
        if let year = item.year {
            return String(year)
        }
        return item.subtitle.isEmpty ? nil : item.subtitle
    }
}
