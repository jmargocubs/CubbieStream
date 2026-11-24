import SwiftUI
import UniformTypeIdentifiers

// Live TV screen (Kyro X Build 3, Worker C).
// Live TV Home, EPG grid with program detail, a searchable category picker, favorites,
// debounced channel search, a browse shelf for favorites/recents/categories, and the importing /
// loading / failed / empty states around them. The grid layout and browsing rules are adapted from the
// Kyro-original Live TV donor jmargocubs/Kyro @ ae62d49f (see IPTVGuideViews.swift and
// Domain/IPTVGuide*.swift for provenance). IPTVService stays the only catalog and guide owner, and
// playback still goes through PlaybackCoordinator.startLive via IPTVChannelDetailView.

enum IPTVPalette {
    static var background: Color { KyroTheme.background }
    static var surface: Color { KyroTheme.surface }
    static var accent: Color { KyroTheme.accent }
    static var highlight: Color { KyroTheme.highlight }
    static var textPrimary: Color { KyroTheme.textPrimary }
    static var textSecondary: Color { KyroTheme.textSecondary }
    static var burgundy: Color { KyroTheme.burgundy }
}

/// Where a pushed channel's previous/next list comes from. Resolved lazily so the route stays
/// small and hashable even for a 40,000-channel guide.
private struct IPTVChannelRoute: Hashable, Identifiable {
    enum Source: Hashable { case guide, favorites, recents, search, category(String) }
    let channel: IPTVChannel
    let source: Source
    var id: String { channel.id }
}

struct LiveTVView: View {
    @Bindable var service: IPTVService
    @Binding var mode: LiveTVMode
    let onDockVisibility: (Bool) -> Void
    let onScrollRange: (TabDockScrollRange) -> Void
    @Environment(PlaybackCoordinator.self) private var playback
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var model = IPTVGuideModel()
    @State private var tracker = IPTVGuideScrollTracker()
    @State private var guideMode = LiveTVGuideMode.initial
    @State private var guideListAnchor = 0
    @State private var guideGridAnchor = 0
    @State private var guideListPosition = ScrollPosition()
    @State private var homePosition = ScrollPosition()
    @State private var channelListPosition = ScrollPosition()
    @State private var favoritesPosition = ScrollPosition()
    @State private var allFavorites: [IPTVChannel] = []
    @State private var allFavoriteIDs: Set<String> = []
    @State private var searchText = ""
    @State private var searchRows: [IPTVChannelSearchResult] = []
    @State private var programRows: [LiveTVProgramMatch] = []
    @State private var searching = false
    @State private var searchedKey: SearchKey?
    @State private var route: IPTVChannelRoute?
    @State private var showProviders = false
    @State private var showAddProvider = false
    @State private var showCategories = false
    @State private var pickerState = IPTVGuideCategoryPickerState()
    @State private var pickerPosition = IPTVGuideCategoryPickerID.allCategories
    @State private var frequentCategories: [String] = []

    var body: some View {
        VStack(spacing: 0) {
            header
            if let progress = service.importProgress {
                IPTVSetupProgressView(progress: progress, compact: progress.canExplore
                                      && (mode == .home ? homeContentState == .ready : contentState == .ready)) {
                    service.dismissImportProgress()
                }
            }
            content
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !nativeDock { LiveTVClassicDock(selection: $mode).padding(.horizontal, 12) }
        }
        .kyroBottomClearance(base: 4)
        .background(IPTVPalette.background)
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $route) { route in
            IPTVChannelDetailView(service: service, channel: route.channel, channelList: list(for: route.source))
        }
        .sheet(isPresented: $showProviders) {
            IPTVProviderManagerView(service: service) { model.forget(providerID: $0) }
        }
        .sheet(isPresented: $showAddProvider) { AddIPTVProviderView(service: service) }
        .sheet(isPresented: $showCategories) {
            IPTVGuideCategoryPicker(categories: model.catalog.categories, frequent: frequentCategories,
                                    selected: model.category, initialPosition: pickerPosition) { choice in
                model.category = choice
                if let providerID = service.selectedProviderID {
                    pickerState.remember(choice.map(IPTVGuideCategoryPickerID.category) ?? .allCategories,
                                         providerID: providerID, categories: model.catalog.categoryNames)
                }
                if mode == .home { mode = .channels }
            }
        }
        .task(id: IPTVGuideModel.catalogKey(for: service)) {
            await model.rebuildCatalog(service: service, restoresSearch: false)
        }
        // A missing, expired or never-loaded guide is fetched once per session without the viewer asking.
        .task(id: guideEnsureKey) {
            if let id = service.selectedProviderID { service.ensureGuide(providerID: id) }
        }
        .task(id: model.rowsKey) { await model.updateRows(service: service) }
        .task(id: favoriteKey) {
            guard mode == .favorites else { return }
            let rows = await service.liveFavoritesAcrossProviders()
            if !Task.isCancelled {
                allFavorites = rows
                allFavoriteIDs = Set(rows.map(\.id))
            }
        }
        .onAppear {
            onDockVisibility(true)
            model.refreshPersonalLists(service: service)
        }
        .onChange(of: route) { _, destination in
            if destination == nil {
                model.refreshPersonalLists(service: service)
                personalRevision &+= 1
            }
        }
        .onChange(of: service.selectedProviderID) { old, _ in
            // The old provider's catalog is still built here, so its context is saved against it.
            model.saveContext(providerID: old, leadingTime: tracker.leadingTime)
            // List offsets are not meaningful in a different provider's catalog.
            homePosition = ScrollPosition()
            channelListPosition = ScrollPosition()
            guideListPosition = ScrollPosition()
            guideListAnchor = 0
            guideGridAnchor = 0
            tracker.offset = .zero
            tracker.listOffset = 0
            tracker.restoredLeadingTime = nil
            tracker.timeline = nil
        }
        .onChange(of: mode) { previous, next in
            if previous == .guide, guideMode == .grid { guideGridAnchor = currentGridRow }
            if next == .guide, guideMode == .grid { onScrollRange(.short) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { saveContext() }
        }
        .onDisappear { onDockVisibility(false); saveContext() }
    }

    // MARK: State

    private var catalogMatchesProvider: Bool { model.catalog.providerID == service.selectedProviderID }
    private var nativeDock: Bool { TabDockAvailability.isSupported(sizeClass) }
    private var favoriteKey: String { "\(mode)|\(model.catalogRevision)|\(model.favoritesRevision)|\(personalRevision)" }
    @State private var personalRevision = 0

