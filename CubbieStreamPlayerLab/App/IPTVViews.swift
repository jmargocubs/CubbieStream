import SwiftUI
import UniformTypeIdentifiers

// Original Kyro iOS Build 111 presentation wiring (840a9406807043bf81a235b17f054ce6850efd02).
// Direct Home, watch Details, search-field and guide-row ports live in Build111LiveTV*.swift.
// The X backend and single PlaybackCoordinator are retained; see docs/live-tv-restoration.md.


/// Where a pushed channel's previous/next list comes from. Resolved lazily so the route stays
/// small and hashable even for a 40,000-channel guide.
private struct IPTVChannelRoute: Hashable, Identifiable {
    enum Source: Hashable { case home, guide, favorites, recents, search, category(String) }
    let channel: IPTVChannel
    let source: Source
    var id: String { channel.id }
}

struct LiveTVView: View {
    @Bindable var service: IPTVService
    @State private var mode = LiveTVMode.home
    @Environment(PlaybackCoordinator.self) private var playback
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var model = IPTVGuideModel()
    @State private var tracker = IPTVGuideScrollTracker()
    // Build 111's pushed Guide is the timeline; List remains available and is the
    // watch screen's embedded default.
    @State private var guideMode = LiveTVGuideMode.grid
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
            if let progress = service.importProgress {
                IPTVSetupProgressView(progress: progress, compact: progress.canExplore
                                      && (mode == .home ? homeContentState == .ready : contentState == .ready)) {
                    service.dismissImportProgress()
                }
            }
            home
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { nowPlayingStrip }
        .kyroBottomClearance(base: 4)
        .background(IPTVPalette.background)
        .toolbar(.hidden, for: .navigationBar)
        // Build 111 Classic: browser and Guide are real pushes. System Back / edge swipe
        // returns Home; neither route owns an extra floating navigation bar.
        .navigationDestination(isPresented: Binding(
            get: { mode != .home }, set: { if !$0 { mode = .home } }
        )) {
            content
                .safeAreaInset(edge: .bottom, spacing: 0) { nowPlayingStrip }
                .background(IPTVPalette.background)
                .navigationTitle(mode == .channels ? (model.category ?? "Channels") : mode.rawValue)
                .navigationBarTitleDisplayMode(.inline)
                .navigationBarBackButtonHidden(false)
                .toolbar(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        if service.providers.count > 1 { providerMenu }
                        if mode != .search {
                            Button { mode = .search } label: { Image(systemName: "magnifyingglass") }
                                .accessibilityLabel("Search channels")
                        }
                    }
                }
                .kyroBottomClearance(base: 4)
        }
        .fullScreenCover(item: $route) { route in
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
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { saveContext() }
        }
        .onDisappear { saveContext() }
    }

    // MARK: State

    private var catalogMatchesProvider: Bool { model.catalog.providerID == service.selectedProviderID }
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
        case .home: model.catalog.channels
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
                if mode == .guide { controls }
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
        HStack(alignment: .center, spacing: 12) {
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
        .padding(.horizontal, 20).padding(.vertical, 8)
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
            if mode == .guide, !model.favoritesOnly {
                if !model.recentChannels.isEmpty {
                    guideQuickTuneRail(
                        title: "RECENTLY WATCHED",
                        symbol: "clock.arrow.circlepath",
                        accent: Build111LiveTVAccent.primaryText,
                        channels: Array(model.recentChannels.prefix(16)),
                        accessibilityName: "Recent",
                        accessibilityIdentifier: "iptv.guide.recentsRail"
                    )
                }
                if !model.favoriteChannels.isEmpty {
                    guideQuickTuneRail(
                        title: "FAVORITES",
                        symbol: "star.fill",
                        accent: Build111LiveTVAccent.ember,
                        channels: Array(model.favoriteChannels.prefix(24)),
                        accessibilityName: "Favorite",
                        accessibilityIdentifier: "iptv.guide.favoritesRail"
                    )
                }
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

    /// Quick-tune strip with Now title + progress — dock-style chrome above the guide grid.
    private func guideQuickTuneRail(
        title: String,
        symbol: String,
        accent: Color,
        channels: [IPTVChannel],
        accessibilityName: String,
        accessibilityIdentifier: String
    ) -> some View {
        TimelineView(.everyMinute) { context in
            let now = context.date
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.caption2.bold())
                    .tracking(1.1)
                    .foregroundStyle(IPTVPalette.textSecondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(channels) { channel in
                            let cue = HayReelLiveTVPresentation.guideNowCue(
                                programs: service.programs(for: channel, from: now), at: now)
                            let nowTitle = cue.nowTitle
                            let remaining = cue.remaining(at: now)
                            let progress = cue.progress(at: now)
                            let upNext = cue.upNextCaption
                            let then = cue.thenCaption
                            let isPlaying = playback.currentLiveChannel?.id == channel.id
                            Button {
                                open(channel)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Image(systemName: symbol)
                                            .font(.caption2)
                                            .foregroundStyle(accent)
                                        Text(channel.name)
                                            .font(.caption.weight(.semibold))
                                            .lineLimit(1)
                                        if isPlaying {
                                            Image(systemName: "speaker.wave.2.fill")
                                                .font(.caption2)
                                                .foregroundStyle(Build111LiveTVAccent.primaryText)
                                        }
                                    }
                                    if !nowTitle.isEmpty {
                                        Text(HayReelLiveTVPresentation.nowCaption(title: nowTitle, remaining: remaining))
                                            .font(.caption2)
                                            .foregroundStyle(IPTVPalette.textSecondary)
                                            .lineLimit(2)
                                    }
                                    if let progress {
                                        GeometryReader { geo in
                                            ZStack(alignment: .leading) {
                                                Capsule().fill(IPTVPalette.textSecondary.opacity(0.25))
                                                Capsule().fill(Build111LiveTVAccent.primaryText)
                                                    .frame(width: geo.size.width * progress)
                                            }
                                        }
                                        .frame(height: 3)
                                        .accessibilityHidden(true)
                                    }
                                    if let upNext {
                                        Text(upNext)
                                            .font(.caption2)
                                            .foregroundStyle(IPTVPalette.textSecondary)
                                            .lineLimit(1)
                                    }
                                    if let then {
                                        Text(then)
                                            .font(.caption2)
                                            .foregroundStyle(IPTVPalette.textSecondary)
                                            .lineLimit(1)
                                    }
                                }
                                .foregroundStyle(IPTVPalette.textPrimary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .frame(minWidth: 128, alignment: .leading)
                                .background(IPTVPalette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(
                                        isPlaying
                                            ? Build111LiveTVAccent.primaryText.opacity(0.7)
                                            : IPTVPalette.textSecondary.opacity(0.25),
                                        lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(quickTuneAccessibilityLabel(
                                accessibilityName: accessibilityName,
                                channelName: channel.name,
                                nowTitle: nowTitle,
                                remaining: remaining,
                                upNext: upNext,
                                then: then))
                        }
                    }
                }
            }
        }
        .accessibilityIdentifier(accessibilityIdentifier)
    }

    private func quickTuneAccessibilityLabel(
        accessibilityName: String,
        channelName: String,
        nowTitle: String,
        remaining: String?,
        upNext: String?,
        then: String?
    ) -> String {
        var parts = ["\(accessibilityName) \(channelName)"]
        if !nowTitle.isEmpty {
            parts.append("now \(HayReelLiveTVPresentation.nowCaption(title: nowTitle, remaining: remaining))")
        }
        if let upNext { parts.append(upNext) }
        if let then { parts.append(then) }
        return parts.joined(separator: ", ")
    }

    private func selectGuideMode(_ next: LiveTVGuideMode) {
        guard next != guideMode else { return }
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
        } else if case .failed(let text)? = HayReelLiveTVPresentation.TuneNotice.classify(playback.pictureInPictureMessage) {
            failedTuneBanner(text: text)
        }
    }

    /// Shown after a live tune exhausts failover (or has no stream) while browsing Guide / Channels.
    private func failedTuneBanner(text: String) -> some View {
        let channel = playback.currentLiveChannel
        return VStack(alignment: .leading, spacing: 6) {
            Label(
                HayReelLiveTVPresentation.failedTuneBannerTitle(channelName: channel?.name),
                systemImage: "exclamationmark.triangle.fill"
            )
            .font(.caption.weight(.semibold))
            .foregroundStyle(.orange)
            Text(text)
                .font(.caption2)
                .foregroundStyle(IPTVPalette.textSecondary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                if let channel {
                    Button("Retry") {
                        open(channel, from: mode == .favorites ? .favorites : .guide)
                    }
                    .accessibilityIdentifier("iptv.live.tuneRetry")
                }
                if let channel,
                   let next = HayReelLiveTVPresentation.nextPlayableChannel(
                    after: channel, in: playback.liveChannels.isEmpty ? model.rows : playback.liveChannels
                   ) {
                    Button("Try next") {
                        open(next, from: mode == .favorites ? .favorites : .guide)
                    }
                    .accessibilityIdentifier("iptv.live.tuneTryNext")
                }
                Button("Dismiss") {
                    playback.pictureInPictureMessage = nil
                }
                .accessibilityIdentifier("iptv.live.tuneDismiss")
            }
            .font(.caption.weight(.bold))
            .buttonStyle(.bordered)
            .controlSize(.small)
            .tint(IPTVPalette.highlight)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.bottom, 6)
        .accessibilityIdentifier("iptv.live.tuneFailedBanner")
    }

    // MARK: NOW PLAYING sticky strip

    /// Full-width sticky chrome while Live TV continues in mini/PiP and the watch cover is closed.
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
                    let isPlaying = playback.session?.isPlaying == true
                    nowPlayingStripContent(
                        channel: channel,
                        programTitle: cue.current?.title,
                        remaining: cue.remaining(at: now),
                        progress: cue.progress(at: now),
                        upNextCaption: cue.upNextCaption,
                        thenCaption: cue.thenCaption,
                        isPlaying: isPlaying)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(HayReelMetrics.Motion.allowed(reduceMotion), value: visible)
    }

    private func nowPlayingStripContent(
        channel: IPTVChannel,
        programTitle: String?,
        remaining: String?,
        progress: Double?,
        upNextCaption: String?,
        thenCaption: String?,
        isPlaying: Bool
    ) -> some View {
        let subtitle = HayReelLiveTVPresentation.nowPlayingStripSubtitle(
            programTitle: programTitle, remaining: remaining)
        return HStack(alignment: .center, spacing: 12) {
            Button {
                open(channel, from: mode == .favorites ? .favorites : (mode == .home ? .home : .guide))
            } label: {
                HStack(alignment: .center, spacing: 10) {
                    ZStack {
                        IPTVChannelArtwork(channel: channel)
                            .frame(width: 44, height: 36)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        Circle()
                            .fill(Build111LiveTVAccent.live)
                            .frame(width: 8, height: 8)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .offset(x: -2, y: -2)
                    }
                    .frame(width: 44, height: 36)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(HayReelLiveTVPresentation.nowPlayingStripEyebrow)
                            .font(.caption2.bold())
                            .tracking(1.0)
                            .foregroundStyle(Build111LiveTVAccent.live)
                        Text(channel.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(IPTVPalette.textPrimary)
                            .lineLimit(1)
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(IPTVPalette.textSecondary)
                            .lineLimit(1)
                        if let upNextCaption {
                            Text(upNextCaption)
                                .font(.caption2)
                                .foregroundStyle(IPTVPalette.textSecondary)
                                .lineLimit(1)
                        }
                        if let thenCaption {
                            Text(thenCaption)
                                .font(.caption2)
                                .foregroundStyle(IPTVPalette.textSecondary)
                                .lineLimit(1)
                        }
                        if let progress {
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(IPTVPalette.textSecondary.opacity(0.25))
                                    Capsule().fill(Build111LiveTVAccent.primaryText)
                                        .frame(width: geo.size.width * progress)
                                }
                            }
                            .frame(height: 3)
                            .padding(.top, 2)
                            .accessibilityHidden(true)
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
                    isPlaying: isPlaying)
            )
            .accessibilityHint("Opens the watch screen for this channel")
            .accessibilityIdentifier("iptv.live.nowPlayingStrip.return")

            HStack(spacing: 4) {
                Button {
                    guideMode = .grid
                    model.requestJumpToNow(channelID: channel.id)
                    mode = .guide
                } label: {
                    Image(systemName: "calendar.day.timeline.left")
                        .frame(width: 40, height: 40)
                }
                .accessibilityLabel("Jump to channel in guide")
                .accessibilityIdentifier("iptv.live.nowPlayingStrip.guide")

                Button {
                    playback.session?.togglePlayPause()
                } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .frame(width: 40, height: 40)
                }
                .accessibilityLabel(isPlaying ? "Pause" : "Play")
                .accessibilityIdentifier("iptv.live.nowPlayingStrip.playPause")

                Button {
                    playback.close()
                } label: {
                    Image(systemName: "xmark")
                        .frame(width: 40, height: 40)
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
        .background(IPTVPalette.surface.opacity(0.96))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(IPTVPalette.textSecondary.opacity(0.22))
                .frame(height: 1)
        }
        .accessibilityIdentifier("iptv.live.nowPlayingStrip")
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

    // MARK: Build 111 Home

    private var home: some View {
        TimelineView(.everyMinute) { context in
            let sections = IPTVHomeSections.build(providerID: service.selectedProviderID,
                                                   recents: model.recentChannels,
                                                   favorites: model.favoriteChannels,
                                                   now: context.date) { service.programs(for: $0) }
            let preview = Build111LiveTVHomeSections(
                recents: catalogMatchesProvider ? model.recentChannels : [],
                favorites: catalogMatchesProvider ? model.favoriteChannels : [],
                isPlayable: { $0.streamURL != nil })
            Build111LiveTVHomeContent(
                model: Build111LiveTVHomeModel(
                    providers: service.providers, selectedProviderID: service.selectedProviderID,
                    channelCount: model.catalog.channels.count, isLoading: service.isLoading,
                    contentState: homeContentState, errorMessage: service.errorMessage,
                    sections: preview, upNext: sections.upNext,
                    categories: catalogMatchesProvider ? model.catalog.categoryNames : [],
                    carouselEnabled: mode == .home && scenePhase == .active && route == nil),
                epg: Build111LiveTVHomeEPG { service.currentProgram(for: $0, at: $1) },
                actions: Build111LiveTVHomeActions(
                    play: { open($0, from: .home) },
                    toggleFavorite: { model.toggleFavorite($0, service: service) },
                    browse: { filters in
                        model.clearFilters()
                        switch filters {
                        case .channels: mode = .channels
                        case .favorites: mode = .favorites
                        case .category(let name): model.category = name; mode = .channels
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
                        return Build111LiveTVProgramPair(
                            current: schedule.first { $0.isCurrent(at: .now) },
                            next: schedule.first { $0.startDate > .now })
                    }))
                .scrollPosition($homePosition)
                .accessibilityIdentifier("iptv.home")
        }
    }

    /// A list representation of the same searched/filtered guide rows. The guide pager hands
    /// LazyVStack only a growing window, never all 40,000 channels at once.
    private var channelList: some View {
        browserList(model.visibleRows, from: .guide, position: $channelListPosition, paged: true)
            .safeAreaInset(edge: .top, spacing: 0) {
                Build111LiveTVChannelSearchField(text: $model.query, isActive: $browserSearchActive)
            }
            .accessibilityIdentifier("iptv.channels.list")
    }

    private var guideList: some View {
        IPTVGuideListView(service: service, model: model, tracker: tracker, position: $guideListPosition,
                          playingChannelID: playback.currentLiveChannel?.id) { open($0) }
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
            List {
                if paged {
                    if service.providers.count > 1 {
                        Section { providerMenu.listRowBackground(Color.clear) }
                    }
                    Section {
                        Button { openCategories() } label: {
                            HStack(spacing: 10) {
                                Label(model.category ?? "All Categories", systemImage: "line.3.horizontal.decrease")
                                    .foregroundStyle(Build111LiveTVAccent.primaryText).lineLimit(2)
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.caption.weight(.semibold)).foregroundStyle(IPTVPalette.textSecondary)
                            }.frame(minHeight: 44).contentShape(Rectangle())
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
            .scrollContentBackground(.hidden)
            .scrollPosition(position)
            .scrollIndicators(.hidden)
        }
    }

    private func browserRow(_ channel: IPTVChannel, from source: IPTVChannelRoute.Source, now: Date,
                            matchedProgram: EPGProgram? = nil) -> some View {
        let schedule = service.programs(for: channel)
        let current = schedule.first { $0.isCurrent(at: now) }
        let next = schedule.first { $0.startDate > now }
        let favorite = source == .favorites ? allFavoriteIDs.contains(channel.id) : model.favoriteIDs.contains(channel.id)
        // Build 111 LiveTVBrowseModel.channelRow: 50x42 logo, body-weight title,
        // separate Now/Next lines, trailing play glyph and independent 44pt favorite.
        return HStack(spacing: 12) {
            Button { open(channel, from: source) } label: {
                HStack(spacing: 12) {
                    IPTVChannelArtwork(channel: channel).frame(width: 50, height: 42)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(channel.name).font(.body.weight(.medium)).lineLimit(1)
                            .foregroundStyle(IPTVPalette.textPrimary)
                        if let current {
                            Text("Now · \(current.title)")
                                .font(.caption).foregroundStyle(IPTVPalette.textSecondary).lineLimit(1)
                        }
                        if let next {
                            Text("Next · \(next.title)")
                                .font(.caption2).foregroundStyle(IPTVPalette.textSecondary.opacity(0.8)).lineLimit(1)
                        }
                        if let matchedProgram, !matchedProgram.isCurrent(at: now) {
                            Text("\(matchedProgram.title) · \(matchedProgram.startDate.formatted(date: .omitted, time: .shortened))")
                                .font(.caption2).foregroundStyle(IPTVPalette.textSecondary)
                        } else if current == nil && next == nil {
                            Text("Program guide unavailable").font(.caption).foregroundStyle(IPTVPalette.textSecondary)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "play.fill").font(.caption.weight(.bold))
                        .foregroundStyle(Build111LiveTVAccent.primaryText)
                }
                .contentShape(Rectangle())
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
                    .foregroundStyle(favorite ? Build111LiveTVAccent.ember : IPTVPalette.textSecondary)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(favorite ? "Remove \(channel.name) from Favorites" : "Add \(channel.name) to Favorites")
        }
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

    private var searchPage: some View {
        VStack(spacing: 8) {
            Build111LiveTVChannelSearchField(text: $searchText, isActive: $liveSearchActive)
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
                    List {
                        if !searchRows.isEmpty {
                            Section("Channels") {
                                ForEach(searchRows) { row in browserRow(row.channel, from: .search, now: context.date) }
                            }
                            .listRowBackground(IPTVPalette.surface)
                        }
                        if !programRows.isEmpty {
                            Section("Programs") {
                                ForEach(programRows) { row in
                                    browserRow(row.channel, from: .search, now: context.date, matchedProgram: row.program)
                                }
                            }
                            .listRowBackground(IPTVPalette.surface)
                        }
                    }
                    .scrollContentBackground(.hidden)
                    .scrollDismissesKeyboard(.interactively)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .task(id: searchKey) { await search(searchKey) }
        .onAppear { liveSearchActive = !service.providers.isEmpty }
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



// MARK: - Channel playback

struct IPTVChannelDetailView: View {
    let service: IPTVService
    let channel: IPTVChannel
    let channelList: [IPTVChannel]
    @Environment(PlaybackCoordinator.self) private var playback
    @Environment(\.dismiss) private var dismiss
    @State private var tab = Build111LiveTVWatchTab.details
    @State private var hasOpenedGuide = false
    @State private var controlsVisible = true
    @State private var controlsTask: Task<Void, Never>?
    @State private var channelZapPeek: HayReelLiveTVPresentation.ChannelZapPeek?
    @State private var channelZapPeekProgress: Double = 0
    @State private var channelZapSettleTask: Task<Void, Never>?

    private var activeChannel: IPTVChannel {
        playback.currentLiveChannel ?? channel
    }

    private var liveZapRoute: [IPTVChannel] {
        playback.liveChannels.isEmpty ? channelList : playback.liveChannels
    }
    var body: some View {
        VStack(spacing: 0) {
            livePlayer
            Build111LiveTVWatchTabBar(tab: $tab)
            ZStack {
                Build111LiveTVWatchDetailsView(service: service, channel: activeChannel,
                    canPictureInPicture: true,
                    isPictureInPicturePossible: playback.isPictureInPictureAvailable,
                    onFullScreen: { playback.expand() },
                    onPictureInPicture: { playback.startPictureInPicture() })
                    .opacity(tab == .details ? 1 : 0)
                    .allowsHitTesting(tab == .details)
                    .accessibilityHidden(tab != .details)
                if hasOpenedGuide {
                    Build111LiveTVWatchGuide(service: service, activeChannel: activeChannel, onTune: play)
                        .opacity(tab == .guide ? 1 : 0)
                        .allowsHitTesting(tab == .guide)
                        .accessibilityHidden(tab != .guide)
                }
            }
        }
        .background(IPTVPalette.background)
        .onChange(of: tab) { _, tab in if tab == .guide { hasOpenedGuide = true } }
        // Falls back to the panel's per-channel guide when the XMLTV export has nothing for this channel.
        .task(id: activeChannel.id) { await service.loadShortGuide(for: activeChannel) }
        .task(id: channel.id) { play(channel) }
        // The mini player sits under this cover.
        .onChange(of: playback.presentation) { _, presentation in
            if presentation == .mini { dismiss() }
        }
        .onDisappear {
            controlsTask?.cancel()
            if playback.presentation == .inline { playback.minimize() }
        }
    }

    private var livePlayer: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let hud = HayReelLiveTVPresentation.watchHUD(
                channel: activeChannel,
                programs: service.programs(for: activeChannel),
                at: context.date)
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
                        if let next = HayReelLiveTVPresentation.nextPlayableChannel(
                            after: activeChannel,
                            in: playback.liveChannels.isEmpty ? channelList : playback.liveChannels
                        ) {
                            Button("Try another stream") { play(next) }
                                .buttonStyle(.borderedProminent)
                                .accessibilityIdentifier("iptv.live.tryAnother")
                            Button("Retry this channel") { play(activeChannel) }
                                .buttonStyle(.bordered)
                        } else {
                            Button("Retry") { play(activeChannel) }.buttonStyle(.borderedProminent)
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(24)
                    .background(.black.opacity(0.78))
                } else if case .failoverInProgress(let note)? =
                            HayReelLiveTVPresentation.TuneNotice.classify(playback.pictureInPictureMessage) {
                    Text(note)
                        .font(.caption2)
                        .foregroundStyle(.white)
                        .padding(8)
                        .background(.black.opacity(0.65))
                        .accessibilityIdentifier("iptv.live.failoverNote")
                }
                if controlsVisible {
                    VStack(spacing: 0) {
                        liveWatchHUD(hud)
                            .padding(.horizontal, 12)
                            .padding(.top, 12)
                            .padding(.trailing, 44)
                        Spacer()
                        ZStack {
                            Button { playback.session?.togglePlayPause(); showControls() } label: {
                                Image(systemName: playback.session?.isPlaying == true ? "pause.fill" : "play.fill")
                                    .font(.title2).frame(width: 54, height: 54).background(.white, in: Circle()).foregroundStyle(.black)
                            }
                            .accessibilityLabel(playback.session?.isPlaying == true ? "Pause" : "Play")

                            HStack {
                                if playback.liveChannels.count > 1 {
                                    Button {
                                        zapLiveChannel(offset: -1)
                                    } label: {
                                        Image(systemName: "backward.end.fill")
                                    }.accessibilityLabel("Previous channel")
                                    Button {
                                        zapLiveChannel(offset: 1)
                                    } label: {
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
                if let peek = channelZapPeek {
                    liveChannelZapPeekCard(peek, progress: max(channelZapPeekProgress, 0.55))
                        .padding(.horizontal, 16)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                        .allowsHitTesting(false)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
                Button { playback.close(); dismiss() } label: {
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
            .simultaneousGesture(channelZapGesture)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(hud.accessibilityLabel)
            .animation(.easeOut(duration: 0.16), value: channelZapPeek?.channelName)
        }
        .onChange(of: playback.session?.isPlaying) { _, _ in showControls() }
        .onAppear { showControls() }
        .onDisappear {
            channelZapSettleTask?.cancel()
            channelZapPeek = nil
            channelZapPeekProgress = 0
        }
    }

    private func liveChannelZapPeekCard(
        _ peek: HayReelLiveTVPresentation.ChannelZapPeek,
        progress: Double
    ) -> some View {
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
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.22))
                    Capsule()
                        .fill(.white)
                        .frame(width: max(4, geo.size.width * min(1, max(0, progress))))
                }
            }
            .frame(height: 3)
            .accessibilityHidden(true)
        }
        .padding(14)
        .frame(maxWidth: 320, alignment: .leading)
        .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(.white.opacity(0.18), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(peek.accessibilityLabel)
        .accessibilityIdentifier("iptv.live.zapPeek")
    }

    private func liveWatchHUD(_ hud: HayReelLiveTVPresentation.WatchHUD) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("LIVE")
                .font(.caption2.weight(.heavy))
                .tracking(0.8)
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.red, in: Capsule())
            Text(hud.channelName)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(1)
            Text(hud.subtitle)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(2)
            if let progress = hud.progress {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.25))
                        Capsule()
                            .fill(.white)
                            .frame(width: max(4, geo.size.width * progress))
                    }
                }
                .frame(height: 3)
                .accessibilityHidden(true)
            }
            if let upNext = hud.upNextCaption {
                Text(upNext)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
            }
            if let then = hud.thenCaption {
                Text(then)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityIdentifier("iptv.live.watchHUD")
    }

    private var channelZapGesture: some Gesture {
        DragGesture(minimumDistance: 24)
            .onChanged { value in
                guard abs(value.translation.height) > abs(value.translation.width) else {
                    clearChannelZapPeek(animated: false)
                    return
                }
                let translation = Double(value.translation.height)
                let progress = HayReelLiveTVPresentation.channelZapDragProgress(
                    translationY: translation)
                guard progress > 0.22 else {
                    clearChannelZapPeek(animated: false)
                    return
                }
                let offset = translation < 0 ? 1 : -1
                channelZapSettleTask?.cancel()
                channelZapPeekProgress = progress
                channelZapPeek = HayReelLiveTVPresentation.channelZapPeek(
                    offset: offset,
                    current: activeChannel,
                    channels: liveZapRoute,
                    programs: { service.programs(for: $0) },
                    at: .now)
            }
            .onEnded { value in
                guard abs(value.translation.height) > abs(value.translation.width) else {
                    clearChannelZapPeek(animated: true)
                    showControls()
                    return
                }
                guard let offset = HayReelLiveTVPresentation.channelZapOffset(
                    translationY: Double(value.translation.height)
                ) else {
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
        markActiveWatchedSoon()
        showControls()
        Task { @MainActor in
            await Task.yield()
            let tuned = playback.currentLiveChannel ?? before
            guard tuned.id != before.id || tuned.providerID != before.providerID else {
                clearChannelZapPeek(animated: true)
                return
            }
            presentChannelZapSettle(
                HayReelLiveTVPresentation.channelZapSettledPeek(
                    channel: tuned,
                    programs: service.programs(for: tuned),
                    direction: direction,
                    at: .now))
        }
    }

    private func presentChannelZapSettle(_ peek: HayReelLiveTVPresentation.ChannelZapPeek) {
        channelZapSettleTask?.cancel()
        withAnimation(.easeOut(duration: 0.16)) {
            channelZapPeek = peek
            channelZapPeekProgress = 1
        }
        channelZapSettleTask = Task { @MainActor in
            try? await Task.sleep(
                for: .seconds(HayReelLiveTVPresentation.channelZapSettleSeconds))
            guard !Task.isCancelled else { return }
            clearChannelZapPeek(animated: true)
        }
    }

    private func clearChannelZapPeek(animated: Bool) {
        channelZapSettleTask?.cancel()
        if animated {
            withAnimation(.easeIn(duration: 0.18)) {
                channelZapPeek = nil
                channelZapPeekProgress = 0
            }
        } else {
            channelZapPeek = nil
            channelZapPeekProgress = 0
        }
    }

    private func play(_ value: IPTVChannel) {
        // Favorites can span providers; the embedded guide must show the provider that
        // actually supplies this exact channel, not a same-name stream on another feed.
        if service.selectedProviderID != value.providerID { service.selectProvider(id: value.providerID) }
        service.markWatched(value)
        let context = LiveTVPlaybackContext.channels(for: value, route: channelList,
                                                     providerChannels: service.visibleChannels)
        // On startup failure, advance within this route (guide/list/favorites order).
        playback.startLive(channel: value, channels: context, inline: true, autoFailover: true)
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
