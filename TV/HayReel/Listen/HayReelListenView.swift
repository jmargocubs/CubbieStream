import SwiftUI

/// Focus-first Audiobooks + Podcasts hub for Apple TV.
private enum HayReelListenFilter: String, CaseIterable, Identifiable {
    case all, audiobooks, podcasts, favorites

    var id: Self { self }

    var title: String {
        switch self {
        case .all: "All"
        case .audiobooks: "Audiobooks"
        case .podcasts: "Podcasts"
        case .favorites: "Favorites"
        }
    }
}

struct HayReelListenView: View {
    @Environment(HayReelSession.self) private var session
    @State private var filter: HayReelListenFilter = .all

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 28) {
                header
                summaryRow
                filterRow
                continueListening
                if showsAudiobooks {
                    audiobooksSection
                }
                if showsPodcasts {
                    podcastsSection
                }
            }
            .padding(.horizontal, 60)
            .padding(.vertical, 40)
        }
        .background(HayReelBackdrop())
        .navigationTitle("Listen")
    }

    private var showsAudiobooks: Bool {
        filter == .all || filter == .audiobooks || filter == .favorites
    }

    private var showsPodcasts: Bool {
        filter == .all || filter == .podcasts || filter == .favorites
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Listen")
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(HayReelTheme.textPrimary)
            Text("Audiobooks and podcasts for the living room. Resume chapters, browse shows, and play through AetherEngine.")
                .font(.title3)
                .foregroundStyle(HayReelTheme.textSecondary)
        }
        .focusSection()
    }

    private var summaryRow: some View {
        HStack(spacing: 20) {
            summaryChip(title: "Audiobooks", value: "\(session.audiobooks.count)", tint: HayReelTheme.accent)
            summaryChip(title: "Shows", value: "\(session.podcastShows.count)", tint: HayReelTheme.highlight)
            summaryChip(title: "Episodes", value: "\(session.podcastEpisodes.count)", tint: HayReelTheme.textSecondary)
            summaryChip(title: "Continue", value: "\(session.continueListening.count)", tint: HayReelTheme.secondary)
        }
        .focusSection()
    }

    private func summaryChip(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased())
                .font(.caption.weight(.bold))
                .foregroundStyle(tint)
            Text(value)
                .font(.title2.weight(.semibold))
                .foregroundStyle(HayReelTheme.textPrimary)
        }
        .padding(20)
        .frame(minWidth: 160, alignment: .leading)
        .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var filterRow: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 16) {
                ForEach(HayReelListenFilter.allCases) { option in
                    Button {
                        filter = option
                    } label: {
                        Text(option.title)
                            .font(.headline)
                            .padding(.horizontal, 22)
                            .frame(minHeight: 56)
                    }
                    .buttonStyle(.bordered)
                    .tint(filter == option ? HayReelTheme.accent : HayReelTheme.textSecondary)
                }
            }
            .padding(.vertical, 4)
        }
        .focusSection()
    }

    private var continueListening: some View {
        VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(
                title: "Continue Listening",
                subtitle: session.continueListening.isEmpty
                    ? "Resume audiobooks and podcast episodes here."
                    : nil
            )
            if session.continueListening.isEmpty {
                Text("Start an audiobook chapter or podcast episode to build this shelf.")
                    .foregroundStyle(HayReelTheme.textSecondary)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 24) {
                        ForEach(session.continueListening.prefix(12)) { item in
                            HayReelAudioShelfCard(
                                title: item.title,
                                subtitle: item.subtitle,
                                badge: item.kind == .audiobook ? "BOOK" : "PODCAST",
                                accentHex: item.accent,
                                progress: item.progressFraction,
                                meta: item.durationLabel,
                                systemImage: item.kind.systemImage
                            ) {
                                session.playAudio(item)
                            }
                        }
                    }
                    .padding(.vertical, 8)
                }
                .focusSection()
            }
        }
    }

    private var visibleAudiobooks: [HayReelAudiobook] {
        switch filter {
        case .favorites:
            session.favoriteAudiobooks
        case .all, .audiobooks:
            session.audiobooks
        case .podcasts:
            []
        }
    }

    private var visiblePodcastShows: [HayReelPodcastShow] {
        switch filter {
        case .favorites:
            session.favoritePodcastShows
        case .all, .podcasts:
            session.podcastShows
        case .audiobooks:
            []
        }
    }

    private var audiobooksSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(
                title: "Audiobooks",
                subtitle: visibleAudiobooks.isEmpty
                    ? (filter == .favorites ? "Favorite audiobooks appear here." : "No audiobooks in the catalog yet.")
                    : "\(visibleAudiobooks.count) titles"
            )
            if visibleAudiobooks.isEmpty {
                emptyHint(
                    filter == .favorites
                        ? "Mark an audiobook as a favorite from its detail screen."
                        : "Connect an audio library later, or reload the preview catalog."
                )
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 24) {
                        ForEach(visibleAudiobooks) { book in
                            HayReelAudioShelfCard(
                                title: book.title,
                                subtitle: book.subtitle,
                                badge: book.hasProgress ? "RESUME" : "BOOK",
                                accentHex: book.accent,
                                progress: book.hasProgress ? book.progressFraction : nil,
                                meta: "\(book.chapterCount) ch · \(book.durationLabel)",
                                systemImage: "headphones"
                            ) {
                                session.openAudioDetail(audiobookID: book.id)
                            }
                        }
                    }
                    .padding(.vertical, 8)
                }
                .focusSection()
            }
        }
    }

    private var podcastsSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(
                title: "Podcasts",
                subtitle: visiblePodcastShows.isEmpty
                    ? (filter == .favorites ? "Favorite shows appear here." : "No podcast shows in the catalog yet.")
                    : "\(visiblePodcastShows.count) shows · \(session.podcastEpisodes.count) episodes"
            )
            if visiblePodcastShows.isEmpty {
                emptyHint(
                    filter == .favorites
                        ? "Favorite a podcast show from its detail screen."
                        : "Connect podcast feeds later, or reload the preview catalog."
                )
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 24) {
                        ForEach(visiblePodcastShows) { show in
                            let episodeCount = session.episodes(forPodcastShowID: show.id).count
                            HayReelAudioShelfCard(
                                title: show.title,
                                subtitle: show.subtitle,
                                badge: "SHOW",
                                accentHex: show.accent,
                                progress: nil,
                                meta: "\(episodeCount) episode\(episodeCount == 1 ? "" : "s")",
                                systemImage: "mic.fill"
                            ) {
                                session.openAudioDetail(podcastShowID: show.id)
                            }
                        }
                    }
                    .padding(.vertical, 8)
                }
                .focusSection()

                if filter != .favorites, !session.latestPodcastEpisodes.isEmpty {
                    HayReelSectionHeader(title: "Latest Episodes")
                    VStack(spacing: 16) {
                        ForEach(session.latestPodcastEpisodes.prefix(8)) { episode in
                            episodeRow(episode)
                        }
                    }
                    .focusSection()
                }
            }
        }
    }

    private func episodeRow(_ episode: HayReelPodcastEpisode) -> some View {
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Text(episode.showTitle.uppercased())
                        .font(.caption.weight(.bold))
                        .foregroundStyle(HayReelTheme.accent)
                    if episode.hasProgress {
                        Text("RESUME")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(HayReelTheme.highlight)
                    } else if episode.isPlayed {
                        Text("PLAYED")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(HayReelTheme.textSecondary)
                    }
                }
                Text(episode.title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(HayReelTheme.textPrimary)
                Text("\(episode.publishedLabel) · \(episode.durationLabel)")
                    .font(.body)
                    .foregroundStyle(HayReelTheme.textSecondary)
            }
            Spacer(minLength: 0)
            Button {
                session.playPodcastEpisode(episode)
            } label: {
                Label(episode.hasProgress ? "Resume" : "Play", systemImage: "play.fill")
                    .frame(minWidth: 140, minHeight: 56)
            }
            .buttonStyle(.borderedProminent)
            Button {
                session.openAudioDetail(podcastShowID: episode.showID)
            } label: {
                Text("Show")
                    .frame(minWidth: 100, minHeight: 56)
            }
            .buttonStyle(.bordered)
        }
        .padding(22)
        .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func emptyHint(_ text: String) -> some View {
        Text(text)
            .font(.body)
            .foregroundStyle(HayReelTheme.textSecondary)
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct HayReelAudioShelfCard: View {
    let title: String
    var subtitle: String?
    var badge: String?
    var accentHex: String?
    var progress: Double?
    var meta: String?
    var systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                ZStack(alignment: .topTrailing) {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(posterGradient)
                        .frame(width: HayReelTheme.shelfCardWidth, height: 160)
                        .overlay {
                            Image(systemName: systemImage)
                                .font(.largeTitle)
                                .foregroundStyle(HayReelTheme.textPrimary.opacity(0.4))
                        }
                    if let badge {
                        Text(badge)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(HayReelTheme.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(HayReelTheme.live.opacity(0.92), in: Capsule())
                            .padding(12)
                    }
                }
                if let progress {
                    ProgressView(value: min(max(progress, 0), 1))
                        .tint(HayReelTheme.accent)
                        .frame(width: HayReelTheme.shelfCardWidth)
                }
                Text(title)
                    .font(.headline)
                    .foregroundStyle(HayReelTheme.textPrimary)
                    .lineLimit(2)
                    .frame(width: HayReelTheme.shelfCardWidth, alignment: .leading)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(HayReelTheme.textSecondary)
                        .lineLimit(2)
                        .frame(width: HayReelTheme.shelfCardWidth, alignment: .leading)
                }
                if let meta, !meta.isEmpty {
                    Text(meta)
                        .font(.caption2)
                        .foregroundStyle(HayReelTheme.textSecondary)
                        .frame(width: HayReelTheme.shelfCardWidth, alignment: .leading)
                }
            }
        }
        .buttonStyle(.card)
    }

    private var posterGradient: LinearGradient {
        let color = Self.color(from: accentHex) ?? HayReelTheme.accent
        return LinearGradient(
            colors: [color.opacity(0.85), HayReelTheme.surface],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private static func color(from hex: String?) -> Color? {
        guard let hex, hex.hasPrefix("#"), hex.count == 7 else { return nil }
        let raw = hex.dropFirst()
        guard let value = UInt64(raw, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xFF) / 255
        let g = Double((value >> 8) & 0xFF) / 255
        let b = Double(value & 0xFF) / 255
        return Color(red: r, green: g, blue: b)
    }
}
