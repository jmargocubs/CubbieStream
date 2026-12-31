import SwiftUI

// HayReel Movies / TV Shows catalog source page: pick server or IPTV VOD, Recommended /
// Library / Collections tabs. Catalogs stay separate; switching never merges identifiers.

/// Movies / TV Shows tab over whichever catalog the viewer picked.
struct MediaCatalogSourceView: View {
    let title: String
    let kind: MediaKind
    let model: AppViewModel
    @Bindable var iptv: IPTVService

    @State private var selection: CatalogSource?
    @State private var showsPicker = false
    @State private var selectedTab: HayReelLibraryTab = .recommended
    @State private var playError: String?
    @State private var pendingDetail: MediaItem?
    @AppStorage private var rememberedTab: String
    @Environment(PlaybackCoordinator.self) private var playback

    init(title: String, kind: MediaKind, model: AppViewModel, iptv: IPTVService) {
        self.title = title; self.kind = kind; self.model = model; self.iptv = iptv
        _rememberedTab = AppStorage(wrappedValue: HayReelLibraryTab.recommended.rawValue,
                                    "kyrox.silo.libraryTab.\(kind.rawValue)")
    }

    private var service: LibraryService { model.libraryService }
    private var vodProviders: [IPTVProvider] { iptv.providers.filter { $0.kind == .xtream } }

    private var sources: [CatalogSource] {
        var result: [CatalogSource] = []
        if service.isAuthenticated { result.append(.server) }
        result += vodProviders.map { .iptv($0.id) }
        return result
    }

    private var selectedProvider: IPTVProvider? {
        guard case .iptv(let id) = selection else { return nil }
        return vodProviders.first { $0.id == id }
    }

    private var tabs: [HayReelLibraryTab] {
        guard selection == .server else { return [.library] }
        return HayReelLibraryTab.available(supportsRecommended: true,
                                           supportsCollections: kind == .movie && service.supportsCollections)
    }

    private var activeTab: HayReelLibraryTab {
        HayReelLibraryTab.resolved(HayReelLibraryTab(rawValue: rememberedTab), in: tabs)
    }

    private var tabBinding: Binding<HayReelLibraryTab> {
        Binding(get: { activeTab }, set: { rememberedTab = $0.rawValue })
    }

