import SwiftUI

/// Focus-first Live TV guide for Apple TV. Reimplements guide browsing behavior
/// (categories, timeline grid, favorites rail, search, jump-to-now, channel tune/zap)
/// against shared `IPTVChannel` / `EPGProgram` / `IPTVGuide*` domain types — no Silo or fork UI.
struct HayReelLiveTVGuideView: View {
    @Environment(HayReelSession.self) private var session
    @State private var focusedChannelID: String?
    /// Inspected guide programme (upcoming / earlier). Nil keeps the channel NOW dock.
    @State private var selectedProgramID: String?
    @State private var now = Date.now
    /// Manual timeline center. `nil` follows the live clock (auto-rebuild + Jump to Now).
    @State private var timelineAnchor: Date?
    @State private var timeline: IPTVGuideTimeline = IPTVGuideTimeline(
        now: .now,
        timeZone: .current,
        pointsPerMinute: HayReelTheme.guidePointsPerMinute
    )
    @State private var searchText = ""
    @State private var guideMode = HayReelLiveTVPresentation.initialGuideMode
    @State private var channelZapPeek: HayReelLiveTVPresentation.ChannelZapPeek?
    @State private var channelZapPeekProgress: Double = 0
    @State private var channelZapSettleTask: Task<Void, Never>?
    @State private var showsChannelNumberPad = false
    @State private var showsCategoryPicker = false
    @FocusState private var searchFocused: Bool
    @FocusState private var focusedListChannelID: String?

    private let clock = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    private var followsLiveClock: Bool {
        HayReelLiveTVPresentation.guideTimelineFollowsLiveClock(anchor: timelineAnchor)
    }