    private var contentState: IPTVGuideContentState {
        let channelCount = catalogMatchesProvider ? model.catalog.channels.count : 0
        let building = model.isBuildingCatalog || (!catalogMatchesProvider && !service.channels.isEmpty)
        // A pending search shows the grid with its spinner instead of flashing "no channels found".
        let visible = model.isSearching ? max(1, model.rows.count) : model.rows.count
        return IPTVGuideContentState.resolve(
            hasProviders: !service.providers.isEmpty, isLoading: service.isLoading || building,
            errorMessage: service.errorMessage, channelCount: channelCount, visibleCount: visible)
    }

    private var homeContentState: IPTVHomeContentState {
        let channelCount = catalogMatchesProvider ? model.catalog.channels.count : 0
        let building = model.isBuildingCatalog || (!catalogMatchesProvider && !service.channels.isEmpty)
        return IPTVHomeContentState.resolve(hasProviders: !service.providers.isEmpty,
                                            isLoading: service.isLoading || building,
                                            errorMessage: service.errorMessage,
                                            channelCount: channelCount)
    }

    private var selectedProvider: IPTVProvider? {
        service.providers.first { $0.id == service.selectedProviderID }
    }

    private var guideStage: IPTVStageState? {
        guard let progress = service.importProgress, progress.providerID == service.selectedProviderID else { return nil }
        return progress.guide
    }

    private var isGuideLoading: Bool {
        guideStage == .loading || service.guideStatus(for: service.selectedProviderID)?.state == .importing
    }

    /// Changes when the selected provider or its channel availability changes: the moments the guide
    /// may need loading (first launch with a cached catalog, switching providers).
    private var guideEnsureKey: String {
        "\(service.selectedProviderID?.uuidString ?? "none"):\(service.channels.isEmpty)"
    }

    private func list(for source: IPTVChannelRoute.Source) -> [IPTVChannel] {
        switch source {
        case .guide: model.rows
        case .favorites: mode == .favorites ? allFavorites : model.favoriteChannels
        case .recents: model.recentChannels
        case .search: searchNavigationRows
        case .category(let category): model.catalog.rows(category: category, favoritesOnly: false, favoriteIDs: [])
        }
    }

    private func open(_ channel: IPTVChannel, from source: IPTVChannelRoute.Source = .guide) {
        model.didOpen(channel)
        saveContext()
        route = IPTVChannelRoute(channel: channel, source: source)
    }

