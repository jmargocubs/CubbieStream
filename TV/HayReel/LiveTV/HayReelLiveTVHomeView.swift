import SwiftUI

/// Live TV Home for Apple TV: continue watching, favorites lineup, Up Next, and category tiles.
/// Fresh focus UI over shared `IPTVHomeSections` / `Build111LiveTVCategorySymbol`.
struct HayReelLiveTVHomeView: View {
    @Environment(HayReelSession.self) private var session
    @State private var now = Date.now

    private let clock = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        let sections = session.liveTVHomeSections(now: now)
        let featured = session.liveTVFeaturedHeroCards(now: now)
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 32) {
                header
                HayReelLiveTVHeroCarousel(
                    cards: featured,
                    onBrowseChannels: {
                        session.openLiveTV(mode: .channels, jumpToNow: false)
                    },
                    onOpenGuide: {
                        session.openLiveTV(mode: .guide, jumpToNow: true)
                    }
                )
                quickDestinations
                myRemindersRail
                if !sections.continueWatching.isEmpty {
                    cardRail(
                        title: "Continue Watching",
                        subtitle: "Pick up where you left off",
                        cards: sections.continueWatching
                    )
                }
                if !sections.recentlyWatched.isEmpty {
                    cardRail(
                        title: "Recently Watched",
                        subtitle: nil,
                        cards: sections.recentlyWatched
                    )
                }
                if !sections.favorites.isEmpty {
                    cardRail(
                        title: "Favorites",
                        subtitle: "\(sections.favorites.count) channels",
                        cards: sections.favorites
                    )
                }
                upNextRail(sections.upNext)
                categoryTiles
            }
            .padding(.horizontal, 60)
            .padding(.vertical, 28)
        }
        .onReceive(clock) { now = $0 }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Live TV Home")
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(HayReelTheme.textPrimary)
            Text(
                session.usingPreviewCatalog
                    ? "Preview lineup — tune a card, open the Guide, or browse Channels."
                    : "\(session.channels.count) channels · \(session.favoriteChannelIDs.count) favorites"
            )
            .font(.title3)
            .foregroundStyle(HayReelTheme.textSecondary)
        }
        .focusSection()
    }

    private var quickDestinations: some View {
        HStack(spacing: 20) {
            Button {
                session.openLiveTV(mode: .guide, jumpToNow: true)
            } label: {
                Label("Guide", systemImage: LiveTVMode.guide.icon(selected: false))
                    .font(.headline)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 14)
            }
            .buttonStyle(.card)

            Button {
                session.openLiveTV(mode: .channels, jumpToNow: false)
            } label: {
                Label("All Channels", systemImage: LiveTVMode.channels.icon(selected: false))
                    .font(.headline)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 14)
            }
            .buttonStyle(.card)

            Button {
                session.openLiveTV(mode: .favorites, jumpToNow: false)
            } label: {
                Label("Favorites", systemImage: LiveTVMode.favorites.icon(selected: true))
                    .font(.headline)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 14)
            }
            .buttonStyle(.card)

            Button {
                session.openLiveTV(mode: .search, jumpToNow: false)
            } label: {
                Label("Search", systemImage: LiveTVMode.search.icon(selected: false))
                    .font(.headline)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 14)
            }
            .buttonStyle(.card)
        }
        .focusSection()
    }

    private func cardRail(title: String, subtitle: String?, cards: [IPTVHomeCard]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(title: title, subtitle: subtitle)
            ScrollView(.horizontal) {
                HStack(spacing: 24) {
                    ForEach(cards) { card in
                        Button {
                            session.tune(to: card.channel)
                        } label: {
                            liveCard(card)
                        }
                        .buttonStyle(.card)
                    }
                }
                .padding(.vertical, 8)
            }
        }
        .focusSection()
    }

    private func liveCard(_ card: IPTVHomeCard) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(card.channel.number.map { "#\($0)" } ?? "LIVE")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(HayReelTheme.live)
                Spacer()
                if session.isFavorite(card.channel) {
                    Image(systemName: "star.fill")
                        .font(.caption)
                        .foregroundStyle(HayReelTheme.highlight)
                }
            }
            Text(card.channel.name)
                .font(.headline)
                .foregroundStyle(HayReelTheme.textPrimary)
                .lineLimit(2)
            if let current = card.current {
                let remaining = IPTVGuideProgramText.remaining(current, at: now)
                Text(
                    HayReelLiveTVPresentation.nowCaption(
                        title: current.title,
                        remaining: remaining
                    )
                )
                .font(.subheadline)
                .foregroundStyle(HayReelTheme.textSecondary)
                .lineLimit(2)
                ProgressView(value: IPTVGuideProgramText.progress(current, at: now))
                    .tint(HayReelTheme.live)
            } else if let next = card.next {
                Text("Up next · \(next.title)")
                    .font(.subheadline)
                    .foregroundStyle(HayReelTheme.textSecondary)
                    .lineLimit(2)
            } else {
                Text(card.channel.category)
                    .font(.subheadline)
                    .foregroundStyle(HayReelTheme.textSecondary)
                    .lineLimit(1)
            }
        }
        .padding(24)
        .frame(width: HayReelTheme.shelfCardWidth, height: HayReelTheme.shelfCardHeight, alignment: .topLeading)
        .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var myRemindersRail: some View {
        let cards = session.liveTVProgrammeReminderCards(now: now)
        return VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(
                title: HayReelLiveTVPresentation.myRemindersShelfTitle,
                subtitle: cards.isEmpty
                    ? HayReelLiveTVPresentation.myRemindersEmptySubtitle
                    : HayReelLiveTVPresentation.myRemindersShelfSubtitle(count: cards.count)
            )
            if cards.isEmpty {
                Button {
                    session.openLiveTV(mode: .guide, jumpToNow: true)
                } label: {
                    Text("Open Guide")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 72)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("hayreel.live.home.reminders.empty")
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 24) {
                        ForEach(cards.prefix(12)) { card in
                            Button {
                                session.openProgrammeReminderCard(card, now: now)
                            } label: {
                                reminderCard(card)
                            }
                            .buttonStyle(.card)
                            .contextMenu {
                                Button(role: .destructive) {
                                    _ = session.clearProgrammeReminder(
                                        channelID: card.channelID,
                                        programID: card.programID
                                    )
                                } label: {
                                    Label(
                                        HayReelLiveTVPresentation.programmeClearReminderButtonTitle,
                                        systemImage: "bell.slash"
                                    )
                                }
                            }
                            .accessibilityLabel(card.accessibilityLabel)
                            .accessibilityIdentifier("hayreel.live.home.reminder.\(card.programID)")
                        }
                    }
                    .padding(.vertical, 8)
                }
            }
        }
        .focusSection()
        .accessibilityIdentifier("hayreel.live.home.reminders")
    }

    private func reminderCard(
        _ card: HayReelLiveTVPresentation.ProgrammeReminderCard
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if let badge = card.badge {
                    Text(badge)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(
                            card.dueState == .due ? HayReelTheme.live : HayReelTheme.accent
                        )
                } else {
                    Image(systemName: "bell.fill")
                        .font(.caption)
                        .foregroundStyle(HayReelTheme.accent)
                }
                Spacer()
                if let number = card.channelNumber {
                    Text("#\(number)")
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(HayReelTheme.live)
                }
            }
            Text(card.programTitle)
                .font(.headline)
                .foregroundStyle(HayReelTheme.textPrimary)
                .lineLimit(2)
            Text(card.channelName)
                .font(.caption)
                .foregroundStyle(HayReelTheme.textSecondary)
                .lineLimit(1)
            Text(card.statusLine)
                .font(.caption.weight(.semibold))
                .foregroundStyle(
                    card.dueState == .due || card.dueState == .startingSoon
                        ? HayReelTheme.live
                        : HayReelTheme.textSecondary
                )
                .lineLimit(2)
        }
        .padding(24)
        .frame(
            width: HayReelTheme.shelfCardWidth,
            height: HayReelTheme.shelfCardHeight,
            alignment: .topLeading
        )
        .background(
            HayReelTheme.surfaceElevated,
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(
                    card.dueState == .due
                        ? HayReelTheme.live.opacity(0.55)
                        : HayReelTheme.accent.opacity(0.35),
                    lineWidth: 1
                )
        )
    }

    private func upNextRail(_ items: [IPTVHomeUpNext]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(
                title: "Up Next",
                subtitle: items.isEmpty
                    ? "Favorite a channel to see upcoming listings here."
                    : "\(items.count) upcoming from favorites"
            )
            if items.isEmpty {
                Button {
                    session.openLiveTV(mode: .guide, jumpToNow: true)
                } label: {
                    Text("Open Guide")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 72)
                }
                .buttonStyle(.bordered)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 24) {
                        ForEach(items) { item in
                            Button {
                                session.tune(to: item.channel)
                            } label: {
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack {
                                        Text(item.channel.number.map { "#\($0)" } ?? item.channel.name)
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(HayReelTheme.accent)
                                        Spacer()
                                        Text(item.program.startDate.formatted(date: .omitted, time: .shortened))
                                            .font(.caption.monospacedDigit().weight(.semibold))
                                            .foregroundStyle(HayReelTheme.textSecondary)
                                    }
                                    Text(item.program.title)
                                        .font(.headline)
                                        .foregroundStyle(HayReelTheme.textPrimary)
                                        .lineLimit(2)
                                    Text(item.channel.name)
                                        .font(.caption)
                                        .foregroundStyle(HayReelTheme.textSecondary)
                                        .lineLimit(1)
                                }
                                .padding(24)
                                .frame(
                                    width: HayReelTheme.shelfCardWidth,
                                    height: HayReelTheme.shelfCardHeight,
                                    alignment: .topLeading
                                )
                                .background(
                                    HayReelTheme.surfaceElevated,
                                    in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                                )
                            }
                            .buttonStyle(.card)
                        }
                    }
                    .padding(.vertical, 8)
                }
            }
        }
        .focusSection()
    }

    private var categoryTiles: some View {
        let names = Build111LiveTVHomeSelection.categories(
            from: session.categories.map(\.name),
            limit: 12
        )
        return VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(
                title: "Categories",
                subtitle: names.isEmpty ? "No categories in this catalog." : "Jump into Channels by category"
            )
            if !names.isEmpty {
                LazyVGrid(
                    columns: [
                        GridItem(.adaptive(minimum: 200), spacing: 20)
                    ],
                    spacing: 20
                ) {
                    ForEach(names, id: \.self) { name in
                        let count = session.categories.first(where: { $0.name == name })?.channelCount ?? 0
                        Button {
                            session.openLiveTV(mode: .channels, jumpToNow: false, category: name)
                        } label: {
                            VStack(spacing: 12) {
                                Image(systemName: Build111LiveTVCategorySymbol.symbol(for: name))
                                    .font(.title2)
                                    .foregroundStyle(HayReelTheme.accent)
                                Text(name)
                                    .font(.headline)
                                    .foregroundStyle(HayReelTheme.textPrimary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.center)
                                Text("\(count)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(HayReelTheme.textSecondary)
                            }
                            .padding(20)
                            .frame(maxWidth: .infinity, minHeight: 140)
                            .background(
                                HayReelTheme.surface,
                                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                            )
                        }
                        .buttonStyle(.card)
                    }
                }
            }
        }
        .focusSection()
    }
}