    var body: some View {
        Group {
            switch selection {
            case .some(.server) where service.isAuthenticated:
                serverContent.id("server-\(model.serviceGeneration)-\(kind.rawValue)")
            case .some(.iptv(let providerID)) where vodProviders.contains(where: { $0.id == providerID }):
                IPTVVODBrowseView(service: iptv, kind: kind == .movie ? .movie : .series,
                                  providerID: providerID, pageControls: AnyView(pageControls))
                    .id("\(kind.rawValue)-\(providerID.uuidString)")
            default:
                noSourceContent
            }
        }
        .background(HayReelColor.background)
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showsPicker) {
            HayReelSourcePickerSheet(options: sourceOptions, selectedID: selection?.id) { option in
                selection = sources.first { $0.id == option.id }
            }
        }
        .alert("Couldn’t start playback", isPresented: Binding(get: { playError != nil },
                                                             set: { if !$0 { playError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(playError ?? "") }
        .navigationDestination(for: HomeSelection.self) { selected in
            switch selected {
            case .library(let item): MediaDetailView(item: item, service: service)
            case .confirmedSeries(let item, let scope):
                MediaDetailView(item: item, service: service, requiredSessionScope: scope)
            case .trending(let title):
                TrendingRouteDestination(title: title, service: service, path: .constant([]))
            case .ranking:
                EmptyView()
            }
        }
        .navigationDestination(item: $pendingDetail) { item in
            MediaDetailView(item: item, service: service)
        }
        .task(id: sourceSignature) {
            if let selection, sources.contains(selection) { return }
            if service.isAuthenticated {
                selection = .server
            } else if let preferred = vodProviders.first(where: { $0.id == iptv.selectedProviderID }) ?? vodProviders.first {
                selection = .iptv(preferred.id)
            } else {
                selection = nil
            }
        }
        .onChange(of: model.serviceGeneration) { _, _ in
            if service.isAuthenticated { selection = .server }
        }
    }

    private var sourceSignature: String {
        let ids = vodProviders.map { $0.id.uuidString }.joined(separator: ",")
        return "\(service.isAuthenticated)|\(model.serviceGeneration)|\(ids)"
    }

    private var selectorLabel: (title: String, caption: String) {
        if let selectedProvider {
            return HayReelLibrarySelectorLabel.label(sourceName: selectedProvider.name, kind: kind, isIPTV: true)
        }
        return HayReelLibrarySelectorLabel.label(sourceName: model.activeConnection?.displayName ?? title,
                                                 kind: kind, isIPTV: false)
    }

    private var pageControls: some View {
        let label = selectorLabel
        return HayReelLibraryPageControls(title: label.title, caption: label.caption, canSwitch: sources.count > 1,
                                          onSwitch: { showsPicker = true }, selectedTab: tabBinding, tabs: tabs) {
            Button { model.selectedTab = .discover } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(HayReelColor.onSurface)
                    .frame(width: HayReelMetrics.topBarIconHitSize, height: HayReelMetrics.topBarIconHitSize)
                    .background(Circle().fill(HayReelColor.chromeRestingFill))
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Search")
        }
    }

    private var sourceOptions: [HayReelSourceOption] {
        sources.map { source in
            switch source {
            case .server:
                HayReelSourceOption(id: source.id, title: model.activeConnection?.displayName ?? "Media server",
                                    caption: "Media server · \(title)", icon: "server.rack")
            case .iptv(let id):
                HayReelSourceOption(id: source.id, title: vodProviders.first { $0.id == id }?.name ?? "IPTV provider",
                                    caption: "IPTV VOD · \(title)", icon: "play.rectangle")
            }
        }
    }

    @ViewBuilder private var serverContent: some View {
        switch activeTab {
        case .recommended:
            HayReelRecommendedView(kind: kind, service: service, pageControls: AnyView(pageControls),
                                   onSelect: open, onPlay: { item in Task { await play(item) } })
        case .library:
            MediaGridView(title: title, kind: kind, service: service, pageControls: AnyView(pageControls))
        case .collections:
            HayReelCollectionsView(service: service, pageControls: AnyView(pageControls))
        }
    }

    private func open(_ item: MediaItem) {
        ArtworkPrefetch.warmHero(for: item, service: service)
        pendingDetail = item
    }

    @MainActor private func play(_ item: MediaItem) async {
        do { try await HayReelDirectPlayback.play(item, service: service, playback: playback) }
        catch { playError = error.localizedDescription }
    }

    @ViewBuilder private var noSourceContent: some View {
        VStack(spacing: 20) {
            HayReelEmptyStateView(icon: "rectangle.stack", title: "Choose a source",
                                  subtitle: "Connect a media server or add an Xtream IPTV provider to browse \(title.lowercased()).")
            Button("Connect a media server") { model.isPresentingSourcePicker = true }
                .buttonStyle(HayReelPrimaryButtonStyle()).frame(width: 260)
            Button("Set up IPTV") { model.selectedTab = .live }
                .buttonStyle(HayReelSecondaryButtonStyle()).frame(width: 260)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private enum CatalogSource: Hashable {
    case server
    case iptv(UUID)

    var id: String {
        switch self {
        case .server: "server"
        case .iptv(let id): "iptv:\(id.uuidString)"
        }
    }
}

/// Plays a movie or episode from a card play badge through the shared
/// `LibraryService.playbackSource` → `PlaybackCoordinator.start` path.
@MainActor
enum HayReelDirectPlayback {
    static func play(_ item: MediaItem, service: LibraryService, playback: PlaybackCoordinator) async throws {
        guard item.kind == .movie || item.kind == .episode else { return }
        if playback.isCurrent(itemID: item.id) { playback.expand(); return }
        let scope = service.artworkScope
        let source = try await playback.prepareSource(for: item) { try await service.playbackSource(for: item) }
        defer { playback.cancelSourcePreparation(itemID: item.id) }
        guard scope == service.artworkScope else { return }
        playback.start(source: source, itemID: item.id, title: item.title, item: item)
    }
}

typealias SiloDirectPlayback = HayReelDirectPlayback