    private func saveContext() {
        model.saveContext(providerID: service.selectedProviderID, leadingTime: tracker.leadingTime)
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        if mode == .home { home }
        else if mode == .favorites { favoritesPage }
        else if mode == .search { searchPage }
        else { switch contentState {
        case .setup:
            ScrollView { emptyProviderState.padding(.top, 8) }.scrollIndicators(.hidden)
        case .loading:
            loadingState
        case .failed(let message):
            failedState(message)
        case .noChannels:
            noChannelsState
        case .noMatches:
            VStack(spacing: 0) {
                controls
                noMatchesState
            }
        case .ready:
            VStack(spacing: 0) {
                controls
                banner
                if mode == .guide && guideMode == .grid {
                    IPTVGuideView(service: service, model: model, tracker: tracker,
                                  playingChannelID: playback.currentLiveChannel?.id,
                                  isGuideLoading: isGuideLoading, initialRow: guideGridAnchor) { open($0) }
                        .id(service.selectedProviderID)
                } else if mode == .guide {
                    guideList
                } else {
                    channelList
                }
            }
        }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("LIVE TV").font(.caption.bold()).tracking(3).foregroundStyle(IPTVPalette.highlight)
                if let provider = selectedProvider {
                    Text("\(provider.name) · \(provider.channelCount.formatted()) channels")
                        .font(.subheadline).foregroundStyle(IPTVPalette.textSecondary).lineLimit(1)
                } else {
                    Text("What’s on now").font(.title3.bold())
                }
            }
            Spacer(minLength: 8)
            if service.providers.count > 1 { providerMenu }
            NavigationLink {
                SportsHubView(service: service)
                    .navigationTitle("Sports")
                    .toolbarTitleDisplayMode(.inline)
            } label: {
                Image(systemName: "sportscourt")
                    .font(.headline).frame(width: 44, height: 44)
                    .background(IPTVPalette.surface, in: Circle())
            }
            .accessibilityLabel("Sports Hub")
            Button { showProviders = true } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.headline).frame(width: 44, height: 44)
                    .background(IPTVPalette.surface, in: Circle())
            }
            .accessibilityLabel("Manage IPTV providers")
        }
        .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 8)
    }

    private var providerMenu: some View {
        Menu {
            ForEach(service.providers) { provider in
                Button {
                    service.selectProvider(id: provider.id)
                } label: {
                    if provider.id == service.selectedProviderID {
                        Label(provider.name, systemImage: "checkmark")
                    } else { Text(provider.name) }
                }
            }
        } label: {
            Image(systemName: "rectangle.2.swap")
                .font(.headline).frame(width: 44, height: 44)
                .background(IPTVPalette.surface, in: Circle())
        }
        .accessibilityLabel("Switch provider")
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                chip(model.category ?? "All Categories", symbol: "rectangle.stack",
                     isActive: model.category != nil, identifier: "iptv.guide.category") { openCategories() }
                chip("Favorites", symbol: model.favoritesOnly ? "star.fill" : "star",
                     isActive: model.favoritesOnly, identifier: "iptv.guide.favorites") { model.favoritesOnly.toggle() }
                Spacer(minLength: 0)
            }
            if mode == .guide {
                Picker("Guide layout", selection: Binding(get: { guideMode }, set: selectGuideMode)) {
                    ForEach(LiveTVGuideMode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("iptv.guide.layout")
            }
        }
        .padding(.horizontal, 20).padding(.bottom, 8)
    }

    private func selectGuideMode(_ next: LiveTVGuideMode) {
        guard next != guideMode else { return }
        onScrollRange(.short)
        if next == .grid {
            guideGridAnchor = LiveTVGuideRowAnchor.index(at: tracker.listOffset, rowHeight: LiveTVGuideRowAnchor.listHeight,
                                                       count: model.rows.count)
        } else {
            guideListAnchor = currentGridRow
            guideListPosition.scrollTo(y: CGFloat(guideListAnchor) * LiveTVGuideRowAnchor.listHeight)
        }
        guideMode = next
    }

    private var currentGridRow: Int {
        LiveTVGuideRowAnchor.index(at: max(0, tracker.offset.y - IPTVGuideMetrics.regular.headerHeight),
                                   rowHeight: IPTVGuideMetrics.regular.rowHeight, count: model.rows.count)
    }

    private func chip(_ title: String, symbol: String, isActive: Bool, identifier: String,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(.caption.weight(.semibold)).lineLimit(1)
                .padding(.horizontal, 12).frame(height: 36)
                .foregroundStyle(isActive ? IPTVPalette.textPrimary : IPTVPalette.textSecondary)
                .background(isActive ? IPTVPalette.accent : IPTVPalette.surface, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private func openCategories() {
        guard let providerID = service.selectedProviderID else { return }
        pickerPosition = pickerState.target(providerID: providerID, selectedCategory: model.category,
                                            categories: model.catalog.categoryNames)
        frequentCategories = IPTVGuideCategoryPickerModel.frequentCategories(
            categories: model.catalog.categories, channels: model.catalog.channels, favoriteIDs: model.favoriteIDs)
        showCategories = true
    }

    // MARK: Banner

    private var guideNotice: IPTVGuideNotice? {
        let truncated = selectedProvider?.catalogTruncated == true
            ? "Channel limit reached: only the first \(IPTVCatalogLimits.maximumChannels.formatted()) channels were imported."
            : nil
        let providerID = service.selectedProviderID
        return IPTVGuideNotice.resolve(
            errorMessage: service.errorMessage, catalogNotice: truncated,
            status: service.guideStatus(for: providerID), hasGuide: service.hasGuide(for: providerID),
            isGuideLoading: isGuideLoading)
    }

    @ViewBuilder private var banner: some View {
        if service.isLoading {
            progressRow("Refreshing…")
        } else if isGuideLoading {
            progressRow("Updating program guide…")
        } else if let notice = guideNotice {
            VStack(alignment: .leading, spacing: 6) {
                Label(notice.text, systemImage: notice.tone == .info ? "info.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(notice.tone == .info ? IPTVPalette.textSecondary : .orange)
                    .lineLimit(4).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("iptv.guide.notice")
                if notice.offersRetry || notice.offersRefresh {
                    HStack(spacing: 10) {
                        if notice.offersRetry {
                            Button("Retry") { retryGuide() }.accessibilityIdentifier("iptv.guide.retry")
                        }
                        if notice.offersRefresh {
                            // A channel-refresh error offers one control: re-run the refresh.
                            Button(notice.isChannelError ? "Retry" : "Refresh") { refreshProvider() }
                                .accessibilityIdentifier("iptv.guide.refresh")
                        }
                    }
                    .font(.caption.weight(.bold)).buttonStyle(.bordered).controlSize(.small).tint(IPTVPalette.highlight)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20).padding(.bottom, 6)
        }
    }

    private func progressRow(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text).font(.caption).foregroundStyle(IPTVPalette.textSecondary)
            Spacer()
        }
        .padding(.horizontal, 20).padding(.bottom, 6)
    }

    /// Re-runs only the guide import. The service owns the work, so leaving this screen does not cancel it.
    private func retryGuide() {
        guard let id = service.selectedProviderID else { return }
        Task { await service.importGuide(providerID: id) }
    }

    /// Reloads channels and the guide. Favorites, categories and the guide's scroll position are keyed
    /// by channel and provider ids, which a refresh keeps.
    private func refreshProvider() {
        guard let id = service.selectedProviderID else { return }
        Task { try? await service.refresh(providerID: id) }
    }

    // MARK: States

    private var emptyProviderState: some View {
        VStack(spacing: 16) {
            Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.system(size: 46)).foregroundStyle(IPTVPalette.highlight)
            Text("Add an IPTV provider").font(.title2.bold())
            Text("Import an M3U playlist or connect an Xtream Codes provider to browse live channels.")
                .font(.subheadline).foregroundStyle(IPTVPalette.textSecondary).multilineTextAlignment(.center)
            Button("Add Provider") { showAddProvider = true }
                .buttonStyle(.borderedProminent).tint(IPTVPalette.accent).foregroundStyle(IPTVPalette.textPrimary)
        }
        .padding(28).frame(maxWidth: .infinity)
        .background(IPTVPalette.surface, in: RoundedRectangle(cornerRadius: 24))
        .padding(.horizontal, 20)
    }

    @ViewBuilder private var loadingState: some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.large)
            Text("Loading channels…").font(.headline)
            Text("Large providers can take a moment. You can leave this screen; the import continues.")
                .font(.caption).foregroundStyle(IPTVPalette.textSecondary).multilineTextAlignment(.center)
        }
        .padding(28).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func failedState(_ message: String) -> some View {
        stateCard(icon: "exclamationmark.triangle.fill", title: "Couldn’t load channels", message: message) {
            Button("Try Again") { refreshProvider() }
                .buttonStyle(.borderedProminent).tint(IPTVPalette.accent).foregroundStyle(IPTVPalette.textPrimary)
            Button("Manage Providers") { showProviders = true }
        }
    }

    private var noChannelsState: some View {
        stateCard(icon: "tv.slash", title: "No channels yet",
                  message: "This provider hasn’t returned any playable channels. Refresh it or check its settings.") {
            Button("Refresh") { refreshProvider() }
                .buttonStyle(.borderedProminent).tint(IPTVPalette.accent).foregroundStyle(IPTVPalette.textPrimary)
            Button("Manage Providers") { showProviders = true }
        }
    }

    private var noMatchesState: some View {
        let query = model.trimmedQuery
        let title: String
        let message: String
        if !query.isEmpty {
            title = "No channels found"
            message = "Nothing matches “\(query)”. Try a channel or category name."
        } else if model.favoritesOnly {
            title = "No favorites here"
            message = "Star a channel from the guide to keep it handy."
        } else {
            title = "No channels in this category"
            message = "Choose another category or clear the filters."
        }
        return stateCard(icon: "magnifyingglass", title: title, message: message) {
            Button("Clear Filters") { model.clearFilters() }
                .buttonStyle(.borderedProminent).tint(IPTVPalette.accent).foregroundStyle(IPTVPalette.textPrimary)
        }
    }

    private func stateCard<Actions: View>(icon: String, title: String, message: String,
                                          @ViewBuilder actions: () -> Actions) -> some View {
        VStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 38)).foregroundStyle(IPTVPalette.highlight)
            Text(title).font(.title3.bold())
            Text(message).font(.subheadline).foregroundStyle(IPTVPalette.textSecondary)
                .multilineTextAlignment(.center)
            VStack(spacing: 10) { actions() }
        }
        .padding(28).frame(maxWidth: .infinity)
        .background(IPTVPalette.surface, in: RoundedRectangle(cornerRadius: 24))
        .padding(.horizontal, 20).padding(.top, 8)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    // MARK: Home

    /// Donor Home's rail structure, using only provider-scoped recent/favorite previews and real
    /// guide listings. The 40,000-channel catalog is never scanned by a Home body.
    private var home: some View {
        TimelineView(.everyMinute) { context in
            let sections = IPTVHomeSections.build(providerID: service.selectedProviderID,
                                                   recents: model.recentChannels,
                                                   favorites: model.favoriteChannels,
                                                   now: context.date) { service.programs(for: $0) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 26) {
                    if homeContentState == .ready {
                        quickAccess
                        if sections.continueWatching.isEmpty && sections.favorites.isEmpty {
                            homeWelcome
                        }
                        homeRail("Continue Watching", symbol: "play.circle.fill",
                                 cards: sections.continueWatching, source: .recents, now: context.date, landscape: true)
                        if !sections.upNext.isEmpty { homeUpNext(sections.upNext) }
                        homeRail("Favorites", symbol: "star.fill", cards: sections.favorites, source: .favorites, now: context.date)
                        homeRail("Recently Watched", symbol: "clock.fill",
                                 cards: sections.recentlyWatched, source: .recents, now: context.date)
                        ForEach(model.catalog.categories.prefix(4)) { category in
                            let channels = model.catalog.preview(category: category.name, limit: 8)
                            let cards = channels.map {
                                IPTVHomeCard(channel: $0, current: service.currentProgram(for: $0, at: context.date), next: nil)
                            }
                            homeRail(category.name, symbol: "rectangle.stack.fill", cards: cards,
                                     source: .category(category.name), now: context.date)
                        }
                        if !model.catalog.categories.isEmpty { homeCategories }
                    } else {
                        homeStatus
                    }
                }
                .padding(.vertical, 10).padding(.bottom, 32)
                .tabDockScrollContent(enabled: nativeDock)
            }
            .reportsTabDockScrollRange(nativeDock ? onScrollRange : nil)
            .scrollPosition($homePosition)
            .scrollIndicators(.hidden)
            .accessibilityIdentifier("iptv.home")
        }
    }

    @ViewBuilder private var homeStatus: some View {
        switch homeContentState {
        case .setup:
            emptyProviderState.accessibilityIdentifier("iptv.home.setup")
        case .loading:
            loadingState.accessibilityIdentifier("iptv.home.loading")
        case .failed(let message):
            failedState(message).accessibilityIdentifier("iptv.home.failed")
        case .noChannels:
            noChannelsState.accessibilityIdentifier("iptv.home.noChannels")
        case .ready:
            EmptyView()
        }
    }

    private var homeWelcome: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Your Live TV starts here").font(.title2.bold())
            Text("Explore channels, then your recently watched and favorite channels will appear here.")
                .font(.subheadline).foregroundStyle(IPTVPalette.textSecondary)
            Button("Browse All Channels") {
                model.clearFilters()
                mode = .channels
            }
            .buttonStyle(.borderedProminent).tint(IPTVPalette.accent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20).background(IPTVPalette.surface, in: RoundedRectangle(cornerRadius: 20))
        .padding(.horizontal, 20)
    }

    @ViewBuilder private func homeRail(_ title: String, symbol: String, cards: [IPTVHomeCard],
                                       source: IPTVChannelRoute.Source, now: Date, landscape: Bool = false) -> some View {
        if !cards.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Label(title, systemImage: symbol).font(.title2.bold()).padding(.horizontal, 20)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(cards) { card in
                            Button { open(card.channel, from: source) } label: {
                                homeCard(card, now: now, landscape: landscape)
                            }
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
        }
    }

    @ViewBuilder private func homeCard(_ card: IPTVHomeCard, now: Date, landscape: Bool) -> some View {
        if landscape {
            LiveTVContinueCard(channel: card.channel, program: card.current, now: now)
        } else {
        VStack(alignment: .leading, spacing: 8) {
            IPTVChannelArtwork(channel: card.channel).frame(width: 62, height: 46)
            Text(card.channel.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                .foregroundStyle(IPTVPalette.textPrimary)
            Text(card.current?.title ?? "Live TV")
                .font(.caption).foregroundStyle(IPTVPalette.textSecondary).lineLimit(1)
            if let current = card.current {
                SiloProgressBar(value: IPTVGuideProgramText.progress(current, at: now))
            }
        }
        .padding(14).frame(width: 190, alignment: .leading)
        .background(IPTVPalette.surface, in: RoundedRectangle(cornerRadius: 17))
        }
    }

    private func homeUpNext(_ items: [IPTVHomeUpNext]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Up Next", systemImage: "calendar.badge.clock")
                .font(.title2.bold()).padding(.horizontal, 20)
            Group {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(items) { item in
                            Button { open(item.channel, from: .favorites) } label: {
                                VStack(alignment: .leading, spacing: 7) {
                                    Text(item.program.startDate.formatted(date: .omitted, time: .shortened))
                                        .font(.caption.weight(.semibold)).foregroundStyle(IPTVPalette.highlight)
                                    Text(item.program.title).font(.subheadline.weight(.semibold))
                                        .foregroundStyle(IPTVPalette.textPrimary).lineLimit(2)
                                    Text(item.channel.name).font(.caption)
                                        .foregroundStyle(IPTVPalette.textSecondary).lineLimit(1)
                                }
                                .frame(width: 190, height: 90, alignment: .leading).padding(14)
                                .background(IPTVPalette.surface, in: RoundedRectangle(cornerRadius: 17))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
        }
    }

    private var homeCategories: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Live TV Categories").font(.title2.bold())
                Spacer()
                Button("View All") { mode = .channels; openCategories() }
                    .font(.caption.weight(.semibold)).foregroundStyle(IPTVPalette.highlight)
            }
            .padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(Array(model.catalog.categories.prefix(8))) { category in
                        Button {
                            model.clearFilters()
                            model.category = category.name
                            mode = .channels
                        } label: {
                            VStack(alignment: .leading, spacing: 7) {
                                Image(systemName: "rectangle.stack.fill")
                                    .font(.title3).foregroundStyle(IPTVPalette.highlight)
                                Text(category.name).font(.subheadline.weight(.semibold))
                                    .foregroundStyle(IPTVPalette.textPrimary).lineLimit(2)
                                Text("\(category.channelCount) channels")
                                    .font(.caption).foregroundStyle(IPTVPalette.textSecondary)
                            }
                            .frame(width: 132, height: 88, alignment: .leading).padding(14)
                            .background(IPTVPalette.surface, in: RoundedRectangle(cornerRadius: 17))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }

    /// Donor Home's Guide / All Channels / Favorite Channels routes, adapted to this screen's
    /// existing modes and filter model rather than introducing a second navigation stack.
    private var quickAccess: some View {
        HStack(spacing: 10) {
            quickDestination("Guide", symbol: "calendar.day.timeline.left") { mode = .guide }
            quickDestination("All Channels", symbol: "list.bullet") {
                model.clearFilters()
                mode = .channels
            }
            quickDestination("Favorites", symbol: "star.fill") {
                mode = .favorites
            }
        }
        .padding(.horizontal, 20)
    }

    private func quickDestination(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: symbol).font(.title3).foregroundStyle(IPTVPalette.highlight)
                Text(title).font(.caption.weight(.semibold)).multilineTextAlignment(.center)
                    .foregroundStyle(IPTVPalette.textPrimary).lineLimit(2)
            }
            .frame(maxWidth: .infinity).frame(height: 80)
            .background(IPTVPalette.surface, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("iptv.home.\(title.replacingOccurrences(of: " ", with: "").lowercased())")
    }

    /// A list representation of the same searched/filtered guide rows. The guide pager hands
    /// LazyVStack only a growing window, never all 40,000 channels at once.
    private var channelList: some View {
        browserList(model.visibleRows, from: .guide, position: $channelListPosition, paged: true)
            .accessibilityIdentifier("iptv.channels.list")
    }

    private var guideList: some View {
        IPTVGuideListView(service: service, model: model, tracker: tracker, position: $guideListPosition,
                          playingChannelID: playback.currentLiveChannel?.id,
                          nativeDock: nativeDock, onScrollRange: onScrollRange) { open($0) }
    }

    private var favoritesPage: some View {
        Group {
            if service.providers.isEmpty { emptyProviderState }
            else if allFavorites.isEmpty {
                ContentUnavailableView("No favorite channels", systemImage: "star",
                                       description: Text("Star a channel in Channels or the Guide."))
                    .frame(maxHeight: .infinity)
            } else {
                browserList(allFavorites[...], from: .favorites, position: $favoritesPosition)
            }
        }
    }

    private func browserList(_ channels: ArraySlice<IPTVChannel>, from source: IPTVChannelRoute.Source,
                             position: Binding<ScrollPosition>, paged: Bool = false) -> some View {
        TimelineView(.everyMinute) { context in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(channels) { channel in
                        browserRow(channel, from: source, now: context.date)
                            .onAppear { if paged { model.rowAppeared(channel) } }
                    }
                }
                .tabDockScrollContent(enabled: nativeDock)
            }
            .reportsTabDockScrollRange(nativeDock ? onScrollRange : nil)
            .scrollPosition(position)
            .scrollIndicators(.hidden)
        }
    }

    private func browserRow(_ channel: IPTVChannel, from source: IPTVChannelRoute.Source, now: Date,
                            matchedProgram: EPGProgram? = nil) -> some View {
        let current = service.currentProgram(for: channel, at: now)
        let favorite = source == .favorites ? allFavoriteIDs.contains(channel.id) : model.favoriteIDs.contains(channel.id)
        return HStack(spacing: 4) {
            Button { open(channel, from: source) } label: {
                HStack(spacing: 12) {
                    IPTVChannelArtwork(channel: channel).frame(width: 58, height: 42)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(channel.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(matchedProgram?.title ?? current?.title ?? channel.category)
                            .font(.caption).foregroundStyle(IPTVPalette.textSecondary).lineLimit(1)
                        if let matchedProgram, !matchedProgram.isCurrent(at: now) {
                            Text(matchedProgram.startDate.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption2).foregroundStyle(IPTVPalette.textSecondary)
                        } else if let current {
                            SiloProgressBar(value: IPTVGuideProgramText.progress(current, at: now)).frame(maxWidth: 140)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 68).contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button {
                model.toggleFavorite(channel, service: service)
                if favorite && source == .favorites {
                    allFavoriteIDs.remove(channel.id)
                    allFavorites.removeAll { $0.id == channel.id }
                }
                personalRevision &+= 1
            } label: {
                Image(systemName: favorite ? "star.fill" : "star")
                    .foregroundStyle(favorite ? IPTVPalette.highlight : IPTVPalette.textSecondary)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(favorite ? "Remove \(channel.name) from Favorites" : "Add \(channel.name) to Favorites")
        }
        .padding(.horizontal, 20)
        .overlay(alignment: .bottom) { Divider().padding(.leading, 90) }
    }

    private struct SearchKey: Hashable {
        let provider: UUID?
        let catalogRevision: Int
        let guideRevision: Int
        let query: String
    }
    private var searchKey: SearchKey {
        SearchKey(provider: service.selectedProviderID, catalogRevision: model.catalogRevision,
                  guideRevision: service.guideRevision, query: searchText.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    private var searchNavigationRows: [IPTVChannel] {
        var seen = Set<String>()
        return (searchRows.map(\.channel) + programRows.map(\.channel)).filter { seen.insert($0.id).inserted }
    }
    @FocusState private var searchFocused: Bool

    private var searchPage: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").foregroundStyle(IPTVPalette.highlight)
                TextField("Channels, categories or programs", text: $searchText)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(.search).focused($searchFocused)
                if !searchText.isEmpty {
                    Button { searchText = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 14).frame(minHeight: 44)
            .background(IPTVPalette.surface, in: RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal, 20)
            if service.providers.isEmpty { emptyProviderState }
            else if searchKey.query.isEmpty {
                ContentUnavailableView("Search Live TV", systemImage: "magnifyingglass",
                                       description: Text("Find channels, categories and upcoming programs from the selected provider."))
            } else if searching || searchedKey != searchKey {
                ProgressView("Searching…").frame(maxHeight: .infinity)
            } else if searchRows.isEmpty && programRows.isEmpty {
                ContentUnavailableView.search(text: searchKey.query)
            } else {
                TimelineView(.everyMinute) { context in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            if !searchRows.isEmpty {
                                Text("Channels").font(.headline).padding(.horizontal, 20).padding(.vertical, 8)
                                ForEach(searchRows) { row in browserRow(row.channel, from: .search, now: context.date) }
                            }
                            if !programRows.isEmpty {
                                Text("Programs").font(.headline).padding(.horizontal, 20).padding(.vertical, 8)
                                ForEach(programRows) { row in
                                    browserRow(row.channel, from: .search, now: context.date, matchedProgram: row.program)
                                }
                            }
                        }
                        .tabDockScrollContent(enabled: nativeDock)
                    }
                    .reportsTabDockScrollRange(nativeDock ? onScrollRange : nil)
                    .scrollDismissesKeyboard(.interactively)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .task(id: searchKey) { await search(searchKey) }
        .onAppear { searchFocused = searchText.isEmpty && !service.providers.isEmpty }
    }

    private func search(_ key: SearchKey) async {
        guard !key.query.isEmpty else {
            searchRows = []; programRows = []; searchedKey = key; searching = false
            return
        }
        searching = true
        do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
        async let names = service.searchChannels(query: key.query, limit: IPTVGuideModel.searchLimit)
        async let programs = service.searchLivePrograms(query: key.query, limit: 120)
        let results = await (names, programs)
        guard !Task.isCancelled, key == searchKey else { return }
        searchRows = results.0
        programRows = results.1
        searchedKey = key
        searching = false
    }
}

// MARK: - Import progress

private struct IPTVSetupProgressView: View {
    let progress: IPTVImportProgress
    /// Once channels are ready the card shrinks to a one-line summary so the guide keeps the screen.
    let compact: Bool
    let explore: () -> Void

    var body: some View {
        if compact { compactBody } else { fullBody }
    }

    private var compactBody: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Loading \(progress.providerName)").font(.caption.weight(.semibold))
                HStack(spacing: 10) {
                    miniStage("Movies", progress.movies)
                    miniStage("Series", progress.series)
                    miniStage("Guide", progress.guide)
                }
            }
            Spacer()
            Button("Dismiss", action: explore).font(.caption.weight(.bold))
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(IPTVPalette.surface, in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 20).padding(.bottom, 8)
    }

    private func miniStage(_ title: String, _ state: IPTVStageState) -> some View {
        HStack(spacing: 4) {
            switch state {
            case .waiting: Image(systemName: "clock").foregroundStyle(IPTVPalette.textSecondary)
            case .loading: ProgressView().controlSize(.mini)
            case .ready: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.orange)
            case .unavailable: Image(systemName: "minus.circle.fill").foregroundStyle(IPTVPalette.textSecondary)
            }
            Text(title).foregroundStyle(IPTVPalette.textSecondary)
        }
        .font(.caption2)
    }

    private var fullBody: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Connected to \(progress.providerName)").font(.headline)
                    Text(progress.canExplore ? "Your channels are ready while the rest continues loading." : "Preparing your IPTV library…")
                        .font(.caption).foregroundStyle(IPTVPalette.textSecondary)
                }
                Spacer()
                if progress.canExplore {
                    Button("Explore now", action: explore)
                        .font(.caption.weight(.bold))
                        .buttonStyle(.borderedProminent).tint(IPTVPalette.accent)
                        .foregroundStyle(IPTVPalette.textPrimary)
                }
            }
            stage("TV Channels", state: progress.channels, count: progress.channelCount, message: progress.channelsMessage)
            stage("Movies", state: progress.movies, count: progress.movieCount, message: progress.moviesMessage)
            stage("Series", state: progress.series, count: progress.seriesCount, message: progress.seriesMessage)
            stage("Program Guide", state: progress.guide, count: progress.guideCount, message: progress.guideMessage)
        }
        .padding(18)
        .background(IPTVPalette.surface, in: RoundedRectangle(cornerRadius: 20))
        .padding(.horizontal, 20).padding(.bottom, 8)
    }

    @ViewBuilder private func stage(_ title: String, state: IPTVStageState, count: Int?, message: String?) -> some View {
        HStack(spacing: 10) {
            Group {
                switch state {
                case .waiting: Image(systemName: "clock").foregroundStyle(IPTVPalette.textSecondary)
                case .loading: ProgressView().controlSize(.small)
                case .ready: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.orange)
                case .unavailable: Image(systemName: "minus.circle.fill").foregroundStyle(IPTVPalette.textSecondary)
                }
            }.frame(width: 20)
            Text(title).font(.subheadline.weight(.semibold))
            Spacer()
            if let count {
                Text("\(count)").font(.subheadline.monospacedDigit()).foregroundStyle(IPTVPalette.textSecondary)
            } else if state == .loading || state == .waiting {
                Text(state == .waiting ? "Waiting" : "Loading")
                    .font(.caption).foregroundStyle(IPTVPalette.textSecondary)
            } else if let message {
                Text(message).font(.caption).foregroundStyle(IPTVPalette.textSecondary).lineLimit(1)
            }
        }
    }
}

