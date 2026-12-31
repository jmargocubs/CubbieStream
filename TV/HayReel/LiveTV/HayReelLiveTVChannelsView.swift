import SwiftUI

/// Lazy Channels / Favorites browser for Apple TV. Paged over `IPTVGuideCatalog` + `IPTVGuidePager`.
struct HayReelLiveTVChannelsView: View {
    @Environment(HayReelSession.self) private var session
    let favoritesOnly: Bool

    @State private var pager = IPTVGuidePager()
    @State private var pagerTick = 0
    @State private var now = Date.now
    @State private var focusedChannelID: String?

    private let clock = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    private var rows: [IPTVChannel] {
        IPTVGuideCatalog(channels: session.channels, providerID: session.channels.first?.providerID)
            .rows(
                category: session.guideCategory,
                favoritesOnly: favoritesOnly,
                favoriteIDs: session.favoriteChannelIDs
            )
    }

    private var visibleRows: [IPTVChannel] {
        let _ = pagerTick
        return Array(rows.prefix(pager.visibleCount(total: rows.count)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            categoryStrip
            channelBody
        }
        .onReceive(clock) { now = $0 }
        .onChange(of: session.guideCategory) { _, _ in
            pager.reset()
        }
        .onChange(of: favoritesOnly) { _, _ in
            pager.reset()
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
            if session.guideCategory != nil {
                Button("Clear Category") {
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
        if favoritesOnly {
            return "\(rows.count) favorite channels\(filter)"
        }
        return "\(rows.count) channels\(filter) · showing \(visibleRows.count)"
    }

    private var categoryStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 16) {
                categoryChip(
                    title: "All",
                    selected: session.guideCategory == nil
                ) {
                    session.setGuideCategory(nil)
                }
                ForEach(session.categories) { category in
                    categoryChip(
                        title: category.name,
                        selected: session.guideCategory == category.name
                    ) {
                        session.setGuideCategory(
                            session.guideCategory == category.name ? nil : category.name
                        )
                    }
                }
            }
            .padding(.horizontal, 60)
            .padding(.vertical, 8)
        }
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
            Image(systemName: favoritesOnly ? "star" : "square.grid.2x2")
                .font(.largeTitle)
                .foregroundStyle(HayReelTheme.accent)
            Text(favoritesOnly
                 ? "No favorite channels yet. Star a channel from Guide or while watching."
                 : "No channels in this category.")
                .font(.title3)
                .foregroundStyle(HayReelTheme.textSecondary)
                .multilineTextAlignment(.center)
            if favoritesOnly {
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

    private func channelRow(_ channel: IPTVChannel) -> some View {
        let focused = focusedChannelID == channel.id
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
                    if let current = cue.current {
                        Text(
                            "NOW · \(HayReelLiveTVPresentation.nowCaption(title: current.title, remaining: cue.remaining(at: now)))"
                        )
                        .font(.body.weight(.semibold))
                        .foregroundStyle(HayReelTheme.textPrimary)
                        .lineLimit(1)
                        if let progress = cue.progress(at: now) {
                            ProgressView(value: progress)
                                .tint(HayReelTheme.live)
                                .frame(maxWidth: 420)
                        }
                    } else {
                        Text("No current listing")
                            .font(.body)
                            .foregroundStyle(HayReelTheme.textSecondary)
                    }
                    if let upNext = cue.upNextCaption {
                        Text(upNext)
                            .font(.callout)
                            .foregroundStyle(HayReelTheme.textSecondary)
                            .lineLimit(1)
                    }
                    if let then = cue.thenCaption {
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
