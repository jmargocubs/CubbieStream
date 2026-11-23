import SwiftUI

/// IPTV-only wrapper for the shared page-oriented browse screen. The root chooses whether the
/// Movies/TV tab uses this wrapper or its active media-server source; this view owns no tab state.
struct IPTVVODBrowseView: View {
    let service: IPTVService
    let kind: IPTVVODKind
    @State private var browse: IPTVVODBrowsing
    @State private var selectedProviderID: UUID?
    @State private var searchText = ""

    init(service: IPTVService, kind: IPTVVODKind, providerID: UUID? = nil) {
        self.service = service
        self.kind = kind
        _browse = State(initialValue: IPTVVODBrowsing(service: service))
        _selectedProviderID = State(initialValue: providerID)
    }

    private var xtreamProviders: [IPTVProvider] { service.providers.filter { $0.kind == .xtream } }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Menu {
                    ForEach(xtreamProviders) { provider in
                        Button(provider.name) { selectedProviderID = provider.id }
                    }
                } label: {
                    Label(xtreamProviders.first(where: { $0.id == selectedProviderID })?.name ?? "Choose IPTV provider",
                          systemImage: "server.rack")
                }
                Spacer()
                Button { Task { await browse.refresh() } } label: {
                    Label("Refresh catalog", systemImage: "arrow.clockwise")
                }
                .disabled(selectedProviderID == nil || browse.isLoading)
            }
            .font(.subheadline)
            .padding(.horizontal, 18).padding(.vertical, 10)

            if let statusMessage {
                HStack {
                    Text(statusMessage).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if case .failed = browse.catalogState {
                        Button("Retry") { Task { await browse.refresh() } }.font(.caption.weight(.semibold))
                    }
                }
                .padding(.horizontal, 18).padding(.bottom, 6)
            }
            if let selectedProviderID, browse.providerID == selectedProviderID {
                LibraryBrowseScreen(title: kind == .movie ? "Movies" : "TV Shows", kind: kind.mediaKind,
                                    source: browse) { item, _ in
                    NavigationLink {
                        IPTVVODDetailView(item: item, browse: browse)
                    } label: {
                        IPTVVODPosterCard(item: item)
                    }
                    .buttonStyle(.plain)
                }
            } else {
                ContentUnavailableView("Choose an IPTV provider", systemImage: "play.rectangle",
                                       description: Text("Add or select an Xtream account to browse its catalog."))
            }
        }
        .background(KyroTheme.background)
        .searchable(text: $searchText, prompt: "Search titles")
        .task(id: "\(selectedProviderID?.uuidString ?? "none")|\(kind.rawValue)|\(searchText)") {
            if selectedProviderID == nil { selectedProviderID = xtreamProviders.first?.id }
            guard let selectedProviderID else { return }
            let category = browse.providerID == selectedProviderID ? browse.categoryID : nil
            await browse.select(providerID: selectedProviderID, kind: kind,
                                categoryID: category, query: searchText)
        }
    }

    private var statusMessage: String? {
        switch browse.catalogState {
        case .notImported: "Catalog not imported yet. Use Refresh to try again."
        case .importing: "Importing catalog… Saved titles remain available."
        case .ready: nil
        case .partial(let message): message + " Refresh to retry."
        case .failed(let message): "Refresh failed: " + message
        }
    }
}

private struct IPTVVODPosterCard: View {
    let item: MediaItem
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            AsyncImage(url: item.imageURL) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Rectangle().fill(KyroTheme.surface)
                    .overlay(Image(systemName: item.kind.icon).foregroundStyle(.secondary))
            }
            .aspectRatio(2 / 3, contentMode: .fit)
            .clipped().clipShape(RoundedRectangle(cornerRadius: 9))
            Text(item.title).font(.caption.weight(.semibold)).lineLimit(2).foregroundStyle(.primary)
            if let year = item.year { Text(String(year)).font(.caption2).foregroundStyle(.secondary) }
        }
    }
}

/// A small IPTV-specific detail route. All playable items resolve through IPTVService's
/// PlaybackSource and the existing coordinator; series never start a second playback engine.
struct IPTVVODDetailView: View {
    let item: MediaItem
    let browse: IPTVVODBrowsing
    @Environment(PlaybackCoordinator.self) private var playback
    @State private var isPreparingPlayback = false
    @State private var playbackError: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(browse.detail?.title ?? item.title).font(.largeTitle.bold())
                if let imageURL = (browse.detail ?? item).imageURL {
                    AsyncImage(url: imageURL) { image in image.resizable().scaledToFit() }
                    placeholder: { ProgressView() }
                    .frame(maxHeight: 320)
                }
                if let overview = (browse.detail ?? item).overview { Text(overview) }
                if let error = browse.detailError { Text(error).foregroundStyle(.red) }
                if let error = playbackError { Text(error).foregroundStyle(.red) }
                if item.kind == .movie {
                    Button(isPreparingPlayback ? "Preparing…" : "Play") {
                        Task { await play(browse.detail ?? item) }
                    }
                    .buttonStyle(.borderedProminent).disabled(isPreparingPlayback)
                } else {
                    if browse.episodes.isEmpty && browse.detailError == nil { ProgressView("Loading episodes…") }
                    ForEach(browse.episodes) { episode in
                        Button { Task { await play(episode) } } label: {
                            VStack(alignment: .leading) {
                                Text(episode.title)
                                Text("Season \(episode.seasonNumber ?? 1) · Episode \(episode.episodeNumber ?? 0)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .disabled(isPreparingPlayback)
                    }
                }
            }
            .padding(20)
        }
        .background(KyroTheme.background)
        .task(id: item.id) { await browse.openDetail(item) }
    }

    private func play(_ playable: MediaItem) async {
        if playback.isCurrent(itemID: playable.id) { playback.expand(); return }
        isPreparingPlayback = true; playbackError = nil
        defer { isPreparingPlayback = false }
        do {
            let source = try await browse.playbackSource(for: playable)
            guard !Task.isCancelled else { return }
            playback.start(source: source, itemID: playable.id, title: playable.title, item: playable)
        } catch { playbackError = error.localizedDescription }
    }
}