// MARK: - Browse cards

private struct IPTVChannelCard: View {
    let service: IPTVService
    let channel: IPTVChannel
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            IPTVChannelArtwork(channel: channel).frame(width: 150, height: 92)
            Text(channel.name).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text(service.currentProgram(for: channel)?.title ?? channel.category)
                .font(.caption).foregroundStyle(IPTVPalette.textSecondary).lineLimit(1)
        }.frame(width: 150, alignment: .leading)
    }
}


// MARK: - Channel playback

struct IPTVChannelDetailView: View {
    let service: IPTVService
    let channel: IPTVChannel
    let channelList: [IPTVChannel]
    @Environment(PlaybackCoordinator.self) private var playback
    @State private var now = Date.now
    @State private var controlsVisible = true
    @State private var controlsTask: Task<Void, Never>?
    /// `IPTVService` keeps favorites in UserDefaults, which SwiftUI cannot observe; this refreshes the star.
    @State private var favoriteRevision = 0

    private var activeChannel: IPTVChannel {
        playback.currentLiveChannel ?? channel
    }
    private var schedule: [EPGProgram] { service.programs(for: activeChannel) }
    private var current: EPGProgram? { schedule.first { $0.isCurrent(at: now) } }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                livePlayer
                channelHeader
                scheduleSection
            }
        }
        .background(IPTVPalette.background).scrollIndicators(.hidden)
        .navigationBarTitleDisplayMode(.inline)
        // Falls back to the panel's per-channel guide when the XMLTV export has nothing for this channel.
        .task(id: activeChannel.id) { await service.loadShortGuide(for: activeChannel) }
        .task(id: channel.id) {
            play(channel)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                now = .now
            }
        }
        .onDisappear {
            controlsTask?.cancel()
            if playback.presentation == .inline { playback.minimize() }
        }
    }

    private var livePlayer: some View {
        ZStack {
            Color.black
            if playback.isCurrent(itemID: activeChannel.id), let session = playback.session,
               playback.mountsVideo(.inline) {
                session.engine?.surface
            } else {
                IPTVChannelArtwork(channel: activeChannel).padding(70)
            }
            if let session = playback.session, playback.mountsVideo(.inline), session.showSpinner {
                ProgressView().tint(.white)
            }
            if let session = playback.session, playback.mountsVideo(.inline), session.showVideoRecovery {
                VStack(spacing: 10) {
                    Text("Video isn’t available. Audio is still playing.")
                        .font(.caption).multilineTextAlignment(.center)
                    Button("Retry") { Task { await session.retry() } }.buttonStyle(.borderedProminent)
                }.padding(20)
            }
            if let error = playback.session?.errorMessage {
                VStack(spacing: 12) {
                    Text(error).font(.caption).multilineTextAlignment(.center)
                    Button("Retry") { play(activeChannel) }.buttonStyle(.borderedProminent)
                }.padding(24)
            }
            if controlsVisible {
                VStack {
                    Spacer()
                    ZStack {
                        Button { playback.session?.togglePlayPause(); showControls() } label: {
                            Image(systemName: playback.session?.isPlaying == true ? "pause.fill" : "play.fill")
                                .font(.title2).frame(width: 54, height: 54).background(.white, in: Circle()).foregroundStyle(.black)
                        }
                        .accessibilityLabel(playback.session?.isPlaying == true ? "Pause" : "Play")

                        HStack {
                            if playback.liveChannels.count > 1 {
                                Button { playback.previousLiveChannel(); markActiveWatchedSoon(); showControls() } label: {
                                    Image(systemName: "backward.end.fill")
                                }.accessibilityLabel("Previous channel")
                                Button { playback.nextLiveChannel(); markActiveWatchedSoon(); showControls() } label: {
                                    Image(systemName: "forward.end.fill")
                                }.accessibilityLabel("Next channel")
                            }
                            Spacer()
                            Button { playback.expand() } label: {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                            }.accessibilityLabel("Open fullscreen")
                        }
                    }
                    .font(.headline)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.black.opacity(0.62))
                }
                .transition(.opacity)
            }
            Button { playback.close() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(IPTVPalette.textPrimary)
                    .frame(width: 40, height: 40)
                    .background(.black.opacity(0.62), in: Circle())
                    .overlay(Circle().stroke(IPTVPalette.textSecondary.opacity(0.18), lineWidth: 1))
            }
            .accessibilityLabel("Close player")
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(12)
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .contentShape(Rectangle())
        .onTapGesture { showControls() }
        .onChange(of: playback.session?.isPlaying) { _, _ in showControls() }
        .onAppear { showControls() }
    }

    private var channelHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 13) {
                IPTVChannelArtwork(channel: activeChannel).frame(width: 64, height: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(activeChannel.name).font(.title2.bold())
                    Text(activeChannel.category).font(.caption).foregroundStyle(IPTVPalette.textSecondary)
                }
                Spacer()
                let isFavorite = favoriteRevision >= 0 && service.isFavorite(activeChannel)
                Button {
                    service.toggleFavorite(activeChannel)
                    favoriteRevision += 1
                } label: {
                    Image(systemName: isFavorite ? "star.fill" : "star")
                        .font(.title3).foregroundStyle(isFavorite ? IPTVPalette.highlight : IPTVPalette.textPrimary)
                        .frame(width: 44, height: 44).background(IPTVPalette.surface, in: Circle())
                }
                .accessibilityLabel(isFavorite ? "Remove from favorites" : "Add to favorites")
            }
            HStack(spacing: 8) {
                Text("LIVE").font(.caption2.bold()).padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.red, in: Capsule())
                Text(current?.title ?? "Live programming").font(.headline).lineLimit(2)
            }
            if let current {
                ProgressView(value: progress(current)).tint(IPTVPalette.highlight)
                HStack {
                    Text(time(current.startDate))
                    Spacer()
                    Text(time(current.endDate))
                }.font(.caption2.monospacedDigit()).foregroundStyle(IPTVPalette.textSecondary)
                if let synopsis = current.synopsis {
                    Text(synopsis).font(.subheadline).foregroundStyle(IPTVPalette.textSecondary).lineLimit(4)
                }
            } else {
                Text("Program information is unavailable for this channel.")
                    .font(.subheadline).foregroundStyle(IPTVPalette.textSecondary)
            }
        }.padding(20)
    }

    /// Why the schedule is empty, from the provider's last guide import (sanitized, no URLs).
    private var emptyScheduleExplanation: String {
        let providerID = activeChannel.providerID
        if service.guideStatus(for: providerID)?.state == .importing { return "The program guide is updating." }
        if let status = service.guideStatus(for: providerID), status.state == .failed, let message = status.message {
            return message + " You can still watch this channel live."
        }
        if service.hasGuide(for: providerID) {
            return "The provider's guide has no listings for this channel. You can still watch it live."
        }
        return "The program guide has not loaded. You can still watch this channel live."
    }

    private var scheduleSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Schedule").font(.title2.bold())
                Spacer()
                Button { Task { await service.importGuide(providerID: activeChannel.providerID) } } label: {
                    Label("Refresh", systemImage: "arrow.clockwise").font(.caption.weight(.semibold))
                }
                .disabled(service.isLoading || service.guideStatus(for: activeChannel.providerID)?.state == .importing)
                .accessibilityIdentifier("iptv.schedule.refresh")
            }
            if schedule.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "calendar.badge.exclamationmark").font(.title)
                    Text("No guide data available").font(.headline)
                    Text(emptyScheduleExplanation)
                        .font(.caption).foregroundStyle(IPTVPalette.textSecondary).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity).padding(30)
                    .background(IPTVPalette.surface, in: RoundedRectangle(cornerRadius: 18))
            } else {
                scheduleGroup("Today", items: schedule.filter { Calendar.current.isDateInToday($0.startDate) })
                scheduleGroup("Upcoming", items: schedule.filter { !Calendar.current.isDateInToday($0.startDate) && $0.endDate > now })
            }
        }.padding(.horizontal, 20).padding(.bottom, 32)
    }

    @ViewBuilder private func scheduleGroup(_ title: String, items: [EPGProgram]) -> some View {
        if !items.isEmpty {
            Text(title.uppercased()).font(.caption.bold()).tracking(1.3).foregroundStyle(IPTVPalette.highlight)
                .padding(.top, 8)
            ForEach(items) { program in
                Button {
                    if program.isCurrent(at: now) { play(activeChannel) }
                } label: {
                    HStack(alignment: .top, spacing: 14) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(time(program.startDate)).font(.subheadline.monospacedDigit().weight(.semibold))
                            Text(time(program.endDate)).font(.caption.monospacedDigit()).foregroundStyle(IPTVPalette.textSecondary)
                        }.frame(width: 66, alignment: .leading)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(program.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                                if program.isCurrent(at: now) {
                                    Text("LIVE").font(.caption2.bold()).foregroundStyle(.red)
                                }
                            }
                            if let synopsis = program.synopsis {
                                Text(synopsis).font(.caption).foregroundStyle(IPTVPalette.textSecondary).lineLimit(2)
                            } else if program.startDate > now {
                                Text("Starts \(program.startDate.formatted(.relative(presentation: .named)))")
                                    .font(.caption).foregroundStyle(IPTVPalette.textSecondary)
                            }
                        }
                        Spacer(minLength: 0)
                        if program.isCurrent(at: now) {
                            Image(systemName: "play.circle.fill").foregroundStyle(IPTVPalette.highlight)
                        }
                    }.padding(13).background(IPTVPalette.surface, in: RoundedRectangle(cornerRadius: 15))
                }.buttonStyle(.plain)
            }
        }
    }

    private func play(_ value: IPTVChannel) {
        service.markWatched(value)
        playback.startLive(channel: value, channels: channelList, inline: true)
        showControls()
    }

    private func showControls() {
        controlsTask?.cancel()
        withAnimation(.easeOut(duration: 0.18)) { controlsVisible = true }
        controlsTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.22)) { controlsVisible = false }
        }
    }

    private func markActiveWatchedSoon() {
        Task { @MainActor in
            await Task.yield()
            if let channel = playback.currentLiveChannel { service.markWatched(channel) }
        }
    }

    private func progress(_ program: EPGProgram) -> Double {
        let length = program.endDate.timeIntervalSince(program.startDate)
        guard length > 0 else { return 0 }
        return min(1, max(0, now.timeIntervalSince(program.startDate) / length))
    }

    private func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}

