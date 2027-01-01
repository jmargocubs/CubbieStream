import SwiftUI

struct UniversalHomeCustomization: View {
    @AppStorage(UniversalHomePreferences.key) private var stored = Data()
    private var preferences: UniversalHomePreferences { .init(data: stored) }

    var body: some View {
        List {
            Section {
                ForEach(preferences.orderedRows) { row in
                    Toggle(row.title, isOn: Binding(
                        get: { !preferences.hidden.contains(row) },
                        set: { enabled in
                            var updated = preferences
                            if enabled { updated.hidden.remove(row) } else { updated.hidden.insert(row) }
                            stored = updated.data
                        }
                    ))
                    .accessibilityAction(named: Text("Move up")) { move(row, by: -1) }
                    .accessibilityAction(named: Text("Move down")) { move(row, by: 1) }
                }
                .onMove { offsets, destination in
                    var updated = preferences
                    updated.order = updated.orderedRows
                    updated.order.move(fromOffsets: offsets, toOffset: destination)
                    stored = updated.data
                }
            } footer: {
                Text("Use Edit to reorder. Rows without content stay hidden on Home but keep their settings.")
            }
            Button("Restore Default Configuration") { stored = UniversalHomePreferences().data }
        }
        .navigationTitle("Customize Home")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .primaryAction) { EditButton() } }
    }

    private func move(_ row: UniversalHomeRow, by delta: Int) {
        var updated = preferences
        updated.order = updated.orderedRows
        guard let index = updated.order.firstIndex(of: row), updated.order.indices.contains(index + delta) else { return }
        updated.order.swapAt(index, index + delta)
        stored = updated.data
    }
}

struct UniversalHomeRail<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: HomeFeedMetrics.headerGap) {
            HayReelFeedSectionHeader(title: title, icon: nil)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: HomeFeedMetrics.cardSpacing, content: content)
                    .padding(.horizontal, HomeFeedMetrics.gutter)
            }
        }
    }
}

struct HomeServiceLogo: View {
    let service: HomeStreamingService
    @State private var image: UIImage?

    var body: some View {
        VStack(spacing: 8) {
            Group {
                if let image { Image(uiImage: image).resizable().scaledToFit() }
                else { Image(systemName: "play.tv").font(.title2) }
            }
            .frame(width: 64, height: 64)
            .background(AppPalette.surface)
            .clipShape(RoundedRectangle(cornerRadius: HomeFeedMetrics.posterRadius))
            Text(service.name).font(.hayCaption).multilineTextAlignment(.center)
        }
        .foregroundStyle(HayReelColor.onSurface)
        .frame(width: 90)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(service.name)
        .task(id: service.logoPath) {
            guard let url = TMDBImage.url(path: service.logoPath, size: .posterSmall) else { return }
            let logo = await TMDBImageLoader.shared.image(for: url, maxPixel: 154)
            if !Task.isCancelled { image = logo }
        }
    }
}

struct HomeServiceBrowse: View {
    let service: HomeStreamingService
    let region: String
    let items: [UnifiedLibraryItem]
    let runtime: UnifiedLibraryRuntime
    let cache: HomeAvailabilityCache
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(PlaybackCoordinator.self) private var playback
    @State private var selected: UnifiedLibraryItem?
    @State private var query = ""
    @State private var discovered: [UnifiedLibraryItem] = []
    @State private var paging: HomeServicePaging?
    @State private var generation: Int?
    @State private var batch = 0
    @State private var loading = true
    @State private var unavailable = false
    @State private var visibleCount = 60

    private struct Request: Hashable {
        let generation: Int
        let batch: Int
    }

