import SwiftUI

struct HayReelHomeView: View {
    @Environment(HayReelSession.self) private var session

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 36) {
                header
                if !session.recentChannels.isEmpty {
                    channelShelf(title: "Recently Watched Live TV", channels: session.recentChannels)
                }
                if !session.favoriteChannels.isEmpty {
                    channelShelf(title: "Favorite Live TV Channels", channels: session.favoriteChannels)
                }
                sportsToday
                upcomingSports
                libraryPlaceholder
            }
            .padding(.horizontal, 60)
            .padding(.vertical, 40)
        }
        .background(HayReelBackdrop())
        .navigationTitle("HayReel")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("HayReel")
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(HayReelTheme.textPrimary)
            Text(session.usingPreviewCatalog
                 ? "Preview catalog — tune a channel to play through AetherEngine. IPTV connects in a later round."
                 : "Your movies, shows, live TV, and sports.")
                .font(.title3)
                .foregroundStyle(HayReelTheme.textSecondary)
        }
        .focusSection()
    }

    private func channelShelf(title: String, channels: [IPTVChannel]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(title: title)
            ScrollView(.horizontal) {
                HStack(spacing: 24) {
                    ForEach(channels.prefix(12)) { channel in
                        Button {
                            session.tune(to: channel)
                        } label: {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(channel.number.map { "#\($0)" } ?? "LIVE")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(HayReelTheme.live)
                                Text(channel.name)
                                    .font(.headline)
                                    .foregroundStyle(HayReelTheme.textPrimary)
                                    .lineLimit(2)
                                if let program = session.currentProgram(for: channel) {
                                    Text(program.title)
                                        .font(.subheadline)
                                        .foregroundStyle(HayReelTheme.textSecondary)
                                        .lineLimit(2)
                                }
                            }
                            .padding(24)
                            .frame(width: HayReelTheme.shelfCardWidth, height: HayReelTheme.shelfCardHeight, alignment: .topLeading)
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

    private var sportsToday: some View {
        VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(
                title: "Sports Today",
                subtitle: session.liveSportsEvents.isEmpty ? "No live matchups in the guide right now." : nil
            )
            if !session.liveSportsEvents.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 24) {
                        ForEach(session.liveSportsEvents.prefix(10)) { event in
                            sportsCard(event)
                        }
                    }
                    .padding(.vertical, 8)
                }
                .focusSection()
            }
        }
    }

    private var upcomingSports: some View {
        VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(title: "Upcoming Sports")
            if session.upcomingSportsEvents.isEmpty {
                Text("Guide-backed upcoming games appear here.")
                    .foregroundStyle(HayReelTheme.textSecondary)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 24) {
                        ForEach(session.upcomingSportsEvents.prefix(10)) { event in
                            sportsCard(event)
                        }
                    }
                    .padding(.vertical, 8)
                }
                .focusSection()
            }
        }
    }

    private func sportsCard(_ event: SportsEvent) -> some View {
        Button {
            session.selectedTab = .sports
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(event.league.rawValue)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(HayReelTheme.accent)
                    Spacer()
                    if event.isLive(at: .now) {
                        Text("LIVE")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(HayReelTheme.live)
                    }
                }
                Text(event.title)
                    .font(.headline)
                    .foregroundStyle(HayReelTheme.textPrimary)
                    .lineLimit(2)
                Text(event.start.formatted(date: .abbreviated, time: .shortened))
                    .font(.subheadline)
                    .foregroundStyle(HayReelTheme.textSecondary)
                Text("\(event.channels.count) stream\(event.channels.count == 1 ? "" : "s")")
                    .font(.caption)
                    .foregroundStyle(HayReelTheme.textSecondary)
            }
            .padding(24)
            .frame(width: HayReelTheme.shelfCardWidth, height: HayReelTheme.shelfCardHeight, alignment: .topLeading)
            .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.card)
    }

    private var libraryPlaceholder: some View {
        VStack(alignment: .leading, spacing: 12) {
            HayReelSectionHeader(
                title: "Library",
                subtitle: "Movies and TV shelves arrive in a later round."
            )
            Button {
                session.selectedTab = .library
            } label: {
                Text("Browse Library")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 80)
            }
            .buttonStyle(.bordered)
        }
        .focusSection()
    }
}