private struct IPTVProviderManagerView: View {
    @Bindable var service: IPTVService
    /// Lets the guide drop a removed provider's saved browsing context.
    var onRemove: (UUID) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @State private var showAdd = false
    @State private var removal = IPTVProviderRemovalState()

    var body: some View {
        NavigationStack {
            List {
                if service.providers.isEmpty {
                    ContentUnavailableView("No IPTV Providers", systemImage: "antenna.radiowaves.left.and.right",
                                           description: Text("Add an M3U or Xtream Codes provider."))
                }
                ForEach(service.providers) { provider in
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            service.selectProvider(id: provider.id)
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(provider.name).font(.headline)
                                    Text("\(provider.kind.rawValue) · \(provider.channelCount) channels")
                                        .font(.caption).foregroundStyle(IPTVPalette.textSecondary)
                                    if provider.catalogTruncated == true {
                                        Text("Channel limit reached: only the first \(IPTVCatalogLimits.maximumChannels.formatted()) channels were imported.")
                                            .font(.caption2).foregroundStyle(.orange)
                                    }
                                }
                                Spacer()
                                if service.isLoading && provider.id == service.selectedProviderID { ProgressView() }
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.bold)).foregroundStyle(IPTVPalette.textSecondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .contentShape(Rectangle())
                        HStack {
                            Button("Use") { service.selectProvider(id: provider.id) }
                                .disabled(service.selectedProviderID == provider.id)
                                .buttonStyle(.borderless)
                            Button { Task { try? await service.refresh(providerID: provider.id) } } label: {
                                Label("Refresh", systemImage: "arrow.clockwise")
                            }
                            .buttonStyle(.borderless)
                            .tint(KyroTheme.highlight)
                            Button(role: .destructive) { removal.request(provider) } label: {
                                Label("Remove", systemImage: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                        .font(.caption.weight(.semibold))
                    }.padding(.vertical, 5)
                }
                if let error = service.errorMessage {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
            .navigationTitle("IPTV Providers")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { Button { showAdd = true } label: { Image(systemName: "plus") } }
            }
            .sheet(isPresented: $showAdd) { AddIPTVProviderView(service: service) }
            .confirmationDialog("Remove \(removal.provider?.name ?? "provider")?", isPresented: Binding(
                get: { removal.provider != nil },
                set: { if !$0 { removal.cancel() } }
            ), titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    if let id = removal.confirm() { service.removeProvider(id: id); onRemove(id) }
                }
                Button("Cancel", role: .cancel) { removal.cancel() }
            } message: {
                Text("This removes the saved provider and its downloaded IPTV data from this iPhone.")
            }
        }
    }
}

