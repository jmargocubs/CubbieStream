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
            SiloFeedSectionHeader(title: title, icon: nil)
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
            Text(service.name).font(.siloCaption).multilineTextAlignment(.center)
        }
        .foregroundStyle(SiloColor.onSurface)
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

struct HomeServiceLibrary {
    let service: HomeStreamingService
    var items: [UnifiedLibraryItem] = []
}

struct HomeServiceBrowse: View {
    let service: HomeStreamingService
    let items: [UnifiedLibraryItem]
    let runtime: UnifiedLibraryRuntime
    let isLoading: Bool
    let partial: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var selected: UnifiedLibraryItem?
    @State private var query = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Text("Streaming availability by JustWatch via TMDB. Playback uses your connected libraries.")
                        .font(.siloCaption).foregroundStyle(SiloColor.secondaryText)
                    if isLoading {
                        ProgressView("Checking more titles…").font(.siloCaption)
                    } else if partial {
                        Text("Some titles couldn’t be checked. Only verified matches are shown.")
                            .font(.siloCaption).foregroundStyle(SiloColor.secondaryText)
                    }
                    let matching = items.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
                    if matching.isEmpty {
                        ContentUnavailableView.search(text: query)
                    }
                    grid("Movies", matching.filter { $0.kind == .movie })
                    grid("TV Shows", matching.filter { $0.kind == .series })
                }
                .padding(SiloMetrics.padding)
            }
            .background(SiloColor.background)
            .searchable(text: $query, prompt: "Search this service")
            .navigationTitle(service.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(item: $selected) { item in UnifiedMediaDetailView(item: item, runtime: runtime) }
        }
    }

    @ViewBuilder private func grid(_ title: String, _ titles: [UnifiedLibraryItem]) -> some View {
        if !titles.isEmpty {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: SiloPosterGrid.columns(accessibilitySize: dynamicTypeSize.isAccessibilitySize),
                      spacing: SiloPosterGrid.rowSpacing) {
                ForEach(titles) { item in
                    Button { selected = item } label: { UnifiedPosterCard(item: item, runtime: runtime) }
                        .buttonStyle(.plain)
                }
            }
        }
    }
}