    private var matchingItems: [UnifiedLibraryItem] {
        var seen = Set<String>()
        var identities = Set<String>()
        let current = generation == runtime.catalogGeneration ? discovered : []
        // Paged rows are preferred: they include every exact local copy of the title.
        return (current + items).filter { item in
            guard seen.insert(item.id).inserted else { return false }
            if let id = item.externalIDs.tmdb, !identities.insert("\(item.kind.rawValue):\(id)").inserted { return false }
            return query.isEmpty || item.title.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Text("Streaming availability by JustWatch via TMDB. Playback uses your connected libraries.")
                        .font(.hayCaption).foregroundStyle(HayReelColor.secondaryText)
                    if loading {
                        ProgressView("Checking more titles…").font(.hayCaption)
                    } else if unavailable {
                        Text("The next pages couldn’t be checked. Verified matches are still available.")
                            .font(.hayCaption).foregroundStyle(HayReelColor.secondaryText)
                    }
                    let matches = matchingItems
                    let matching = Array(matches.prefix(visibleCount))
                    if matching.isEmpty && !loading {
                        Text(paging?.next.isEmpty == false ? "No matches in the pages checked so far." : "No matching library titles found.")
                            .font(.hayCaption).foregroundStyle(HayReelColor.secondaryText)
                    }
                    grid("Movies", matching.filter { $0.kind == .movie })
                    grid("TV Shows", matching.filter { $0.kind == .series })
                    if matches.count > visibleCount {
                        Button("Show More Matches") { visibleCount += 60 }
                    }
                    if !loading && (unavailable || paging?.next.isEmpty == false) {
                        Button(unavailable ? "Retry" : "Check More Titles") { batch &+= 1 }
                    }
                    if paging?.limited == true {
                        Text("Some availability results exceed the metadata provider’s page limit. Coverage may be incomplete.")
                            .font(.hayCaption).foregroundStyle(HayReelColor.secondaryText)
                    }
                }
                .padding(HayReelMetrics.padding)
            }
            .background(HayReelColor.background)
            .searchable(text: $query, prompt: "Search this service")
            .navigationTitle(service.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .navigationDestination(item: $selected) { item in
                HayReelUnifiedDetail(item: item, runtime: runtime)
            }
            .task(id: Request(generation: runtime.catalogGeneration, batch: batch)) {
                await loadBatch(generation: runtime.catalogGeneration)
            }
            .onChange(of: query) { _, _ in visibleCount = 60 }
            // The mini player sits under this sheet.
            .onChange(of: playback.presentation) { _, presentation in
                if presentation == .mini { dismiss() }
            }
        }
    }

    private func loadBatch(generation key: Int) async {
        if generation != key {
            generation = key
            discovered = []
            paging = HomeServicePaging(region: region, service: service.id)
        }
        guard var cursor = paging, !cursor.next.isEmpty else { loading = false; return }
        loading = true
        unavailable = false
        let client = TMDBTrendingClient()
        do {
            let index = try await runtime.homeMetadataIndex()
            for _ in 0..<4 {
                guard !Task.isCancelled, runtime.catalogGeneration == key, let next = cursor.next.first else { break }
                let page = try await cache.browsePage(client: client, query: next)
                try Task.checkCancellation()
                guard runtime.catalogGeneration == key else { return }
                let matches = await Task.detached(priority: .utility) { index.serviceMatches(page.ids, kind: next.kind) }.value
                guard !Task.isCancelled, runtime.catalogGeneration == key else { return }
                var existing = Set(discovered.map(\.id))
                discovered += matches.filter { existing.insert($0.id).inserted }
                cursor.accept(page, for: next)
                paging = cursor
            }
        } catch {
            guard !Task.isCancelled, runtime.catalogGeneration == key else { return }
            unavailable = true
        }
        if !Task.isCancelled, runtime.catalogGeneration == key { loading = false }
    }

    @ViewBuilder private func grid(_ title: String, _ titles: [UnifiedLibraryItem]) -> some View {
        if !titles.isEmpty {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: HayReelPosterGrid.columns(accessibilitySize: dynamicTypeSize.isAccessibilitySize),
                      spacing: HayReelPosterGrid.rowSpacing) {
                ForEach(titles) { item in
                    Button { selected = item } label: { UnifiedPosterCard(item: item, runtime: runtime) }
                        .buttonStyle(.plain)
                }
            }
        }
    }
}