private struct AddIPTVProviderView: View {
    let service: IPTVService
    @Environment(\.dismiss) private var dismiss
    @State private var kind: IPTVProviderKind = .m3uURL
    @State private var name = ""
    @State private var sourceURL = ""
    @State private var epgURL = ""
    @State private var username = ""
    @State private var password = ""
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var showImporter = false

    var body: some View {
        NavigationStack {
            Form {
                Picker("Provider Type", selection: $kind) {
                    ForEach(IPTVProviderKind.allCases) { Text($0.rawValue).tag($0) }
                }
                Section("Provider") {
                    TextField("Name", text: $name)
                    if kind == .m3uURL {
                        TextField("M3U playlist URL", text: $sourceURL)
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        TextField("XMLTV guide URL (optional)", text: $epgURL)
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    } else if kind == .xtream {
                        TextField("Server URL", text: $sourceURL)
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        TextField("Username", text: $username).textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("Password", text: $password)
                    } else {
                        Button(isSaving ? "Importing…" : "Choose M3U File") { showImporter = true }
                            .disabled(isSaving)
                    }
                }
                if let errorMessage { Section { Text(errorMessage).foregroundStyle(.red) } }
            }
            .navigationTitle("Add Provider")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if kind != .m3uFile {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(isSaving ? "Adding…" : "Add") { Task { await saveRemote() } }
                            .disabled(isSaving || sourceURL.isEmpty || (kind == .xtream && (username.isEmpty || password.isEmpty)))
                    }
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.plainText, .data]) { result in
                Task { await importFile(result) }
            }
        }
    }

    @MainActor private func saveRemote() async {
        isSaving = true
        defer { isSaving = false }
        do {
            if kind == .m3uURL {
                try await service.addM3UURL(name: name, playlistURL: sourceURL, epgURL: epgURL)
            } else {
                try await service.addXtream(name: name, serverURL: sourceURL, username: username, password: password)
            }
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }

    @MainActor private func importFile(_ result: Result<URL, Error>) async {
        isSaving = true
        defer { isSaving = false }
        do {
            let url = try result.get()
            // The security scope stays open until the (off-main) parse finishes with the mapped data.
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= IPTVCatalogLimits.maximumPlaylistBytes else { throw IPTVError.sourceTooLarge }
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            try await service.addM3UFile(name: name.nonempty ?? url.deletingPathExtension().lastPathComponent, data: data)
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }
}

private extension String {
    var nonempty: String? {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}
