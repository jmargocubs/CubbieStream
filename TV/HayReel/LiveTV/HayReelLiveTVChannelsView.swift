import SwiftUI

/// Lazy Channels / Favorites browser for Apple TV. Paged over `IPTVGuideCatalog` + `IPTVGuidePager`.
struct HayReelLiveTVChannelsView: View {
    @Environment(HayReelSession.self) private var session
    let favoritesOnly: Bool

    @State private var pager = IPTVGuidePager()
    @State private var pagerTick = 0
    @State private var now = Date.now
    @State private var focusedChannelID: String?
    /// Skim the list to Recently Watched order (intersects Favorites / category when active).
    @State private var recentsOnly = false
    @State private var showsChannelNumberPad = false
    @State private var showsCategoryPicker = false

    private let clock = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    private var baseRows: [IPTVChannel] {
        IPTVGuideCatalog(channels: session.channels, providerID: session.channels.first?.providerID)
            .rows(
                category: session.guideCategory,
                favoritesOnly: favoritesOnly,
                favoriteIDs: session.favoriteChannelIDs
            )
    }

    private var rows: [IPTVChannel] {
        HayReelLiveTVPresentation.channelsBrowseRows(
            baseRows: baseRows,
            orderedRecentIDs: session.recentChannelIDs,
            recentsOnly: recentsOnly
        )
    }

    private var recentRailChannels: [IPTVChannel] {
        HayReelLiveTVPresentation.guideRecentChannels(
            orderedIDs: session.recentChannelIDs,
            from: session.channels
        )
    }

    private var visibleRows: [IPTVChannel] {
        let _ = pagerTick
        return Array(rows.prefix(pager.visibleCount(total: rows.count)))
    }

