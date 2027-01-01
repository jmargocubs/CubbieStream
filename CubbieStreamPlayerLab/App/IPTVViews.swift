import SwiftUI
import UniformTypeIdentifiers

// HayReel Live TV shell. Catalog, guide data, and playback stay on IPTVService and PlaybackCoordinator.

/// Where a pushed channel's previous/next list comes from. Resolved when the watch screen opens
/// so the route stays hashable for a large guide.
private struct IPTVChannelRoute: Hashable, Identifiable {
    enum Source: Hashable { case home, guide, favorites, recents, search, category(String) }
    let channel: IPTVChannel
    let source: Source
    var id: String { channel.id }
}

struct LiveTVView: View {
    @Bindable var service: IPTVService
    @Environment(PlaybackCoordinator.self) private var playback
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var mode = LiveTVMode.home
    @State private var guideMode = LiveTVGuideMode.grid
    @State private var model = IPTVGuideModel()
    @State private var tracker = IPTVGuideScrollTracker()
    @State private var guideListAnchor = 0
    @State private var guideGridAnchor = 0
    @State private var guideListPosition = ScrollPosition()
    @State private var homePosition = ScrollPosition()
    @State private var channelListPosition = ScrollPosition()
    @State private var favoritesPosition = ScrollPosition()
    @State private var allFavorites: [IPTVChannel] = []
    @State private var allFavoriteIDs: Set<String> = []
    @State private var personalRevision = 0
    @State private var searchText = ""
    @State private var searchRows: [IPTVChannelSearchResult] = []
    @State private var programRows: [LiveTVProgramMatch] = []
    @State private var searching = false
    @State private var browserSearchActive = false
    @State private var liveSearchActive = false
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
            importCard
            home
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom, spacing: 0) { nowPlayingStrip }
        .kyroBottomClearance(base: 4)
        .background(IPTVPalette.background)
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(isPresented: Binding(
            get: { mode != .home },
            set: { if !$0 { mode = .home } }
        )) {
            pushedPage
        }
        .navigationDestination(item: $route) { item in
            IPTVChannelDetailView(service: service, channel: item.channel, channelList: list(for: item.source))
        }
        .sheet(isPresented: $showProviders) {
            IPTVProviderManagerView(service: service) { model.forget(providerID: $0) }
                .haySheetChrome()
        }
        .sheet(isPresented: $showAddProvider) {
            AddIPTVProviderView(service: service)
                .haySheetChrome()
        }
        .sheet(isPresented: $showCategories) {
            IPTVGuideCategoryPicker(
                categories: model.catalog.categories,
                frequent: frequentCategories,
                selected: model.category,
                initialPosition: pickerPosition
            ) { choice in
                model.category = choice
                if let providerID = service.selectedProviderID {
                    pickerState.remember(
                        choice.map(IPTVGuideCategoryPickerID.category) ?? .allCategories,
                        providerID: providerID,
                        categories: model.catalog.categoryNames)
                }
                if mode == .home { mode = .channels }
            }
            .haySheetChrome()
        }
        .task(id: IPTVGuideModel.catalogKey(for: service)) {
            await model.rebuildCatalog(service: service, restoresSearch: false)
        }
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
        .onAppear { model.refreshPersonalLists(service: service) }
        .onChange(of: route) { _, destination in
            if destination == nil {
                model.refreshPersonalLists(service: service)
                personalRevision &+= 1
            }
        }
        .onChange(of: service.selectedProviderID) { old, _ in
            model.saveContext(providerID: old, leadingTime: tracker.leadingTime)
            homePosition = ScrollPosition()
            channelListPosition = ScrollPosition()
            guideListPosition = ScrollPosition()
            favoritesPosition = ScrollPosition()
            guideListAnchor = 0
            guideGridAnchor = 0
            tracker.offset = .zero
            tracker.listOffset = 0
            tracker.restoredLeadingTime = nil
            tracker.timeline = nil
        }
        .onChange(of: mode) { previous, _ in
            if previous == .guide, guideMode == .grid { guideGridAnchor = currentGridRow }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { saveContext() }
        }
        .onDisappear { saveContext() }
        .environment(\.colorScheme, .dark)
    }

    // MARK: State

    private var catalogMatchesProvider: Bool { model.catalog.providerID == service.selectedProviderID }
    private var catalogChannelCount: Int { catalogMatchesProvider ? model.catalog.channels.count : 0 }
    private var catalogIsBuilding: Bool {
        model.isBuildingCatalog || (!catalogMatchesProvider && !service.channels.isEmpty)
    }
    private var favoriteKey: String {
        "\(mode)|\(model.catalogRevision)|\(model.favoritesRevision)|\(personalRevision)"
    }

    private var contentState: IPTVGuideContentState {
        let visible = model.isSearching ? max(1, model.rows.count) : model.rows.count
        return IPTVGuideContentState.resolve(
            hasProviders: !service.providers.isEmpty,
            isLoading: service.isLoading || catalogIsBuilding,
            errorMessage: service.errorMessage,
            channelCount: catalogChannelCount,
            visibleCount: visible)
    }

    private var homeContentState: IPTVHomeContentState {
        IPTVHomeContentState.resolve(
            hasProviders: !service.providers.isEmpty,
            isLoading: service.isLoading || catalogIsBuilding,
            errorMessage: service.errorMessage,
            channelCount: catalogChannelCount)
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

    private var guideEnsureKey: String {
        "\(service.selectedProviderID?.uuidString ?? "none"):\(service.channels.isEmpty)"
    }

    private var importIsCompact: Bool {
        guard let progress = service.importProgress, progress.canExplore else { return false }
        return mode == .home ? homeContentState == .ready : contentState == .ready
    }

    private func list(for source: IPTVChannelRoute.Source) -> [IPTVChannel] {
        switch source {
        case .home: model.catalog.channels
        case .guide: model.rows
        case .favorites: mode == .favorites ? allFavorites : model.favoriteChannels
        case .recents: model.recentChannels
        case .search: searchNavigationRows
        case .category(let name): model.catalog.rows(category: name, favoritesOnly: false, favoriteIDs: [])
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

    private func isCurrentLive(_ channel: IPTVChannel) -> Bool {
        guard let live = playback.currentLiveChannel else { return false }
        return live.id == channel.id && live.providerID == channel.providerID
    }

    // MARK: Home

    private var header: some View {
        HStack(alignment: .center, spacing: HayReelMetrics.topBarIconSpacing) {
            KyroWordmark(height: 30)
            Spacer(minLength: 8)
            Button { mode = .search } label: {
                Image(systemName: "magnifyingglass").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Search channels")
            Button {
                guideMode = .grid
                model.requestJumpToNow(channelID: playback.currentLiveChannel?.id)
                mode = .guide
            } label: {
                Image(systemName: "calendar.day.timeline.left").frame(width: 44, height: 44)
            }
            .accessibilityLabel("TV Guide")
            Button { showProviders = true } label: {
                Image(systemName: "gearshape").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Live TV settings")
        }
        .buttonStyle(.plain)
        .font(.body.weight(.semibold))
        .foregroundStyle(IPTVPalette.textPrimary)
        .padding(.horizontal, HayReelMetrics.padding)
        .padding(.vertical, 4)
    }

    private var home: some View {
        TimelineView(.everyMinute) { context in
            let sections = IPTVHomeSections.build(
                providerID: service.selectedProviderID,
                recents: model.recentChannels,
                favorites: model.favoriteChannels,
                now: context.date
            ) { service.programs(for: $0) }
            let matches = catalogMatchesProvider
            let preview = HayReelLiveTVHomeSections(
                recents: matches ? model.recentChannels : [],
                favorites: matches ? model.favoriteChannels : [],
                isPlayable: { $0.streamURL != nil })
            HayReelLiveTVHomeContent(
                model: HayReelLiveTVHomeModel(
                    providers: service.providers,
                    selectedProviderID: service.selectedProviderID,
                    channelCount: matches ? model.catalog.channels.count : 0,
                    isLoading: service.isLoading,
                    contentState: homeContentState,
                    errorMessage: service.errorMessage,
                    sections: preview,
                    upNext: sections.upNext,
                    categories: matches ? model.catalog.categoryNames : [],
                    carouselEnabled: mode == .home && scenePhase == .active && route == nil),
                epg: HayReelLiveTVHomeEPG { service.currentProgram(for: $0, at: $1) },
                actions: homeActions(now: context.date))
            .scrollPosition($homePosition)
            .accessibilityIdentifier("iptv.home")
        }
    }

    private func homeActions(now: Date) -> HayReelLiveTVHomeActions {
        HayReelLiveTVHomeActions(
            play: { open($0, from: .home) },
            toggleFavorite: { model.toggleFavorite($0, service: service) },
            browse: { filters in
                model.clearFilters()
                switch filters {
                case .channels: mode = .channels
                case .favorites: mode = .favorites
                case .category(let name):
                    model.category = name
                    mode = .channels
                }
            },
            showAllCategories: { openCategories() },
            showGuide: {
                model.clearFilters()
                guideMode = .grid
                model.requestJumpToNow(channelID: playback.currentLiveChannel?.id)
                mode = .guide
            },
            showSettings: { showProviders = true },
            selectProvider: { service.selectProvider(id: $0) },
            retry: { refreshProvider() },
            isFavorite: { service.isFavorite($0) },
            loadPrograms: { channel in
                let schedule = service.programs(for: channel)
                return HayReelLiveTVProgramPair(
                    current: schedule.first { $0.isCurrent(at: now) },
                    next: schedule.first { $0.startDate > now })
            })
    }

    // MARK: Pushed pages

    private var pushedTitle: String {
        mode == .channels ? (model.category ?? "Channels") : mode.rawValue
    }

    private var pushedPage: some View {
        VStack(spacing: 0) {
            importCard
            pushedBody
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { nowPlayingStrip }
        .background(IPTVPalette.background)
        .navigationTitle(pushedTitle)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(false)
        .toolbar(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if service.providers.count > 1 { providerMenu(compact: true) }
                if mode != .search {
                    Button { mode = .search } label: {
                        Image(systemName: "magnifyingglass").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Search channels")
                }
            }
        }
        .kyroBottomClearance(base: 4)
    }

    @ViewBuilder private var pushedBody: some View {
        switch mode {
        case .home: EmptyView()
        case .favorites: favoritesPage
        case .search: searchPage
        case .guide, .channels: catalogPage
        }
    }

    @ViewBuilder private var catalogPage: some View {
        switch contentState {
        case .setup:
            emptyProviderState
        case .loading:
            loadingState
        case .failed(let message):
            failedState(message)
        case .noChannels:
            noChannelsState
        case .noMatches:
            VStack(spacing: 0) {
                if mode == .guide { guideControls }
                noMatchesState
            }
        case .ready:
            if mode == .guide {
                VStack(spacing: 0) {
                    guideControls
                    banner
                    if guideMode == .grid {
                        IPTVGuideView(
                            service: service,
                            model: model,
                            tracker: tracker,
                            playingChannelID: playback.currentLiveChannel?.id,
                            isGuideLoading: isGuideLoading,
                            initialRow: guideGridAnchor
                        ) { open($0) }
                        .id(service.selectedProviderID)
                    } else {
                        guideList
                    }
                }
            } else {
                channelList
            }
        }
    }

    // MARK: Guide controls

    private var guideControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                chip(model.category ?? "All Categories", symbol: "rectangle.stack",
                     isActive: model.category != nil, identifier: "iptv.guide.category") { openCategories() }
                chip("Favorites", symbol: model.favoritesOnly ? "star.fill" : "star",
                     isActive: model.favoritesOnly, identifier: "iptv.guide.favorites") { model.favoritesOnly.toggle() }
                Spacer(minLength: 0)
            }
            if !model.favoritesOnly {
                if !model.recentChannels.isEmpty {
                    guideRail(
                        title: "RECENTLY WATCHED",
                        symbol: "clock.arrow.circlepath",
                        symbolTint: IPTVPalette.textSecondary,
                        channels: Array(model.recentChannels.prefix(16)),
                        identifier: "iptv.guide.recentsRail")
                }
                if !model.favoriteChannels.isEmpty {
                    guideRail(
                        title: "FAVORITES",
                        symbol: "star.fill",
                        symbolTint: HayReelColor.warning,
                        channels: Array(model.favoriteChannels.prefix(24)),
                        identifier: "iptv.guide.favoritesRail")
                }
            }
            Picker("Guide layout", selection: Binding(get: { guideMode }, set: selectGuideMode)) {
                ForEach(LiveTVGuideMode.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("Guide layout")
            .accessibilityIdentifier("iptv.guide.layout")
        }
        .padding(.horizontal, HayReelMetrics.padding)
        .padding(.bottom, 8)
    }

    private func guideRail(title: String, symbol: String, symbolTint: Color, channels: [IPTVChannel],
                           identifier: String) -> some View {
        TimelineView(.everyMinute) { context in
            let now = context.date
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.caption2.bold())
                    .tracking(1.1)
                    .foregroundStyle(IPTVPalette.textSecondary)
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(channels) { channel in
                            guideRailCell(channel, title: title, symbol: symbol, symbolTint: symbolTint, now: now)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
        .accessibilityIdentifier(identifier)
    }

    private func guideRailCell(_ channel: IPTVChannel, title: String, symbol: String, symbolTint: Color,
                               now: Date) -> some View {
        let cue = HayReelLiveTVPresentation.guideNowCue(programs: service.programs(for: channel, from: now), at: now)
        let caption = HayReelLiveTVPresentation.nowCaption(title: cue.nowTitle, remaining: cue.remaining(at: now))
        let playing = isCurrentLive(channel)
        return Button {
            open(channel, from: .guide)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: symbol)
                        .font(.caption2)
                        .foregroundStyle(symbolTint)
                    Text(channel.name)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    if playing {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.caption2)
                            .foregroundStyle(HayReelColor.onSurface)
                    }
                }
                if !caption.isEmpty {
                    Text(caption)
                        .font(.caption2)
                        .foregroundStyle(IPTVPalette.textSecondary)
                        .lineLimit(2)
                }
                if let progress = cue.progress(at: now) {
                    HayReelProgressBar(value: progress)
                }
                if let upNext = cue.upNextCaption {
                    Text(upNext).font(.caption2).foregroundStyle(IPTVPalette.textSecondary).lineLimit(1)
                }
                if let then = cue.thenCaption {
                    Text(then).font(.caption2).foregroundStyle(IPTVPalette.textSecondary).lineLimit(1)
                }
            }
            .foregroundStyle(IPTVPalette.textPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(minWidth: 128, alignment: .leading)
            .background(IPTVPalette.surface, in: RoundedRectangle(cornerRadius: HayReelMetrics.cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: HayReelMetrics.cornerRadius, style: .continuous)
                    .strokeBorder(playing ? HayReelColor.onSurface : HayReelColor.outline, lineWidth: playing ? 1.5 : 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(railAccessibility(title: title, channel: channel.name, caption: caption,
                                              upNext: cue.upNextCaption, then: cue.thenCaption))
    }

    private func railAccessibility(title: String, channel: String, caption: String, upNext: String?, then: String?) -> String {
        var parts = ["\(title) \(channel)"]
        if !caption.isEmpty { parts.append(caption) }
        if let upNext, !upNext.isEmpty { parts.append(upNext) }
        if let then, !then.isEmpty { parts.append(then) }
        return parts.joined(separator: ", ")
    }

    private func selectGuideMode(_ next: LiveTVGuideMode) {
        guard next != guideMode else { return }
        if next == .grid {
            guideGridAnchor = LiveTVGuideRowAnchor.index(
                at: tracker.listOffset,
                rowHeight: LiveTVGuideRowAnchor.listHeight,
                count: model.rows.count)
        } else {
            // Grid offset includes the time header; list rows do not.
            guideListAnchor = currentGridRow
            guideListPosition.scrollTo(y: CGFloat(guideListAnchor) * LiveTVGuideRowAnchor.listHeight)
        }
        guideMode = next
    }

    private var currentGridRow: Int {
        LiveTVGuideRowAnchor.index(
            at: max(0, tracker.offset.y - IPTVGuideMetrics.regular.headerHeight),
            rowHeight: IPTVGuideMetrics.regular.rowHeight,
            count: model.rows.count)
    }

    private func chip(_ title: String, symbol: String, isActive: Bool, identifier: String,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(height: 44)
                .foregroundStyle(isActive ? IPTVPalette.textPrimary : IPTVPalette.textSecondary)
                .background(isActive ? IPTVPalette.accent : IPTVPalette.surface, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private func openCategories() {
        guard let providerID = service.selectedProviderID else { return }
        pickerPosition = pickerState.target(
            providerID: providerID,
            selectedCategory: model.category,
            categories: model.catalog.categoryNames)
        frequentCategories = IPTVGuideCategoryPickerModel.frequentCategories(
            categories: model.catalog.categories,
            channels: model.catalog.channels,
            favoriteIDs: model.favoriteIDs)
        showCategories = true
    }

    private var guideList: some View {
        IPTVGuideListView(
            service: service,
            model: model,
            tracker: tracker,
            position: $guideListPosition,
            playingChannelID: playback.currentLiveChannel?.id
        ) { open($0) }
    }

    // MARK: Banner

    private var guideNotice: IPTVGuideNotice? {
        let truncated = selectedProvider?.catalogTruncated == true
            ? "Channel limit reached: only the first \(IPTVCatalogLimits.maximumChannels.formatted()) channels were imported."
            : nil
        let providerID = service.selectedProviderID
        return IPTVGuideNotice.resolve(
            errorMessage: service.errorMessage,
            catalogNotice: truncated,
            status: service.guideStatus(for: providerID),
            hasGuide: service.hasGuide(for: providerID),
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
                    .font(.caption)
                    .foregroundStyle(noticeTint(notice.tone))
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("iptv.guide.notice")
                if notice.offersRetry || notice.offersRefresh {
                    HStack(spacing: 10) {
                        if notice.offersRetry {
                            Button("Retry") { retryGuide() }
                                .accessibilityIdentifier("iptv.guide.retry")
                        }
                        if notice.offersRefresh {
                            Button(notice.isChannelError ? "Retry" : "Refresh") { refreshProvider() }
                                .accessibilityIdentifier("iptv.guide.refresh")
                        }
                    }
                    .font(.caption.weight(.bold))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(IPTVPalette.highlight)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, HayReelMetrics.padding)
            .padding(.bottom, 6)
        } else if case .failed(let text)? = HayReelLiveTVPresentation.TuneNotice.classify(playback.pictureInPictureMessage) {
            failedTuneBanner(text: text)
        }
    }

    private func noticeTint(_ tone: IPTVGuideNotice.Tone) -> Color {
        switch tone {
        case .info: IPTVPalette.textSecondary
        case .warning: HayReelColor.warning
        case .error: HayReelColor.error
        }
    }

    private func failedTuneBanner(text: String) -> some View {
        let channel = playback.currentLiveChannel
        let source: IPTVChannelRoute.Source = mode == .favorites ? .favorites : .guide
        let candidates = playback.liveChannels.isEmpty ? model.rows : playback.liveChannels
        return VStack(alignment: .leading, spacing: 6) {
            Label(HayReelLiveTVPresentation.failedTuneBannerTitle(channelName: channel?.name),
                  systemImage: "exclamationmark.triangle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(HayReelColor.warning)
            Text(text)
                .font(.caption2)
                .foregroundStyle(IPTVPalette.textSecondary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                if let channel {
                    Button("Retry") { open(channel, from: source) }
                        .accessibilityIdentifier("iptv.live.tuneRetry")
                }
                if let channel, let next = HayReelLiveTVPresentation.nextPlayableChannel(after: channel, in: candidates) {
                    Button("Try next") { open(next, from: source) }
                        .accessibilityIdentifier("iptv.live.tuneTryNext")
                }
                Button("Dismiss") { playback.pictureInPictureMessage = nil }
                    .accessibilityIdentifier("iptv.live.tuneDismiss")
            }
            .font(.caption.weight(.bold))
            .buttonStyle(.bordered)
            .controlSize(.small)
            .tint(IPTVPalette.highlight)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, HayReelMetrics.padding)
        .padding(.bottom, 6)
        .accessibilityIdentifier("iptv.live.tuneFailedBanner")
    }

    private func progressRow(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text).font(.caption).foregroundStyle(IPTVPalette.textSecondary)
            Spacer()
        }
        .padding(.horizontal, HayReelMetrics.padding)
        .padding(.bottom, 6)
    }

    /// Re-imports only the selected provider's guide. Leaving this screen does not cancel it.
    private func retryGuide() {
        Task { await service.refreshSelectedGuide() }
    }

    private func refreshProvider() {
        guard let id = service.selectedProviderID else { return }
        Task { try? await service.refresh(providerID: id) }
    }

    // MARK: Empty and status

    private var emptyProviderState: some View {
        stateCard(
            icon: "antenna.radiowaves.left.and.right",
            title: "Live TV needs a provider",
            message: "Add an M3U playlist or an Xtream Codes provider to watch live channels.") {
                Button("Add Provider") { showAddProvider = true }
                    .buttonStyle(HayReelPrimaryButtonStyle())
                Button("Manage Providers") { showProviders = true }
                    .buttonStyle(HayReelSecondaryButtonStyle())
            }
    }

    private var loadingState: some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.large)
            Text("Loading channels…").font(.headline).foregroundStyle(IPTVPalette.textPrimary)
            Text("Large providers take a moment. The import continues if you leave.")
                .font(.caption)
                .foregroundStyle(IPTVPalette.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func failedState(_ message: String) -> some View {
        stateCard(icon: "exclamationmark.triangle.fill", title: "Couldn’t load channels", message: message) {
            Button("Try Again") { refreshProvider() }
                .buttonStyle(HayReelPrimaryButtonStyle())
            Button("Manage Providers") { showProviders = true }
                .buttonStyle(HayReelSecondaryButtonStyle())
        }
    }

    private var noChannelsState: some View {
        stateCard(
            icon: "tv.slash",
            title: "No channels yet",
            message: "This provider has not returned any playable channels.") {
                Button("Refresh") { refreshProvider() }
                    .buttonStyle(HayReelPrimaryButtonStyle())
                Button("Manage Providers") { showProviders = true }
                    .buttonStyle(HayReelSecondaryButtonStyle())
            }
    }

    private var noMatchesState: some View {
        let query = model.trimmedQuery
        let title: String
        let message: String
        if !query.isEmpty {
            title = "No channels found"
            message = "Nothing matches “\(query)”."
        } else if model.favoritesOnly {
            title = "No favorites here"
            message = "Star a channel from the guide to keep it in this list."
        } else {
            title = "No channels in this category"
            message = "Choose another category or clear the filters."
        }
        return stateCard(icon: "magnifyingglass", title: title, message: message) {
            Button("Clear Filters") { model.clearFilters() }
                .buttonStyle(HayReelPrimaryButtonStyle())
        }
    }

    private func stateCard<Actions: View>(icon: String, title: String, message: String,
                                          @ViewBuilder actions: () -> Actions) -> some View {
        VStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 36)).foregroundStyle(IPTVPalette.highlight)
            Text(title).font(.title3.bold()).foregroundStyle(IPTVPalette.textPrimary)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(IPTVPalette.textSecondary)
                .multilineTextAlignment(.center)
            VStack(spacing: 10) { actions() }
        }
        .padding(HayReelMetrics.largePadding)
        .frame(maxWidth: .infinity)
        .background(IPTVPalette.surface, in: RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous)
                .strokeBorder(HayReelColor.outline, lineWidth: 1)
        }
        .padding(.horizontal, HayReelMetrics.padding)
        .padding(.top, 8)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    // MARK: Channel lists

    private var channelList: some View {
        browserList(model.visibleRows, from: .guide, position: $channelListPosition, paged: true)
            .safeAreaInset(edge: .top, spacing: 0) {
                HayReelLiveTVChannelSearchField(text: $model.query, isActive: $browserSearchActive)
            }
            .accessibilityIdentifier("iptv.channels.list")
    }

    private var favoritesPage: some View {
        Group {
            if service.providers.isEmpty {
                emptyProviderState
            } else if allFavorites.isEmpty {
                ContentUnavailableView(
                    "No favorite channels",
                    systemImage: "star",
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
            List {
                if paged, service.providers.count > 1 {
                    Section { providerMenu(compact: false).listRowBackground(IPTVPalette.surface) }
                }
                if paged {
                    Section {
                        Button { openCategories() } label: {
                            HStack(spacing: 10) {
                                Label(model.category ?? "All Categories", systemImage: "line.3.horizontal.decrease")
                                    .foregroundStyle(IPTVPalette.textPrimary)
                                    .lineLimit(2)
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(IPTVPalette.textSecondary)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(IPTVPalette.surface)
                    }
                }
                Section {
                    ForEach(channels) { channel in
                        browserRow(channel, from: source, now: context.date)
                            .onAppear { if paged { model.rowAppeared(channel) } }
                            .listRowBackground(IPTVPalette.surface)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollPosition(position)
            .scrollIndicators(.hidden)
            .background(IPTVPalette.background)
        }
    }

    private func browserRow(_ channel: IPTVChannel, from source: IPTVChannelRoute.Source, now: Date,
                            matchedProgram: EPGProgram? = nil) -> some View {
        let schedule = service.programs(for: channel)
        let current = schedule.first { $0.isCurrent(at: now) }
        let next = schedule.first { $0.startDate > now }
        let favorite = source == .favorites ? allFavoriteIDs.contains(channel.id) : model.favoriteIDs.contains(channel.id)
        return HStack(spacing: 12) {
            Button { open(channel, from: source) } label: {
                HStack(spacing: 12) {
                    IPTVChannelArtwork(channel: channel)
                        .frame(width: 50, height: 42)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(channel.name)
                            .font(.body.weight(.medium))
                            .lineLimit(1)
                            .foregroundStyle(IPTVPalette.textPrimary)
                        if let current {
                            Text("Now · \(current.title)")
                                .font(.caption)
                                .foregroundStyle(IPTVPalette.textSecondary)
                                .lineLimit(1)
                        }
                        if let next {
                            Text("Next · \(next.title)")
                                .font(.caption2)
                                .foregroundStyle(IPTVPalette.textSecondary)
                                .lineLimit(1)
                        }
                        if let matchedProgram, !matchedProgram.isCurrent(at: now) {
                            Text("\(matchedProgram.title) · \(matchedProgram.startDate.formatted(date: .omitted, time: .shortened))")
                                .font(.caption2)
                                .foregroundStyle(IPTVPalette.textSecondary)
                                .lineLimit(1)
                        } else if current == nil && next == nil {
                            Text("Program guide unavailable")
                                .font(.caption)
                                .foregroundStyle(IPTVPalette.textSecondary)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "play.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(IPTVPalette.highlight)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                model.toggleFavorite(channel, service: service)
                if favorite && source == .favorites {
                    allFavoriteIDs.remove(channel.id)
                    allFavorites.removeAll { $0.id == channel.id }
                }
                personalRevision &+= 1
            } label: {
                Image(systemName: favorite ? "star.fill" : "star")
                    .foregroundStyle(favorite ? HayReelColor.warning : IPTVPalette.textSecondary)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(favorite ? "Remove \(channel.name) from Favorites" : "Add \(channel.name) to Favorites")
        }
    }

    private func providerMenu(compact: Bool) -> some View {
        Menu {
            ForEach(service.providers) { provider in
                Button {
                    service.selectProvider(id: provider.id)
                } label: {
                    if provider.id == service.selectedProviderID {
                        Label(provider.name, systemImage: "checkmark")
                    } else {
                        Text(provider.name)
                    }
                }
            }
        } label: {
            if compact {
                Image(systemName: "rectangle.2.swap")
                    .font(.headline)
                    .frame(width: 44, height: 44)
            } else {
                HStack {
                    Label("Switch provider", systemImage: "rectangle.2.swap")
                        .foregroundStyle(IPTVPalette.textPrimary)
                    Spacer()
                    Text(selectedProvider?.name ?? "")
                        .font(.caption)
                        .foregroundStyle(IPTVPalette.textSecondary)
                        .lineLimit(1)
                }
                .frame(minHeight: 44)
            }
        }
        .accessibilityLabel("Switch provider")
    }

    // MARK: Search

    private struct SearchKey: Hashable {
        let provider: UUID?
        let catalogRevision: Int
        let guideRevision: Int
        let query: String
    }

    private var searchKey: SearchKey {
        SearchKey(
            provider: service.selectedProviderID,
            catalogRevision: model.catalogRevision,
            guideRevision: service.guideRevision,
            query: searchText.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private var searchNavigationRows: [IPTVChannel] {
        var seen = Set<String>()
        return (searchRows.map(\.channel) + programRows.map(\.channel)).filter { seen.insert($0.id).inserted }
    }

    private var searchPage: some View {
        VStack(spacing: 8) {
            HayReelLiveTVChannelSearchField(text: $searchText, isActive: $liveSearchActive)
            if service.providers.isEmpty {
                emptyProviderState
            } else if searchKey.query.isEmpty {
                ContentUnavailableView(
                    "Search Live TV",
                    systemImage: "magnifyingglass",
                    description: Text("Find channels and upcoming programs from the selected provider."))
                    .frame(maxHeight: .infinity)
            } else if searching || searchedKey != searchKey {
                ProgressView("Searching…").frame(maxHeight: .infinity)
            } else if searchRows.isEmpty && programRows.isEmpty {
                ContentUnavailableView.search(text: searchKey.query)
                    .frame(maxHeight: .infinity)
            } else {
                TimelineView(.everyMinute) { context in
                    List {
                        if !searchRows.isEmpty {
                            Section("Channels") {
                                ForEach(searchRows) { row in
                                    browserRow(row.channel, from: .search, now: context.date)
                                        .listRowBackground(IPTVPalette.surface)
                                }
                            }
                        }
                        if !programRows.isEmpty {
                            Section("Programs") {
                                ForEach(programRows) { row in
                                    browserRow(row.channel, from: .search, now: context.date, matchedProgram: row.program)
                                        .listRowBackground(IPTVPalette.surface)
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .scrollDismissesKeyboard(.interactively)
                    .background(IPTVPalette.background)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(IPTVPalette.background)
        .task(id: searchKey) { await search(searchKey) }
        .onAppear { liveSearchActive = !service.providers.isEmpty }
    }

    private func search(_ key: SearchKey) async {
        guard !key.query.isEmpty else {
            searchRows = []
            programRows = []
            searchedKey = key
            searching = false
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

    // MARK: Now playing

    @ViewBuilder private var nowPlayingStrip: some View {
        let channel = playback.currentLiveChannel
        let visible = HayReelLiveTVPresentation.showsNowPlayingStrip(
            presentation: playback.presentation,
            hasLiveChannel: channel != nil,
            watchCoverPresented: route != nil)
        Group {
            if visible, let channel {
                TimelineView(.everyMinute) { context in
                    let now = context.date
                    let cue = HayReelLiveTVPresentation.guideNowCue(
                        programs: service.programs(for: channel, from: now), at: now)
                    nowPlayingStripContent(
                        channel: channel,
                        programTitle: cue.current?.title,
                        remaining: cue.remaining(at: now),
                        progress: cue.progress(at: now),
                        upNextCaption: cue.upNextCaption,
                        thenCaption: cue.thenCaption,
                        isPlaying: playback.session?.isPlaying == true)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(HayReelMetrics.Motion.allowed(reduceMotion), value: visible)
    }

    private func nowPlayingStripContent(channel: IPTVChannel, programTitle: String?, remaining: String?,
                                        progress: Double?, upNextCaption: String?, thenCaption: String?,
                                        isPlaying: Bool) -> some View {
        let subtitle = HayReelLiveTVPresentation.nowPlayingStripSubtitle(programTitle: programTitle, remaining: remaining)
        let source: IPTVChannelRoute.Source = {
            switch mode {
            case .favorites: .favorites
            case .home: .home
            default: .guide
            }
        }()
        return HStack(alignment: .center, spacing: 12) {
            Button { open(channel, from: source) } label: {
                HStack(alignment: .center, spacing: 10) {
                    IPTVChannelArtwork(channel: channel)
                        .frame(width: 44, height: 36)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(HayReelLiveTVPresentation.nowPlayingStripEyebrow)
                            .font(.caption2.bold())
                            .tracking(1)
                            .foregroundStyle(HayReelColor.error)
                        Text(channel.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(IPTVPalette.textPrimary)
                            .lineLimit(1)
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(IPTVPalette.textSecondary)
                            .lineLimit(1)
                        if let upNextCaption {
                            Text(upNextCaption).font(.caption2).foregroundStyle(IPTVPalette.textSecondary).lineLimit(1)
                        }
                        if let thenCaption {
                            Text(thenCaption).font(.caption2).foregroundStyle(IPTVPalette.textSecondary).lineLimit(1)
                        }
                        if let progress {
                            HayReelProgressBar(value: progress).padding(.top, 2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                HayReelLiveTVPresentation.nowPlayingStripAccessibilityLabel(
                    channelName: channel.name,
                    programTitle: programTitle,
                    remaining: remaining,
                    upNextCaption: upNextCaption,
                    thenCaption: thenCaption,
                    isPlaying: isPlaying))
            .accessibilityHint("Opens the watch screen for this channel")
            .accessibilityIdentifier("iptv.live.nowPlayingStrip.return")
            HStack(spacing: 4) {
                Button {
                    guideMode = .grid
                    model.requestJumpToNow(channelID: channel.id)
                    mode = .guide
                } label: {
                    Image(systemName: "calendar.day.timeline.left").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Jump to channel in guide")
                .accessibilityIdentifier("iptv.live.nowPlayingStrip.guide")
                Button { playback.session?.togglePlayPause() } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill").frame(width: 44, height: 44)
                }
                .accessibilityLabel(isPlaying ? "Pause" : "Play")
                .accessibilityIdentifier("iptv.live.nowPlayingStrip.playPause")
                Button { playback.close() } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Stop playback")
                .accessibilityIdentifier("iptv.live.nowPlayingStrip.stop")
            }
            .font(.body.weight(.semibold))
            .foregroundStyle(IPTVPalette.textPrimary)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(IPTVPalette.surface)
        .overlay(alignment: .top) { Rectangle().fill(HayReelColor.outline).frame(height: 1) }
        .accessibilityIdentifier("iptv.live.nowPlayingStrip")
    }

    @ViewBuilder private var importCard: some View {
        if let progress = service.importProgress {
            IPTVImportProgressCard(progress: progress, compact: importIsCompact) {
                service.dismissImportProgress()
            }
        }
    }
}

// MARK: - Import progress

private struct IPTVImportProgressCard: View {
    let progress: IPTVImportProgress
    let compact: Bool
    let dismissProgress: () -> Void

    var body: some View {
        Group {
            if compact { compactBody } else { fullBody }
        }
        .padding(.horizontal, HayReelMetrics.padding)
        .padding(.bottom, 8)
    }

    private var compactBody: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Loading \(progress.providerName)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(IPTVPalette.textPrimary)
                HStack(spacing: 10) {
                    miniStage("Movies", progress.movies)
                    miniStage("Series", progress.series)
                    miniStage("Guide", progress.guide)
                }
            }
            Spacer(minLength: 8)
            Button("Dismiss", action: dismissProgress)
                .font(.caption.weight(.bold))
                .foregroundStyle(IPTVPalette.textPrimary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(IPTVPalette.surface, in: RoundedRectangle(cornerRadius: HayReelMetrics.cornerRadius, style: .continuous))
    }

    private func miniStage(_ title: String, _ state: IPTVStageState) -> some View {
        HStack(spacing: 4) {
            stageSymbol(state)
            Text(title).foregroundStyle(IPTVPalette.textSecondary)
        }
        .font(.caption2)
    }

    private var fullBody: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Connected to \(progress.providerName)")
                        .font(.headline)
                        .foregroundStyle(IPTVPalette.textPrimary)
                    Text(progress.canExplore
                         ? "Channels are ready while the rest continues loading."
                         : "Preparing this provider.")
                        .font(.caption)
                        .foregroundStyle(IPTVPalette.textSecondary)
                }
                Spacer(minLength: 8)
                if progress.canExplore {
                    Button("Explore now", action: dismissProgress)
                        .font(.caption.weight(.bold))
                        .buttonStyle(.borderedProminent)
                        .tint(IPTVPalette.accent)
                }
            }
            stage("TV Channels", state: progress.channels, count: progress.channelCount, message: progress.channelsMessage)
            stage("Movies", state: progress.movies, count: progress.movieCount, message: progress.moviesMessage)
            stage("Series", state: progress.series, count: progress.seriesCount, message: progress.seriesMessage)
            stage("Program Guide", state: progress.guide, count: progress.guideCount, message: progress.guideMessage)
        }
        .padding(HayReelMetrics.padding)
        .background(IPTVPalette.surface, in: RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous))
    }

    private func stage(_ title: String, state: IPTVStageState, count: Int?, message: String?) -> some View {
        HStack(spacing: 10) {
            stageSymbol(state).frame(width: 20)
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(IPTVPalette.textPrimary)
            Spacer(minLength: 8)
            if let count {
                Text(count.formatted())
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(IPTVPalette.textSecondary)
            } else if state == .loading || state == .waiting {
                Text(state == .waiting ? "Waiting" : "Loading")
                    .font(.caption)
                    .foregroundStyle(IPTVPalette.textSecondary)
            } else if let message {
                Text(message).font(.caption).foregroundStyle(IPTVPalette.textSecondary).lineLimit(1)
            }
        }
    }

    @ViewBuilder private func stageSymbol(_ state: IPTVStageState) -> some View {
        switch state {
        case .waiting:
            Image(systemName: "clock").foregroundStyle(IPTVPalette.textSecondary)
        case .loading:
            ProgressView().controlSize(.mini)
        case .ready:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(HayReelColor.onSurface)
        case .failed:
            Image(systemName: "xmark.circle.fill").foregroundStyle(HayReelColor.error)
        case .unavailable:
            Image(systemName: "minus.circle.fill").foregroundStyle(IPTVPalette.textSecondary)
        }
    }
}

// MARK: - Watch screen

struct IPTVChannelDetailView: View {
    let service: IPTVService
    let channel: IPTVChannel
    let channelList: [IPTVChannel]
    @Environment(PlaybackCoordinator.self) private var playback
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tab = HayReelLiveTVWatchTab.details
    @State private var hasOpenedGuide = false
    @State private var controlsVisible = true
    @State private var controlsTask: Task<Void, Never>?
    @State private var channelZapPeek: HayReelLiveTVPresentation.ChannelZapPeek?
    @State private var channelZapPeekProgress: Double = 0
    @State private var channelZapSettleTask: Task<Void, Never>?

    private var activeChannel: IPTVChannel { playback.currentLiveChannel ?? channel }
    private var liveZapRoute: [IPTVChannel] {
        playback.liveChannels.isEmpty ? channelList : playback.liveChannels
    }

    var body: some View {
        VStack(spacing: 0) {
            livePlayer
            HayReelLiveTVWatchTabBar(tab: $tab)
            ZStack {
                HayReelLiveTVWatchDetailsView(
                    service: service,
                    channel: activeChannel,
                    canPictureInPicture: true,
                    isPictureInPicturePossible: playback.isPictureInPictureAvailable,
                    onFullScreen: { playback.expand() },
                    onPictureInPicture: { playback.startPictureInPicture() })
                    .opacity(tab == .details ? 1 : 0)
                    .allowsHitTesting(tab == .details)
                    .accessibilityHidden(tab != .details)
                if hasOpenedGuide {
                    HayReelLiveTVWatchGuide(service: service, activeChannel: activeChannel, onTune: play)
                        .opacity(tab == .guide ? 1 : 0)
                        .allowsHitTesting(tab == .guide)
                        .accessibilityHidden(tab != .guide)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(IPTVPalette.background)
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .onChange(of: tab) { _, next in
            if next == .guide { hasOpenedGuide = true }
        }
        .task(id: channel.id) { play(channel) }
        .task(id: activeChannel.id) { await service.loadShortGuide(for: activeChannel) }
        .onChange(of: playback.presentation) { _, presentation in
            if presentation == .mini { dismiss() }
        }
        .onDisappear {
            controlsTask?.cancel()
            channelZapSettleTask?.cancel()
            if playback.presentation == .inline { playback.minimize() }
        }
    }

    private var livePlayer: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let hud = HayReelLiveTVPresentation.watchHUD(
                channel: activeChannel,
                programs: service.programs(for: activeChannel),
                at: context.date)
            stage(hud: hud)
                .aspectRatio(16 / 9, contentMode: .fit)
                .contentShape(Rectangle())
                .onTapGesture { showControls() }
                .simultaneousGesture(channelZapGesture)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(hud.accessibilityLabel)
                .animation(shortEase(0.16), value: channelZapPeek?.channelName)
        }
        .onChange(of: playback.session?.isPlaying) { _, _ in showControls() }
        .onAppear { showControls() }
    }

    private func stage(hud: HayReelLiveTVPresentation.WatchHUD) -> some View {
        let videoMounted = playback.isCurrent(itemID: activeChannel.id)
            && playback.session != nil
            && playback.mountsVideo(.inline)
        return ZStack {
            Color.black
            if videoMounted {
                playback.session?.engine?.surface
            } else {
                IPTVChannelArtwork(channel: activeChannel).padding(70)
            }
            if let session = playback.session, videoMounted, session.showSpinner {
                ProgressView().tint(.white)
            }
            if let session = playback.session, videoMounted, session.showVideoRecovery {
                VStack(spacing: 10) {
                    Text("Video isn’t available. Audio is still playing.")
                        .font(.caption)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white)
                    Button("Retry") { Task { await session.retry() } }
                        .buttonStyle(.borderedProminent)
                }
                .padding(20)
            }
            if let error = playback.session?.errorMessage {
                playerError(error)
            } else if case .failoverInProgress(let note)? = HayReelLiveTVPresentation.TuneNotice.classify(playback.pictureInPictureMessage) {
                Text(note)
                    .font(.caption2)
                    .foregroundStyle(.white)
                    .padding(8)
                    .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityIdentifier("iptv.live.failoverNote")
            }
            if controlsVisible {
                playerControls(hud: hud)
                    .transition(.opacity)
            }
            if let peek = channelZapPeek {
                zapPeekCard(peek, progress: max(channelZapPeekProgress, 0.55))
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
            Button {
                playback.close()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(IPTVPalette.textPrimary)
                    .frame(width: 44, height: 44)
                    .background(.black.opacity(0.62), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close player")
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(8)
        }
    }

    private func playerError(_ error: String) -> some View {
        let next = HayReelLiveTVPresentation.nextPlayableChannel(after: activeChannel, in: liveZapRoute)
        return VStack(spacing: 12) {
            Text(error).font(.caption).multilineTextAlignment(.center)
            if let next {
                Button("Try another stream") { play(next) }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("iptv.live.tryAnother")
                Button("Retry this channel") { play(activeChannel) }
                    .buttonStyle(.bordered)
            } else {
                Button("Retry") { play(activeChannel) }
                    .buttonStyle(.borderedProminent)
            }
        }
        .foregroundStyle(.white)
        .padding(24)
        .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func playerControls(hud: HayReelLiveTVPresentation.WatchHUD) -> some View {
        VStack(spacing: 0) {
            watchHUD(hud)
                .padding(.horizontal, 12)
                .padding(.top, 12)
                .padding(.trailing, 44)
            Spacer(minLength: 0)
            ZStack {
                Button {
                    playback.session?.togglePlayPause()
                    showControls()
                } label: {
                    Image(systemName: playback.session?.isPlaying == true ? "pause.fill" : "play.fill")
                        .font(.title2)
                        .frame(width: 54, height: 54)
                        .background(.white, in: Circle())
                        .foregroundStyle(.black)
                }
                .accessibilityLabel(playback.session?.isPlaying == true ? "Pause" : "Play")
                HStack {
                    if playback.liveChannels.count > 1 {
                        Button { zapLiveChannel(offset: -1) } label: {
                            Image(systemName: "backward.end.fill").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Previous channel")
                        Button { zapLiveChannel(offset: 1) } label: {
                            Image(systemName: "forward.end.fill").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Next channel")
                    }
                    Spacer(minLength: 0)
                    Button { playback.expand() } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Open fullscreen")
                }
            }
            .font(.headline)
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(.black.opacity(0.62))
        }
    }

    private func watchHUD(_ hud: HayReelLiveTVPresentation.WatchHUD) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("LIVE")
                .font(.caption2.weight(.heavy))
                .tracking(0.8)
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(HayReelColor.error, in: Capsule())
            Text(hud.channelName)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(1)
            Text(hud.subtitle)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(2)
            if let progress = hud.progress {
                HayReelProgressBar(value: progress)
            }
            if let upNext = hud.upNextCaption {
                Text(upNext).font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
            }
            if let then = hud.thenCaption {
                Text(then).font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: HayReelMetrics.cornerRadius, style: .continuous))
        .accessibilityIdentifier("iptv.live.watchHUD")
    }

    private func zapPeekCard(_ peek: HayReelLiveTVPresentation.ChannelZapPeek, progress: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(peek.direction.eyebrow)
                .font(.caption2.weight(.heavy))
                .tracking(0.7)
                .foregroundStyle(.white.opacity(0.85))
            Text(peek.channelName)
                .font(.headline.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(1)
            Text(peek.subtitle)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(2)
            HayReelProgressBar(value: progress)
        }
        .padding(14)
        .frame(maxWidth: 320, alignment: .leading)
        .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.white.opacity(0.18), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(peek.accessibilityLabel)
        .accessibilityIdentifier("iptv.live.zapPeek")
    }

    private var channelZapGesture: some Gesture {
        DragGesture(minimumDistance: 24)
            .onChanged { value in
                let translation = value.translation
                guard abs(translation.height) > abs(translation.width) else {
                    clearChannelZapPeek(animated: false)
                    return
                }
                let progress = HayReelLiveTVPresentation.channelZapDragProgress(translationY: Double(translation.height))
                guard progress > 0.22 else {
                    clearChannelZapPeek(animated: false)
                    return
                }
                channelZapSettleTask?.cancel()
                channelZapPeekProgress = progress
                channelZapPeek = HayReelLiveTVPresentation.channelZapPeek(
                    offset: translation.height < 0 ? 1 : -1,
                    current: activeChannel,
                    channels: liveZapRoute,
                    programs: { service.programs(for: $0) },
                    at: .now)
            }
            .onEnded { value in
                let translation = value.translation
                guard abs(translation.height) > abs(translation.width) else {
                    clearChannelZapPeek(animated: true)
                    showControls()
                    return
                }
                guard let offset = HayReelLiveTVPresentation.channelZapOffset(translationY: Double(translation.height)) else {
                    clearChannelZapPeek(animated: true)
                    showControls()
                    return
                }
                zapLiveChannel(offset: offset)
            }
    }

    private func zapLiveChannel(offset: Int) {
        let direction = HayReelLiveTVPresentation.ChannelZapPeek.Direction(offset: offset)
        let before = activeChannel
        if offset < 0 {
            playback.previousLiveChannel()
        } else {
            playback.nextLiveChannel()
        }
        let tuned = playback.currentLiveChannel ?? before
        let changed = tuned.id != before.id || tuned.providerID != before.providerID
        if changed {
            service.markWatched(tuned)
            presentChannelZapSettle(
                HayReelLiveTVPresentation.channelZapSettledPeek(
                    channel: tuned,
                    programs: service.programs(for: tuned),
                    direction: direction,
                    at: .now))
        } else {
            clearChannelZapPeek(animated: true)
        }
        showControls()
    }

    private func presentChannelZapSettle(_ peek: HayReelLiveTVPresentation.ChannelZapPeek) {
        channelZapSettleTask?.cancel()
        withAnimation(shortEase(0.16)) {
            channelZapPeek = peek
            channelZapPeekProgress = 1
        }
        channelZapSettleTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(HayReelLiveTVPresentation.channelZapSettleSeconds))
            guard !Task.isCancelled else { return }
            clearChannelZapPeek(animated: true)
        }
    }

    private func clearChannelZapPeek(animated: Bool) {
        channelZapSettleTask?.cancel()
        if animated {
            withAnimation(reduceMotion ? nil : .easeIn(duration: 0.18)) {
                channelZapPeek = nil
                channelZapPeekProgress = 0
            }
        } else {
            channelZapPeek = nil
            channelZapPeekProgress = 0
        }
    }

    private func play(_ value: IPTVChannel) {
        if service.selectedProviderID != value.providerID { service.selectProvider(id: value.providerID) }
        service.markWatched(value)
        let channels = LiveTVPlaybackContext.channels(
            for: value,
            route: channelList,
            providerChannels: service.visibleChannels)
        playback.startLive(channel: value, channels: channels, inline: true, autoFailover: true)
        showControls()
    }

    private func showControls() {
        controlsTask?.cancel()
        withAnimation(shortEase(0.18)) { controlsVisible = true }
        controlsTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeIn(duration: 0.22)) { controlsVisible = false }
        }
    }

    private func shortEase(_ duration: Double) -> Animation? {
        reduceMotion ? nil : .easeOut(duration: duration)
    }
}

// MARK: - Providers

private struct IPTVProviderManagerView: View {
    @Bindable var service: IPTVService
    var onRemove: (UUID) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @State private var showAdd = false
    @State private var removal = IPTVProviderRemovalState()

    var body: some View {
        NavigationStack {
            List {
                if service.providers.isEmpty {
                    ContentUnavailableView(
                        "No providers",
                        systemImage: "antenna.radiowaves.left.and.right",
                        description: Text("Add an M3U playlist or an Xtream Codes provider."))
                }
                ForEach(service.providers) { provider in
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            service.selectProvider(id: provider.id)
                            dismiss()
                        } label: {
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(provider.name)
                                        .font(.headline)
                                        .foregroundStyle(IPTVPalette.textPrimary)
                                    Text("\(provider.kind.rawValue) · \(provider.channelCount) channels")
                                        .font(.caption)
                                        .foregroundStyle(IPTVPalette.textSecondary)
                                    if provider.catalogTruncated == true {
                                        Text("Channel limit reached: only the first \(IPTVCatalogLimits.maximumChannels.formatted()) channels were imported.")
                                            .font(.caption2)
                                            .foregroundStyle(HayReelColor.warning)
                                    }
                                }
                                Spacer(minLength: 8)
                                if service.isLoading && provider.id == service.selectedProviderID { ProgressView() }
                                if provider.id == service.selectedProviderID {
                                    Image(systemName: "checkmark")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(IPTVPalette.highlight)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        HStack(spacing: 16) {
                            Button("Use") { service.selectProvider(id: provider.id) }
                                .disabled(service.selectedProviderID == provider.id)
                            Button { Task { try? await service.refresh(providerID: provider.id) } } label: {
                                Label("Refresh", systemImage: "arrow.clockwise")
                            }
                            Button(role: .destructive) { removal.request(provider) } label: {
                                Label("Remove", systemImage: "trash")
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderless)
                        .tint(IPTVPalette.highlight)
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(IPTVPalette.surface)
                }
                if let error = service.errorMessage {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(HayReelColor.error)
                        .listRowBackground(IPTVPalette.surface)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(IPTVPalette.background)
            .navigationTitle("Live TV settings")
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button { showAdd = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Add Provider")
                }
            }
            .sheet(isPresented: $showAdd) {
                AddIPTVProviderView(service: service)
                    .haySheetChrome()
            }
            .confirmationDialog(
                "Remove \(removal.provider?.name ?? "provider")?",
                isPresented: Binding(get: { removal.provider != nil }, set: { if !$0 { removal.cancel() } }),
                titleVisibility: .visible
            ) {
                Button("Remove", role: .destructive) {
                    if let id = removal.confirm() {
                        service.removeProvider(id: id)
                        onRemove(id)
                    }
                }
                Button("Cancel", role: .cancel) { removal.cancel() }
            } message: {
                Text("This removes the saved provider and its downloaded IPTV data from this iPhone.")
            }
        }
        .environment(\.colorScheme, .dark)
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
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("XMLTV guide URL (optional)", text: $epgURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } else if kind == .xtream {
                        TextField("Server URL", text: $sourceURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("Username", text: $username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("Password", text: $password)
                    } else {
                        Button(isSaving ? "Importing…" : "Choose M3U File") { showImporter = true }
                            .disabled(isSaving)
                    }
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(HayReelColor.error) }
                }
            }
            .scrollContentBackground(.hidden)
            .background(IPTVPalette.background)
            .navigationTitle("Add Provider")
            .toolbarColorScheme(.dark, for: .navigationBar)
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
        .environment(\.colorScheme, .dark)
    }

    @MainActor private func saveRemote() async {
        isSaving = true
        defer { isSaving = false }
        do {
            if kind == .m3uURL {
                try await service.addM3UURL(name: name, playlistURL: sourceURL, epgURL: epgURL)
            } else {
                try await service.addXtream(
                    name: name,
                    serverURL: sourceURL,
                    username: username,
                    password: password)
            }
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @MainActor private func importFile(_ result: Result<URL, Error>) async {
        isSaving = true
        defer { isSaving = false }
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= IPTVCatalogLimits.maximumPlaylistBytes else { throw IPTVError.sourceTooLarge }
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            let fallback = url.deletingPathExtension().lastPathComponent
            try await service.addM3UFile(name: trimmed(name) ?? fallback, data: data)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func trimmed(_ value: String) -> String? {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}
