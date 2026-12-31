import SwiftUI

/// Focus-first manual IPTV channel picker for a live Sports matchup.
/// Behavior mirrors Kyro X: search the lineup, pick an unverified stream, no claim of rights.
struct HayReelSportsManualChannelPicker: View {
    @Environment(HayReelSession.self) private var session
    let route: HayReelSportsManualPickerRoute

    @State private var query = ""
    @FocusState private var searchFocused: Bool

    var body: some View {
        ZStack {
            HayReelBackdrop()
            VStack(alignment: .leading, spacing: 24) {
                header
                notice
                searchRow
                channelList
            }
            .padding(48)
        }
        .onExitCommand {
            session.dismissSportsManualPicker()
        }
        .onAppear {
            searchFocused = true
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Choose Channel")
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(HayReelTheme.textPrimary)
                Text(matchupTitle)
                    .font(.title3)
                    .foregroundStyle(HayReelTheme.textSecondary)
                    .lineLimit(2)
            }
            Spacer()
            Button {
                session.dismissSportsManualPicker()
            } label: {
                Label("Cancel", systemImage: "xmark")
                    .font(.headline)
            }
            .buttonStyle(.bordered)
        }
        .focusSection()
    }

    private var notice: some View {
        Text(SportsHubPresentation.manualSelectionNotice)
            .font(.title3)
            .foregroundStyle(HayReelTheme.highlight)
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(HayReelTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .focusSection()
    }

    private var searchRow: some View {
        HStack(spacing: 16) {
            TextField("Search your IPTV channels", text: $query)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            if !query.isEmpty {
                Button("Clear") {
                    query = ""
                }
                .buttonStyle(.bordered)
            }
        }
        .focusSection()
    }

    @ViewBuilder
    private var channelList: some View {
        let rows = candidates
        if rows.isEmpty {
            VStack(spacing: 16) {
                Image(systemName: "tv.slash")
                    .font(.largeTitle)
                    .foregroundStyle(HayReelTheme.accent)
                Text(emptyMessage)
                    .font(.title3)
                    .foregroundStyle(HayReelTheme.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .focusSection()
        } else {
            ScrollView {
                LazyVStack(spacing: 16) {
                    ForEach(rows) { channel in
                        Button {
                            pick(channel)
                        } label: {
                            HStack(spacing: 20) {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 10) {
                                        Text(channel.number.map { "#\($0)" } ?? "LIVE")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(HayReelTheme.live)
                                        Text("UNVERIFIED")
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(HayReelTheme.highlight)
                                    }
                                    Text(channel.name)
                                        .font(.title3.weight(.semibold))
                                        .foregroundStyle(HayReelTheme.textPrimary)
                                        .lineLimit(2)
                                    Text(channel.category)
                                        .font(.callout)
                                        .foregroundStyle(HayReelTheme.textSecondary)
                                        .lineLimit(1)
                                    if let program = session.currentProgram(for: channel) {
                                        Text(program.title)
                                            .font(.callout)
                                            .foregroundStyle(HayReelTheme.textSecondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 8)
                                Image(systemName: "play.fill")
                                    .font(.title3.weight(.bold))
                                    .foregroundStyle(HayReelTheme.accent)
                            }
                            .padding(24)
                            .frame(maxWidth: .infinity, minHeight: 96, alignment: .leading)
                            .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        }
                        .buttonStyle(.card)
                    }
                }
                .padding(.vertical, 8)
            }
            .focusSection()
        }
    }

    private var matchupTitle: String {
        switch content {
        case .game(let game):
            return "\(game.league.rawValue) · \(game.title)"
        case .event(let event):
            return "\(event.league.rawValue) · \(event.title)"
        case .missing:
            return "This matchup is no longer available."
        }
    }

    private var emptyMessage: String {
        if !SportsHubPresentation.allowsManualChannelPick(isLive: contentIsLive, feedStale: contentFeedStale) {
            return contentFeedStale
                ? "Scoreboard data is stale. Refresh Sports, then try again."
                : "Manual channel picks are only available while this game is live."
        }
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "No playable IPTV channels are loaded yet."
        }
        return "No channels match “\(query)”."
    }

    private var candidates: [IPTVChannel] {
        guard SportsHubPresentation.allowsManualChannelPick(
            isLive: contentIsLive,
            feedStale: contentFeedStale
        ) else { return [] }
        return session.manualSportsChannels(
            query: query,
            excludingMatchedFrom: matchedChannels,
            limit: 100
        )
    }

    private var matchedChannels: [IPTVChannel] {
        switch content {
        case .game(let game):
            return game.streamCandidates.isEmpty ? game.channels : game.streamCandidates.map(\.channel)
        case .event(let event):
            return event.channels
        case .missing:
            return []
        }
    }

    private var contentIsLive: Bool {
        switch content {
        case .game(let game): game.isLive
        case .event(let event): event.isLive(at: .now)
        case .missing: false
        }
    }

    private var contentFeedStale: Bool {
        switch content {
        case .game: session.feedStale
        case .event, .missing: false
        }
    }

    private enum Content {
        case game(SportsFeedGame)
        case event(SportsEvent)
        case missing
    }

    private var content: Content {
        switch route {
        case .feed(let gameID):
            if let game = session.feedGame(id: gameID) { return .game(game) }
            return .missing
        case .guide(let eventID):
            if let event = session.sportsEvent(id: eventID) { return .event(event) }
            return .missing
        }
    }

    private func pick(_ channel: IPTVChannel) {
        switch content {
        case .game(let game):
            session.watchSportsManually(game: game, channel: channel)
        case .event(let event):
            session.watchSportsManually(event: event, channel: channel)
        case .missing:
            session.dismissSportsManualPicker()
        }
    }
}
