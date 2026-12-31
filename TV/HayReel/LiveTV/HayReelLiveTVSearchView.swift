import SwiftUI

/// Live TV Search for Apple TV: channel-name index + programme-title matches over shared EPG.
struct HayReelLiveTVSearchView: View {
    @Environment(HayReelSession.self) private var session
    @State private var searchText = ""
    @FocusState private var searchFocused: Bool
    @State private var now = Date.now

    private let clock = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    private var channelResults: [IPTVChannelSearchResult] {
        session.searchLiveChannels(query: searchText)
    }

    private var programResults: [LiveTVProgramMatch] {
        session.searchLivePrograms(query: searchText, now: now)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            searchField
            resultsBody
        }
        .onAppear {
            searchText = session.liveSearchQuery
            searchFocused = true
        }
        .onChange(of: searchText) { _, value in
            session.setLiveSearchQuery(value)
        }
        .onReceive(clock) { now = $0 }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Search")
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(HayReelTheme.textPrimary)
            Text("Find channels by name or category, and programmes airing in the next 24 hours.")
                .font(.callout)
                .foregroundStyle(HayReelTheme.textSecondary)
        }
        .padding(.horizontal, 60)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .focusSection()
    }

    private var searchField: some View {
        HStack(spacing: 16) {
            TextField("Search channels and programmes", text: $searchText)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            if !searchText.isEmpty {
                Button("Clear") {
                    searchText = ""
                    session.setLiveSearchQuery("")
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(.horizontal, 60)
        .padding(.bottom, 12)
        .focusSection()
    }

    @ViewBuilder
    private var resultsBody: some View {
        let needle = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if needle.count < 2 {
            idleSuggestions
        } else if channelResults.isEmpty && programResults.isEmpty {
            placeholder(
                title: "No matches",
                detail: "Nothing matched “\(needle)” in channels or upcoming programmes."
            )
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    if !channelResults.isEmpty {
                        resultSection(title: "Channels", count: channelResults.count) {
                            ForEach(channelResults) { result in
                                channelResultRow(result)
                            }
                        }
                    }
                    if !programResults.isEmpty {
                        resultSection(title: "Programmes", count: programResults.count) {
                            ForEach(programResults) { match in
                                programResultRow(match)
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

    @ViewBuilder
    private var idleSuggestions: some View {
        let favorites = session.favoriteChannels
        let recents = HayReelLiveTVPresentation.guideRecentChannels(
            orderedIDs: session.recentChannelIDs,
            from: session.channels
        )
        if favorites.isEmpty && recents.isEmpty {
            placeholder(
                title: "Start typing",
                detail: "Enter at least two characters to search the lineup and guide."
            )
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    Text("Or jump back to a favorite or recently watched channel.")
                        .font(.title3)
                        .foregroundStyle(HayReelTheme.textSecondary)
                    if !favorites.isEmpty {
                        suggestionRail(
                            eyebrow: HayReelLiveTVPresentation.searchFavoritesRailEyebrow,
                            channels: Array(favorites.prefix(12)),
                            symbol: "star.fill"
                        )
                    }
                    if !recents.isEmpty {
                        suggestionRail(
                            eyebrow: HayReelLiveTVPresentation.searchRecentsRailEyebrow,
                            channels: recents,
                            symbol: "clock.arrow.circlepath"
                        )
                    }
                }
                .padding(.horizontal, 60)
                .padding(.vertical, 16)
            }
            .focusSection()
            .accessibilityIdentifier("hayreel.live.search.suggestions")
        }
    }

    private func suggestionRail(
        eyebrow: String,
        channels: [IPTVChannel],
        symbol: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(eyebrow, systemImage: symbol)
                .font(.headline)
                .foregroundStyle(HayReelTheme.accent)
            ScrollView(.horizontal) {
                HStack(spacing: 16) {
                    ForEach(channels) { channel in
                        let lines = HayReelLiveTVPresentation.channelBrowseNowLines(
                            programs: session.programs(for: channel), at: now)
                        Button {
                            session.tune(to: channel)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(channel.number.map { "#\($0)" } ?? "LIVE")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(HayReelTheme.live)
                                Text(channel.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(HayReelTheme.textPrimary)
                                    .lineLimit(1)
                                if let nowLine = lines.nowLine {
                                    Text(nowLine)
                                        .font(.caption)
                                        .foregroundStyle(HayReelTheme.textSecondary)
                                        .lineLimit(1)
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
                                railEyebrow: eyebrow
                            )
                        )
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func placeholder(title: String, detail: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "magnifyingglass")
                .font(.largeTitle)
                .foregroundStyle(HayReelTheme.accent)
            Text(title)
                .font(.title2.weight(.bold))
                .foregroundStyle(HayReelTheme.textPrimary)
            Text(detail)
                .font(.title3)
                .foregroundStyle(HayReelTheme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(60)
        .focusSection()
    }

    private func resultSection<Content: View>(
        title: String,
        count: Int,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HayReelSectionHeader(title: title, subtitle: "\(count) matches")
            LazyVStack(spacing: 12) {
                content()
            }
        }
    }

    private func channelResultRow(_ result: IPTVChannelSearchResult) -> some View {
        let channel = result.channel
        let cue = HayReelLiveTVPresentation.guideNowCue(
            programs: session.programs(for: channel), at: now)
        return Button {
            session.tune(to: channel)
        } label: {
            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        Text(channel.number.map { "#\($0)" } ?? "CH")
                            .font(.caption.monospacedDigit().weight(.bold))
                            .foregroundStyle(HayReelTheme.accent)
                        Text(channel.name)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(HayReelTheme.textPrimary)
                            .lineLimit(1)
                        if result.categoryMatch {
                            Text("CATEGORY")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(HayReelTheme.highlight)
                        }
                    }
                    if let current = cue.current {
                        Text(
                            HayReelLiveTVPresentation.nowCaption(
                                title: current.title,
                                remaining: cue.remaining(at: now)
                            )
                        )
                        .font(.callout)
                        .foregroundStyle(HayReelTheme.textSecondary)
                        .lineLimit(1)
                    } else {
                        Text(channel.category)
                            .font(.callout)
                            .foregroundStyle(HayReelTheme.textSecondary)
                            .lineLimit(1)
                    }
                    if let upNext = cue.upNextCaption {
                        Text(upNext)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(HayReelTheme.accent)
                            .lineLimit(1)
                    }
                    if let then = cue.thenCaption {
                        Text(then)
                            .font(.caption)
                            .foregroundStyle(HayReelTheme.textSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                if session.isFavorite(channel) {
                    Image(systemName: "star.fill")
                        .foregroundStyle(HayReelTheme.highlight)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
            .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.card)
    }

    private func programResultRow(_ match: LiveTVProgramMatch) -> some View {
        let isLive = match.program.startDate <= now && now < match.program.endDate
        return Button {
            session.tune(to: match.channel)
        } label: {
            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        Text(isLive ? "NOW" : match.program.startDate.formatted(date: .omitted, time: .shortened))
                            .font(.caption.weight(.bold))
                            .foregroundStyle(isLive ? HayReelTheme.live : HayReelTheme.accent)
                        Text(match.program.title)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(HayReelTheme.textPrimary)
                            .lineLimit(1)
                    }
                    Text(match.channel.name)
                        .font(.callout)
                        .foregroundStyle(HayReelTheme.textSecondary)
                        .lineLimit(1)
                    if let synopsis = match.program.synopsis, !synopsis.isEmpty {
                        Text(synopsis)
                            .font(.caption)
                            .foregroundStyle(HayReelTheme.textSecondary)
                            .lineLimit(2)
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
            .background(
                HayReelTheme.surfaceElevated,
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
        }
        .buttonStyle(.card)
    }
}