    private var selectedTimelinePreset: HayReelLiveTVPresentation.GuideTimelinePreset? {
        HayReelLiveTVPresentation.guideTimelineSelectedPreset(anchor: timelineAnchor, now: now)
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            VStack(alignment: .leading, spacing: 0) {
                header
                favoritesRail
                recentsRail
                categoryStrip
                searchRow
                guideBody
                focusDock
                zapBar
            }

            if let channelZapPeek {
                HayReelChannelZapPeekCard(
                    peek: channelZapPeek,
                    progress: max(channelZapPeekProgress, 0.55)
                )
                .padding(.top, 36)
                .padding(.trailing, 60)
                .transition(.opacity.combined(with: .move(edge: .top)))
                .allowsHitTesting(false)
            }

            if showsChannelNumberPad {
                HayReelChannelNumberPadOverlay(
                    channels: session.channels,
                    onTune: { channel in
                        focusedChannelID = channel.id
                        session.tune(to: channel)
                    },
                    onClose: { showsChannelNumberPad = false }
                )
                .transition(.opacity)
                .zIndex(20)
            }

            if showsCategoryPicker {
                HayReelLiveTVCategoryPickerOverlay(
                    categories: session.categories,
                    channels: session.channels,
                    favoriteIDs: session.favoriteChannelIDs,
                    selected: session.guideCategory,
                    onSelect: { choice in
                        session.setGuideFavoritesOnly(false)
                        session.setGuideRecentsOnly(false)
                        session.setGuideCategory(choice)
                    },
                    onClose: { showsCategoryPicker = false }
                )
                .transition(.opacity)
                .zIndex(21)
            }
        }
        .animation(.easeOut(duration: 0.16), value: channelZapPeek?.channelName)
        .animation(.easeOut(duration: 0.18), value: showsChannelNumberPad)
        .animation(.easeOut(duration: 0.18), value: showsCategoryPicker)
        .background(HayReelBackdrop())
        .navigationTitle("Live TV")
        .onReceive(clock) { date in
            now = date
            // Only auto-rebuild when following live time — manual Earlier/Later/Tonight windows stay put.
            if followsLiveClock, timeline.needsRebuild(at: date) {
                rebuildTimeline(around: date)
            }
        }
        .onAppear {
            if focusedChannelID == nil {
                focusedChannelID = session.visibleChannels.first?.id
                    ?? session.recentChannels.first?.id
            }
            searchText = session.guideQuery
        }
        .onDisappear {
            clearChannelZapPeek(animated: false)
        }
        .onChange(of: session.guideJumpSerial) { _, _ in
            applyGuideJump()
        }
        .onChange(of: searchText) { _, value in
            session.setGuideQuery(value)
        }
        .onChange(of: focusedListChannelID) { _, channelID in
            if let channelID {
                focusedChannelID = channelID
            }
        }
        .onChange(of: focusedChannelID) { _, _ in
            // Changing channel focus drops a programme peek that no longer belongs.
            if let selectedProgramID,
               let channel = focusedGuideChannel,
               !session.programs(for: channel).contains(where: { $0.id == selectedProgramID }) {
                self.selectedProgramID = nil
            }
        }
        .onChange(of: guideMode) { _, mode in
            selectedProgramID = nil
            if mode == .list, let focusedChannelID {
                focusedListChannelID = focusedChannelID
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Guide")
                        .font(.largeTitle.weight(.bold))
                        .foregroundStyle(HayReelTheme.textPrimary)
                    Text(session.usingPreviewCatalog
                         ? "Preview channels — focus a row to tune (AetherEngine). Up/Down zaps while playing."
                         : "\(session.visibleChannels.count) channels · \(guideMode.rawValue)")
                        .font(.callout)
                        .foregroundStyle(HayReelTheme.textSecondary)
                    Text(
                        HayReelLiveTVPresentation.guideTimelineWindowCaption(
                            start: timeline.start,
                            end: timeline.end,
                            followsLive: followsLiveClock,
                            now: now
                        )
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(followsLiveClock ? HayReelTheme.live : HayReelTheme.highlight)
                    .accessibilityIdentifier("hayreel.live.guide.timelineCaption")
                }
                Spacer()
                guideModePicker
                Button {
                    showsChannelNumberPad = true
                } label: {
                    Label(HayReelLiveTVPresentation.channelNumberPadTitle, systemImage: "number")
                        .font(.headline)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Enter channel number")
                .accessibilityIdentifier("hayreel.live.guide.channelPad")
                Button {
                    jumpGuideToLiveNow()
                } label: {
                    Label("Jump to Now", systemImage: "location.fill")
                        .font(.headline)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("hayreel.live.guide.jumpNow")
                Text(now.formatted(date: .omitted, time: .shortened))
                    .font(.title2.monospacedDigit())
                    .foregroundStyle(HayReelTheme.accent)
            }
            timelineNavigationStrip
        }
        .padding(.horizontal, 60)
        .padding(.top, 28)
        .padding(.bottom, 12)
        .focusSection()
    }

    private var timelineNavigationStrip: some View {
        HStack(spacing: 14) {
            Button {
                shiftTimeline(byHours: -2)
            } label: {
                Label(
                    HayReelLiveTVPresentation.guideEarlierButtonTitle,
                    systemImage: "chevron.left"
                )
                .font(.headline)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            .buttonStyle(.card)
            .accessibilityLabel(
                HayReelLiveTVPresentation.guideTimelineShiftAccessibilityLabel(hours: -2)
            )
            .accessibilityIdentifier("hayreel.live.guide.earlier")

            ForEach(HayReelLiveTVPresentation.GuideTimelinePreset.allCases) { preset in
                Button {
                    applyTimelinePreset(preset)
                } label: {
                    Text(preset.rawValue)
                        .font(.headline)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.card)
                .tint(selectedTimelinePreset == preset ? HayReelTheme.accent : HayReelTheme.textSecondary)
                .accessibilityIdentifier("hayreel.live.guide.preset.\(preset.rawValue.lowercased())")
            }

            Button {
                shiftTimeline(byHours: 2)
            } label: {
                Label(
                    HayReelLiveTVPresentation.guideLaterButtonTitle,
                    systemImage: "chevron.right"
                )
                .font(.headline)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            .buttonStyle(.card)
            .accessibilityLabel(
                HayReelLiveTVPresentation.guideTimelineShiftAccessibilityLabel(hours: 2)
            )
            .accessibilityIdentifier("hayreel.live.guide.later")

            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hayreel.live.guide.timelineNav")
    }

    private var guideModePicker: some View {
        HStack(spacing: 12) {
            ForEach(LiveTVGuideMode.allCases) { mode in
                Button {
                    guideMode = mode
                } label: {
                    Label(
                        mode.rawValue,
                        systemImage: mode == .list ? "list.bullet" : "rectangle.split.3x1"
                    )
                    .font(.headline)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                }
                .buttonStyle(.card)
                .tint(guideMode == mode ? HayReelTheme.accent : HayReelTheme.textSecondary)
                .accessibilityIdentifier("hayreel.live.guideMode.\(mode.rawValue.lowercased())")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hayreel.live.guideMode")
    }

    @ViewBuilder
    private var favoritesRail: some View {
        if !session.favoriteChannels.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(HayReelLiveTVPresentation.guideFavoritesRailEyebrow)
                    .font(.headline)
                    .foregroundStyle(HayReelTheme.accent)
                    .padding(.horizontal, 60)
                ScrollView(.horizontal) {
                    HStack(spacing: 16) {
                        ForEach(session.favoriteChannels.prefix(20)) { channel in
                            let cue = HayReelLiveTVPresentation.guideNowCue(
                                programs: session.programs(for: channel), at: now)
                            Button {
                                focusedChannelID = channel.id
                                session.tune(to: channel)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 8) {
                                        Text(channel.number.map { "#\($0)" } ?? "LIVE")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(HayReelTheme.live)
                                        Image(systemName: "star.fill")
                                            .font(.caption2)
                                            .foregroundStyle(HayReelTheme.highlight)
                                    }
                                    Text(channel.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(HayReelTheme.textPrimary)
                                        .lineLimit(1)
                                    if let current = cue.current {
                                        Text(
                                            HayReelLiveTVPresentation.nowCaption(
                                                title: current.title,
                                                remaining: cue.remaining(at: now)
                                            )
                                        )
                                        .font(.caption)
                                        .foregroundStyle(HayReelTheme.textSecondary)
                                        .lineLimit(1)
                                        if let progress = cue.progress(at: now) {
                                            ProgressView(value: progress)
                                                .tint(HayReelTheme.live)
                                        }
                                    }
                                    if let upNext = cue.upNextCaption {
                                        Text(upNext)
                                            .font(.caption2)
                                            .foregroundStyle(HayReelTheme.accent)
                                            .lineLimit(1)
                                    }
                                    if let then = cue.thenCaption {
                                        Text(then)
                                            .font(.caption2)
                                            .foregroundStyle(HayReelTheme.textSecondary)
                                            .lineLimit(1)
                                    }
                                }
                                .padding(.horizontal, 18)
                                .padding(.vertical, 12)
                                .frame(width: 240, alignment: .leading)
                                .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(.card)
                            .accessibilityLabel(
                                HayReelLiveTVPresentation.guideQuickTuneAccessibility(
                                    channelName: channel.name,
                                    cue: cue,
                                    at: now,
                                    railEyebrow: HayReelLiveTVPresentation.guideFavoritesRailEyebrow
                                )
                            )
                        }
                    }
                    .padding(.horizontal, 60)
                    .padding(.vertical, 6)
                }
            }
            .padding(.bottom, 8)
            .focusSection()
        }
    }

    @ViewBuilder
    private var recentsRail: some View {
        let recents = HayReelLiveTVPresentation.guideRecentChannels(
            orderedIDs: session.recentChannelIDs,
            from: session.channels
        )
        if !recents.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(HayReelLiveTVPresentation.guideRecentsRailEyebrow)
                    .font(.headline)
                    .foregroundStyle(HayReelTheme.accent)
                    .padding(.horizontal, 60)
                ScrollView(.horizontal) {
                    HStack(spacing: 16) {
                        ForEach(recents) { channel in
                            let cue = HayReelLiveTVPresentation.guideNowCue(
                                programs: session.programs(for: channel), at: now)
                            Button {
                                focusedChannelID = channel.id
                                session.tune(to: channel)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 8) {
                                        Text(channel.number.map { "#\($0)" } ?? "LIVE")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(HayReelTheme.live)
                                        Image(systemName: "clock.arrow.circlepath")
                                            .font(.caption2)
                                            .foregroundStyle(HayReelTheme.accent)
                                    }
                                    Text(channel.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(HayReelTheme.textPrimary)
                                        .lineLimit(1)
                                    if let current = cue.current {
                                        Text(
                                            HayReelLiveTVPresentation.nowCaption(
                                                title: current.title,
                                                remaining: cue.remaining(at: now)
                                            )
                                        )
                                        .font(.caption)
                                        .foregroundStyle(HayReelTheme.textSecondary)
                                        .lineLimit(1)
                                        if let progress = cue.progress(at: now) {
                                            ProgressView(value: progress)
                                                .tint(HayReelTheme.live)
                                        }
                                    }
                                    if let upNext = cue.upNextCaption {
                                        Text(upNext)
                                            .font(.caption2)
                                            .foregroundStyle(HayReelTheme.accent)
                                            .lineLimit(1)
                                    }
                                    if let then = cue.thenCaption {
                                        Text(then)
                                            .font(.caption2)
                                            .foregroundStyle(HayReelTheme.textSecondary)
                                            .lineLimit(1)
                                    }
                                }
                                .padding(.horizontal, 18)
                                .padding(.vertical, 12)
                                .frame(width: 240, alignment: .leading)
                                .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(.card)
                            .accessibilityLabel(
                                HayReelLiveTVPresentation.guideQuickTuneAccessibility(
                                    channelName: channel.name,
                                    cue: cue,
                                    at: now,
                                    railEyebrow: HayReelLiveTVPresentation.guideRecentsRailEyebrow
                                )
                            )
                        }
                    }
                    .padding(.horizontal, 60)
                    .padding(.vertical, 6)
                }
            }
            .padding(.bottom, 8)
            .focusSection()
            .accessibilityIdentifier("hayreel.live.guide.recents")
        }
    }

    private var categoryStrip: some View {
        let frequent = HayReelLiveTVPresentation.frequentCategoryNames(
            categories: session.categories,
            channels: session.channels,
            favoriteIDs: session.favoriteChannelIDs
        )
        return ScrollView(.horizontal) {
            HStack(spacing: 16) {
                categoryChip(
                    title: "All",
                    selected: session.guideCategory == nil
                        && !session.guideFavoritesOnly
                        && !session.guideRecentsOnly
                ) {
                    session.setGuideFavoritesOnly(false)
                    session.setGuideRecentsOnly(false)
                    session.setGuideCategory(nil)
                }
                categoryChip(
                    title: "Favorites",
                    selected: session.guideFavoritesOnly
                ) {
                    session.setGuideFavoritesOnly(!session.guideFavoritesOnly)
                }
                categoryChip(
                    title: "Recents",
                    selected: session.guideRecentsOnly
                ) {
                    session.setGuideRecentsOnly(!session.guideRecentsOnly)
                }
                Button {
                    showsCategoryPicker = true
                } label: {
                    Label(
                        HayReelLiveTVPresentation.categoriesButtonTitle(
                            selected: session.guideCategory
                        ),
                        systemImage: HayReelLiveTVPresentation.categoriesButtonSystemImage(
                            hasSelection: session.guideCategory != nil
                        )
                    )
                    .font(.headline)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                }
                .buttonStyle(.card)
                .tint(
                    session.guideCategory != nil
                        ? HayReelTheme.accent
                        : HayReelTheme.textSecondary
                )
                .accessibilityLabel(
                    HayReelLiveTVPresentation.categoriesButtonAccessibilityLabel(
                        selected: session.guideCategory
                    )
                )
                .accessibilityIdentifier("hayreel.live.guide.categories")

                ForEach(frequent, id: \.self) { name in
                    if session.guideCategory != name {
                        categoryChip(
                            title: name,
                            selected: false
                        ) {
                            session.setGuideFavoritesOnly(false)
                            session.setGuideRecentsOnly(false)
                            session.setGuideCategory(name)
                        }
                    }
                }
            }
            .padding(.horizontal, 60)
            .padding(.vertical, 8)
        }
        .focusSection()
        .accessibilityIdentifier("hayreel.live.guide.categoryStrip")
    }

    private var searchRow: some View {
        HStack(spacing: 16) {
            TextField("Search channels", text: $searchText)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            if !searchText.isEmpty {
                Button("Clear") {
                    searchText = ""
                    session.setGuideQuery("")
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(.horizontal, 60)
        .padding(.bottom, 10)
        .focusSection()
    }

    private func categoryChip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
        }
        .buttonStyle(.card)
        .tint(selected ? HayReelTheme.accent : HayReelTheme.textSecondary)
    }

    private var guideBody: some View {
        GeometryReader { geo in
            if session.visibleChannels.isEmpty {
                emptyGuide
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if guideMode == .list {
                guideListBody
            } else {
                ScrollViewReader { proxy in
                    ScrollView([.vertical, .horizontal]) {
                        HStack(alignment: .top, spacing: 0) {
                            channelColumn
                            programGrid(viewportWidth: max(0, geo.size.width - HayReelTheme.guideChannelWidth))
                        }
                    }
                    .focusSection()
                    .onChange(of: session.guideJumpSerial) { _, _ in
                        performScrollJump(using: proxy)
                    }
                    .onAppear {
                        if session.guideJumpSerial > 0 {
                            performScrollJump(using: proxy)
                        }
                    }
                }
            }
        }
    }

    private var guideListBody: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(spacing: 12) {
                    ForEach(session.visibleChannels) { channel in
                        let row = HayReelLiveTVPresentation.guideListRow(
                            channel: channel,
                            programs: session.programs(for: channel),
                            at: now
                        )
                        HayReelGuideListRow(
                            row: row,
                            isFavorite: session.isFavorite(channel),
                            isFocused: focusedChannelID == channel.id,
                            onWatch: { session.tune(to: channel) },
                            onFocus: { focusedChannelID = channel.id },
                            onToggleFavorite: { session.toggleFavorite(channel) }
                        )
                        .focused($focusedListChannelID, equals: channel.id)
                        .id(listScrollID(channel.id))
                    }
                }
                .padding(.horizontal, 60)
                .padding(.vertical, 8)
            }
            .focusSection()
            .onChange(of: session.guideJumpSerial) { _, _ in
                performListScrollJump(using: proxy)
            }
            .onAppear {
                if session.guideJumpSerial > 0 {
                    performListScrollJump(using: proxy)
                }
            }
        }
    }

    private var emptyGuide: some View {
        VStack(spacing: 16) {
            Image(systemName: session.guideFavoritesOnly || session.guideRecentsOnly || !session.guideQuery.isEmpty ? "magnifyingglass" : "tv")
                .font(.largeTitle)
                .foregroundStyle(HayReelTheme.accent)
            Text(emptyGuideMessage)
                .font(.title3)
                .foregroundStyle(HayReelTheme.textSecondary)
                .multilineTextAlignment(.center)
            if session.guideFavoritesOnly
                || session.guideRecentsOnly
                || !session.guideQuery.isEmpty
                || session.guideCategory != nil
            {
                Button("Clear Filters") {
                    searchText = ""
                    session.clearGuideFilters()
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(60)
        .focusSection()
    }

    private var emptyGuideMessage: String {
        if !session.guideQuery.isEmpty {
            return "No channels match “\(session.guideQuery)”."
        }
        if session.guideFavoritesOnly {
            return "No favorite channels yet. Star a channel from the guide or zap bar."
        }
        if session.guideRecentsOnly {
            return "No recently watched channels yet. Tune a channel to build Recents."
        }
        return "No channels in this category."
    }

    private var channelColumn: some View {
        VStack(spacing: 0) {
            Color.clear.frame(width: HayReelTheme.guideChannelWidth, height: 44)
            ForEach(Array(session.visibleChannels.enumerated()), id: \.element.id) { _, channel in
                channelLabel(channel)
                    .id(channelScrollID(channel.id))
            }
        }
    }

    private func channelLabel(_ channel: IPTVChannel) -> some View {
        let focused = focusedChannelID == channel.id
        let cue = HayReelLiveTVPresentation.guideNowCue(
            programs: session.programs(for: channel), at: now)
        let caption = cue.current.map {
            HayReelLiveTVPresentation.nowCaption(
                title: $0.title,
                remaining: cue.remaining(at: now)
            )
        }
        return Button {
            session.tune(to: channel)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(channel.number ?? "—")
                            .font(.caption.monospacedDigit().weight(.bold))
                            .foregroundStyle(HayReelTheme.accent)
                        if session.isFavorite(channel) {
                            Image(systemName: "star.fill")
                                .foregroundStyle(HayReelTheme.highlight)
                                .font(.caption2)
                        }
                    }
                    Text(channel.name)
                        .font(.headline)
                        .foregroundStyle(HayReelTheme.textPrimary)
                        .lineLimit(1)
                    if let caption {
                        Text(caption)
                            .font(.caption2)
                            .foregroundStyle(HayReelTheme.live)
                            .lineLimit(1)
                        if let progress = cue.progress(at: now) {
                            ProgressView(value: progress)
                                .tint(HayReelTheme.live)
                                .frame(maxWidth: 140)
                        }
                    }
                    if let upNext = cue.upNextCaption {
                        Text(upNext)
                            .font(.caption2)
                            .foregroundStyle(HayReelTheme.textSecondary)
                            .lineLimit(1)
                    }
                    if let then = cue.thenCaption {
                        Text(then)
                            .font(.caption2)
                            .foregroundStyle(HayReelTheme.textSecondary.opacity(0.85))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(width: HayReelTheme.guideChannelWidth, height: HayReelTheme.guideRowHeight, alignment: .leading)
            .background(
                focused ? HayReelTheme.surfaceElevated : HayReelTheme.surface.opacity(0.85),
                in: Rectangle()
            )
            .overlay(alignment: .trailing) {
                Rectangle()
                    .fill(HayReelTheme.border)
                    .frame(width: 1)
            }
        }
        .buttonStyle(.plain)
        .focusedValue(\.hayReelFocusedChannelID, channel.id)
        .preference(key: HayReelFocusedChannelKey.self, value: focused ? channel.id : nil)
        .scaleEffect(focused ? 1.02 : 1)
        .accessibilityLabel(channelColumnAccessibility(channel: channel, cue: cue))
    }

    private func channelColumnAccessibility(
        channel: IPTVChannel,
        cue: HayReelLiveTVPresentation.GuideNowCue
    ) -> String {
        var parts: [String] = []
        if let number = channel.number {
            parts.append("Channel \(number)")
        }
        parts.append(channel.name)
        if session.isFavorite(channel) {
            parts.append("Favorite")
        }
        if let current = cue.current {
            let remaining = cue.remaining(at: now).map { " · \($0)" } ?? ""
            parts.append("On now \(current.title)\(remaining)")
        }
        if let upNext = cue.upNextCaption {
            parts.append(upNext)
        }
        if let then = cue.thenCaption {
            parts.append(then)
        }
        return parts.joined(separator: ". ")
    }

    private func programGrid(viewportWidth: CGFloat) -> some View {
        let width = max(timeline.width, viewportWidth)
        return VStack(spacing: 0) {
            timelineHeader(width: width)
            ForEach(session.visibleChannels) { channel in
                HayReelGuideRow(
                    channel: channel,
                    programs: session.programs(for: channel),
                    timeline: timeline,
                    now: now,
                    isFocused: focusedChannelID == channel.id,
                    selectedProgramID: focusedChannelID == channel.id ? selectedProgramID : nil,
                    onSelectProgram: { program in
                        selectGuideProgram(program, on: channel)
                    },
                    onTune: { session.tune(to: channel) },
                    onFocus: { focusedChannelID = channel.id },
                    onToggleFavorite: { session.toggleFavorite(channel) }
                )
                .id(rowScrollID(channel.id))
            }
        }
        .frame(width: width, alignment: .leading)
        .onPreferenceChange(HayReelFocusedChannelKey.self) { value in
            if let value { focusedChannelID = value }
        }
    }

    private func timelineHeader(width: CGFloat) -> some View {
        let scrollCenter = timelineAnchor ?? now
        return ZStack(alignment: .leading) {
            Rectangle()
                .fill(HayReelTheme.surface.opacity(0.9))
                .frame(width: width, height: 44)
            ForEach(timeline.ticks) { tick in
                Text(tick.date.formatted(date: .omitted, time: .shortened))
                    .font(.caption.weight(tick.isHour ? .bold : .regular))
                    .foregroundStyle(tick.isHour ? HayReelTheme.textPrimary : HayReelTheme.textSecondary)
                    .offset(x: timeline.x(for: tick.date) + 6)
            }
            if timeline.interval.contains(now) {
                nowNeedle(height: 44)
            }
            Color.clear
                .frame(width: 1, height: 1)
                .id(Self.nowLeadingID)
                .offset(x: timeline.scrollOffset(showing: scrollCenter))
        }
        .frame(width: width, height: 44, alignment: .leading)
        .clipped()
    }

    private func nowNeedle(height: CGFloat) -> some View {
        Rectangle()
            .fill(HayReelTheme.live)
            .frame(width: 2, height: height)
            .offset(x: timeline.x(for: now))
    }

    private var focusedGuideChannel: IPTVChannel? {
        session.visibleChannels.first { $0.id == focusedChannelID }
            ?? session.channels.first { $0.id == focusedChannelID }
    }

    @ViewBuilder
    private var focusDock: some View {
        if let channel = focusedGuideChannel {
            let programs = session.programs(for: channel)
            if let programID = selectedProgramID,
               let program = programs.first(where: { $0.id == programID }) {
                let detail = HayReelLiveTVPresentation.guideProgramDetail(
                    channel: channel,
                    program: program,
                    at: now
                )
                HayReelGuideProgramDock(
                    detail: detail,
                    isFavorite: session.isFavorite(channel),
                    canRemind: HayReelLiveTVPresentation.canRemindProgramme(program, at: now),
                    isReminded: session.hasProgrammeReminder(
                        channelID: channel.id, programID: program.id),
                    onPrimary: {
                        selectedProgramID = nil
                        session.tune(to: channel)
                    },
                    onFavorite: { session.toggleFavorite(channel) },
                    onRemind: {
                        _ = session.toggleProgrammeReminder(
                            channel: channel, program: program, now: now)
                    },
                    onClear: { selectedProgramID = nil }
                )
                .padding(.horizontal, 60)
                .padding(.top, 10)
                .padding(.bottom, 4)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            } else {
                let detail = HayReelLiveTVPresentation.guideFocusDetail(
                    channel: channel,
                    programs: programs,
                    at: now
                )
                HayReelGuideFocusDock(
                    detail: detail,
                    isFavorite: session.isFavorite(channel),
                    onWatch: { session.tune(to: channel) },
                    onFavorite: { session.toggleFavorite(channel) },
                    onOpenChannels: {
                        session.openLiveTV(
                            mode: .channels,
                            channelID: channel.id,
                            jumpToNow: false,
                            category: channel.category.isEmpty ? nil : channel.category
                        )
                    }
                )
                .padding(.horizontal, 60)
                .padding(.top, 10)
                .padding(.bottom, 4)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
    }

    /// Current programme cells tune immediately; upcoming / earlier open the programme dock.
    private func selectGuideProgram(_ program: EPGProgram, on channel: IPTVChannel) {
        focusedChannelID = channel.id
        if HayReelLiveTVPresentation.guideCellTunesOnSelect(program, at: now) {
            selectedProgramID = nil
            session.tune(to: channel)
        } else {
            selectedProgramID = program.id
        }
    }

    private var zapBar: some View {
        let focused = focusedGuideChannel
        let last = session.lastChannel
        return HayReelChannelZapBar(
            channel: focused,
            program: focused.flatMap { session.currentProgram(for: $0, at: now) },
            isFavorite: focused.map(session.isFavorite) ?? false,
            lastChannelName: last?.name,
            canSwapLastChannel: session.canSwapLastChannel,
            onPrevious: { performGuideZap(offset: -1) },
            onTune: {
                if let channel = focused {
                    session.tune(to: channel)
                }
            },
            onNext: { performGuideZap(offset: 1) },
            onFavorite: {
                if let channel = focused {
                    session.toggleFavorite(channel)
                }
            },
            onLastChannel: { performGuideLastChannel() }
        )
        .padding(.horizontal, 60)
        .padding(.vertical, 18)
        .background(HayReelTheme.surface.opacity(0.95))
        .focusSection()
    }

    /// Guide Last swaps to the stored partner and briefly shows the settle card.
    private func performGuideLastChannel() {
        guard session.swapToLastChannel() else {
            clearChannelZapPeek(animated: true)
            return
        }
        guard let channel = session.activeLiveChannel else {
            clearChannelZapPeek(animated: true)
            return
        }
        focusedChannelID = channel.id
        let programs = session.liveSurfacePrograms(for: channel)
        let peek = HayReelLiveTVPresentation.lastChannelPeek(
            channel: channel,
            programs: programs.isEmpty ? session.programs(for: channel) : programs,
            at: now
        )
        presentChannelZapSettle(peek)
    }

    /// Guide Prev/Next zaps into live watch and briefly shows the settled channel card.
    private func performGuideZap(offset: Int) {
        guard offset == -1 || offset == 1 else { return }
        let direction = HayReelLiveTVPresentation.ChannelZapPeek.Direction(offset: offset)
        session.zap(offset: offset)
        guard let channel = session.activeLiveChannel else {
            clearChannelZapPeek(animated: true)
            return
        }
        focusedChannelID = channel.id
        let programs = session.liveSurfacePrograms(for: channel)
        let peek = HayReelLiveTVPresentation.channelZapSettledPeek(
            channel: channel,
            programs: programs.isEmpty ? session.programs(for: channel) : programs,
            direction: direction,
            at: now
        )
        presentChannelZapSettle(peek)
    }

    private func presentChannelZapSettle(_ peek: HayReelLiveTVPresentation.ChannelZapPeek) {
        channelZapSettleTask?.cancel()
        withAnimation(.easeOut(duration: 0.16)) {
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
        channelZapSettleTask = nil
        if animated {
            withAnimation(.easeOut(duration: 0.16)) {
                channelZapPeek = nil
                channelZapPeekProgress = 0
            }
        } else {
            channelZapPeek = nil
            channelZapPeekProgress = 0
        }
    }

    private func applyGuideJump() {
        selectedProgramID = nil
        timelineAnchor = nil
        rebuildTimeline(around: now)
        if let channelID = session.guideJumpChannelID,
           session.visibleChannels.contains(where: { $0.id == channelID }) {
            focusedChannelID = channelID
        } else if focusedChannelID == nil {
            focusedChannelID = session.visibleChannels.first?.id
        }
    }

    private func jumpGuideToLiveNow() {
        timelineAnchor = nil
        session.requestGuideJumpToNow(
            channelID: focusedChannelID ?? session.recentChannelIDs.first
        )
    }

    private func shiftTimeline(byHours hours: Int) {
        selectedProgramID = nil
        timelineAnchor = HayReelLiveTVPresentation.guideTimelineAnchor(
            shiftingCurrent: timelineAnchor,
            byHours: hours,
            now: now
        )
        rebuildTimeline(around: timelineAnchor ?? now)
    }

    private func applyTimelinePreset(
        _ preset: HayReelLiveTVPresentation.GuideTimelinePreset
    ) {
        selectedProgramID = nil
        timelineAnchor = HayReelLiveTVPresentation.guideTimelinePresetAnchor(
            preset, now: now)
        if preset == .liveNow {
            session.requestGuideJumpToNow(
                channelID: focusedChannelID ?? session.recentChannelIDs.first
            )
            return
        }
        rebuildTimeline(around: timelineAnchor ?? now)
    }

    private func rebuildTimeline(around center: Date) {
        timeline = IPTVGuideTimeline(
            now: center,
            timeZone: .current,
            pointsPerMinute: HayReelTheme.guidePointsPerMinute
        )
    }

    private func performScrollJump(using proxy: ScrollViewProxy) {
        applyGuideJump()
        let channelID = session.guideJumpChannelID ?? focusedChannelID
        DispatchQueue.main.async {
            withAnimation(.easeInOut(duration: 0.35)) {
                proxy.scrollTo(Self.nowLeadingID, anchor: .leading)
                if let channelID {
                    proxy.scrollTo(channelScrollID(channelID), anchor: .center)
                }
            }
            session.consumeGuideJump()
        }
    }

    private func performListScrollJump(using proxy: ScrollViewProxy) {
        applyGuideJump()
        let channelID = session.guideJumpChannelID ?? focusedChannelID
        if let channelID {
            focusedListChannelID = channelID
        }
        DispatchQueue.main.async {
            withAnimation(.easeInOut(duration: 0.35)) {
                if let channelID {
                    proxy.scrollTo(listScrollID(channelID), anchor: .center)
                }
            }
            session.consumeGuideJump()
        }
    }

    private static let nowLeadingID = "hayreel.guide.now.leading"

    private func channelScrollID(_ channelID: String) -> String {
        "hayreel.guide.channel.\(channelID)"
    }

    private func rowScrollID(_ channelID: String) -> String {
        "hayreel.guide.row.\(channelID)"
    }

    private func listScrollID(_ channelID: String) -> String {
        "hayreel.guide.list.\(channelID)"
    }
}

private struct HayReelFocusedChannelKey: PreferenceKey {
    static var defaultValue: String?
    static func reduce(value: inout String?, nextValue: () -> String?) {
        if let next = nextValue() { value = next }
    }
}

private struct HayReelFocusedChannelIDKey: FocusedValueKey {
    typealias Value = String
}

extension FocusedValues {
    var hayReelFocusedChannelID: String? {
        get { self[HayReelFocusedChannelIDKey.self] }
        set { self[HayReelFocusedChannelIDKey.self] = newValue }
    }
}