    var body: some View {
        ZStack {
            VStack(alignment: .leading, spacing: 0) {
                header
                recentsRail
                categoryStrip
                channelBody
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
                        recentsOnly = false
                        session.setGuideCategory(choice)
                    },
                    onClose: { showsCategoryPicker = false }
                )
                .transition(.opacity)
                .zIndex(21)
            }
        }
        .animation(.easeOut(duration: 0.18), value: showsChannelNumberPad)
        .animation(.easeOut(duration: 0.18), value: showsCategoryPicker)
        .onReceive(clock) { now = $0 }
        .onChange(of: session.guideCategory) { _, _ in
            pager.reset()
        }
        .onChange(of: favoritesOnly) { _, _ in
            recentsOnly = false
            pager.reset()
        }
        .onChange(of: recentsOnly) { _, _ in
            pager.reset()
            focusedChannelID = rows.first?.id ?? focusedChannelID
        }
        .onChange(of: session.recentChannelIDs) { _, ids in
            if ids.isEmpty {
                recentsOnly = false
            }
        }
        .onAppear {
            if focusedChannelID == nil {
                focusedChannelID = visibleRows.first?.id
            }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 6) {
                Text(favoritesOnly ? "Favorites" : "Channels")
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(HayReelTheme.textPrimary)
                Text(headerSubtitle)
                    .font(.callout)
                    .foregroundStyle(HayReelTheme.textSecondary)
            }
            Spacer()
            Button {
                showsChannelNumberPad = true
            } label: {
                Label(HayReelLiveTVPresentation.channelNumberPadTitle, systemImage: "number")
                    .font(.headline)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("Enter channel number")
            .accessibilityIdentifier("hayreel.live.channels.channelPad")
            if session.guideCategory != nil || recentsOnly {
                Button("Clear Filters") {
                    recentsOnly = false
                    session.setGuideCategory(nil)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(.horizontal, 60)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .focusSection()
    }

    private var headerSubtitle: String {
        let filter = session.guideCategory.map { " · \($0)" } ?? ""
        let recents = recentsOnly ? " · Recents" : ""
        if favoritesOnly {
            return "\(rows.count) favorite channels\(filter)\(recents)"
        }
        return "\(rows.count) channels\(filter)\(recents) · showing \(visibleRows.count)"
    }

    @ViewBuilder
    private var recentsRail: some View {
        let recents = recentRailChannels
        if !recents.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(HayReelLiveTVPresentation.channelsRecentsRailEyebrow)
                    .font(.headline)
                    .foregroundStyle(HayReelTheme.accent)
                    .padding(.horizontal, 60)
                ScrollView(.horizontal) {
                    HStack(spacing: 16) {
                        ForEach(recents) { channel in
                            let lines = HayReelLiveTVPresentation.channelBrowseNowLines(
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
                                    if let nowLine = lines.nowLine {
                                        Text(nowLine)
                                            .font(.caption)
                                            .foregroundStyle(HayReelTheme.textSecondary)
                                            .lineLimit(1)
                                        if let progress = lines.progress {
                                            ProgressView(value: progress)
                                                .tint(HayReelTheme.live)
                                        }
                                    }
                                    if let upNext = lines.upNextCaption {
                                        Text(upNext)
                                            .font(.caption2)
                                            .foregroundStyle(HayReelTheme.accent)
                                            .lineLimit(1)
                                    }
                                }
                                .padding(.horizontal, 18)
                                .padding(.vertical, 12)
                                .frame(width: 240, alignment: .leading)
                                .background(
                                    HayReelTheme.surface,
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                )
                            }
                            .buttonStyle(.card)
                            .accessibilityLabel(
                                HayReelLiveTVPresentation.guideQuickTuneAccessibility(
                                    channelName: channel.name,
                                    cue: HayReelLiveTVPresentation.guideNowCue(
                                        programs: session.programs(for: channel), at: now),
                                    at: now,
                                    railEyebrow: HayReelLiveTVPresentation.channelsRecentsRailEyebrow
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
            .accessibilityIdentifier("hayreel.live.channels.recents")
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
                    selected: session.guideCategory == nil && !recentsOnly
                ) {
                    recentsOnly = false
                    session.setGuideCategory(nil)
                }
                if !recentRailChannels.isEmpty {
                    categoryChip(
                        title: "Recents",
                        selected: recentsOnly
                    ) {
                        if recentsOnly {
                            recentsOnly = false
                        } else {
                            recentsOnly = true
                            session.setGuideCategory(nil)
                        }
                    }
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
                .accessibilityIdentifier("hayreel.live.channels.categories")

                ForEach(frequent, id: \.self) { name in
                    if session.guideCategory != name {
                        categoryChip(
                            title: name,
                            selected: false
                        ) {
                            recentsOnly = false
                            session.setGuideCategory(name)
                        }
                    }
                }
            }
            .padding(.horizontal, 60)
            .padding(.vertical, 8)
        }
        .focusSection()
        .accessibilityIdentifier("hayreel.live.channels.categoryStrip")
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

    @ViewBuilder
    private var channelBody: some View {
        if rows.isEmpty {
            emptyState
        } else {
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(Array(visibleRows.enumerated()), id: \.element.id) { index, channel in
                        channelRow(channel)
                            .onAppear {
                                var next = pager
                                if next.rowAppeared(index: index, total: rows.count) {
                                    pager = next
                                    pagerTick &+= 1
                                }
                            }
                    }
                }
                .padding(.horizontal, 60)
                .padding(.vertical, 16)
            }
            .focusSection()
        }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: emptyStateSymbol)
                .font(.largeTitle)
                .foregroundStyle(HayReelTheme.accent)
            Text(emptyStateTitle)
                .font(.title3)
                .foregroundStyle(HayReelTheme.textSecondary)
                .multilineTextAlignment(.center)
            if recentsOnly {
                Button("Show All Channels") {
                    recentsOnly = false
                }
                .buttonStyle(.bordered)
            } else if favoritesOnly {
                Button("Open Guide") {
                    session.openLiveTV(mode: .guide, jumpToNow: true)
                }
                .buttonStyle(.bordered)
            } else if session.guideCategory != nil {
                Button("Show All Channels") {
                    session.setGuideCategory(nil)
                }
                .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(60)
        .focusSection()
    }

    private var emptyStateSymbol: String {
        if recentsOnly { return "clock.arrow.circlepath" }
        return favoritesOnly ? "star" : "square.grid.2x2"
    }

    private var emptyStateTitle: String {
        if recentsOnly {
            return favoritesOnly
                ? "None of your favorites are in Recently Watched yet."
                : "No recently watched channels in this filter."
        }
        if favoritesOnly {
            return "No favorite channels yet. Star a channel from Guide or while watching."
        }
        return "No channels in this category."
    }

    private func channelRow(_ channel: IPTVChannel) -> some View {
        let focused = focusedChannelID == channel.id
        let lines = HayReelLiveTVPresentation.channelBrowseNowLines(
            programs: session.programs(for: channel), at: now)
        let cue = HayReelLiveTVPresentation.guideNowCue(
            programs: session.programs(for: channel), at: now)
        return Button {
            focusedChannelID = channel.id
            session.tune(to: channel)
        } label: {
            HStack(spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        Text(channel.number.map { "#\($0)" } ?? "—")
                            .font(.caption.monospacedDigit().weight(.bold))
                            .foregroundStyle(HayReelTheme.accent)
                        Text(channel.name)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(HayReelTheme.textPrimary)
                            .lineLimit(1)
                        if session.isFavorite(channel) {
                            Image(systemName: "star.fill")
                                .font(.caption)
                                .foregroundStyle(HayReelTheme.highlight)
                        }
                    }
                    Text(channel.category)
                        .font(.caption)
                        .foregroundStyle(HayReelTheme.textSecondary)
                }
                .frame(minWidth: 280, maxWidth: 360, alignment: .leading)

                VStack(alignment: .leading, spacing: 6) {
                    if let nowLine = lines.nowLine {
                        Text("NOW · \(nowLine)")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(HayReelTheme.textPrimary)
                            .lineLimit(1)
                        if let progress = lines.progress {
                            ProgressView(value: progress)
                                .tint(HayReelTheme.live)
                                .frame(maxWidth: 420)
                        }
                    } else {
                        Text("No current listing")
                            .font(.body)
                            .foregroundStyle(HayReelTheme.textSecondary)
                    }
                    if let upNext = lines.upNextCaption {
                        Text(upNext)
                            .font(.callout)
                            .foregroundStyle(HayReelTheme.textSecondary)
                            .lineLimit(1)
                    }
                    if let then = lines.thenCaption {
                        Text(then)
                            .font(.callout)
                            .foregroundStyle(HayReelTheme.textSecondary.opacity(0.9))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "play.fill")
                    .foregroundStyle(HayReelTheme.live)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
            .background(
                focused ? HayReelTheme.surfaceElevated : HayReelTheme.surface,
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
        }
        .buttonStyle(.card)
        .accessibilityLabel(channelRowAccessibility(channel: channel, cue: cue))
        .contextMenu {
            Button {
                session.tune(to: channel)
            } label: {
                Label("Watch", systemImage: "play.fill")
            }
            Button {
                session.toggleFavorite(channel)
            } label: {
                Label(
                    session.isFavorite(channel) ? "Unfavorite" : "Favorite",
                    systemImage: session.isFavorite(channel) ? "star.slash" : "star"
                )
            }
            Button {
                session.openLiveTV(mode: .guide, channelID: channel.id, jumpToNow: true)
            } label: {
                Label("Show in Guide", systemImage: "list.bullet.rectangle")
            }
        }
        .onChange(of: focused) { _, isFocused in
            if isFocused { focusedChannelID = channel.id }
        }
    }

    private func channelRowAccessibility(
        channel: IPTVChannel,
        cue: HayReelLiveTVPresentation.GuideNowCue
    ) -> String {
        var parts = [channel.name, channel.category]
        if session.isFavorite(channel) {
            parts.append("Favorite")
        }
        if let current = cue.current {
            let remaining = cue.remaining(at: now).map { " · \($0)" } ?? ""
            parts.append("On now \(current.title)\(remaining)")
        } else {
            parts.append("No current listing")
        }
        if let upNext = cue.upNextCaption {
            parts.append(upNext)
        }
        if let then = cue.thenCaption {
            parts.append(then)
        }
        return parts.joined(separator: ". ")
    }
}
