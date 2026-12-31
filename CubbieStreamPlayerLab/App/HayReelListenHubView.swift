import SwiftUI

/// HayReel Listen hub: audiobooks, podcasts, continue listening, favorites, and detail.
struct HayReelListenHubView: View {
    @Bindable var store: HayReelListenStore
    var onPlay: ((PlaybackSource, String) -> Void)?

    @State private var filter: HayReelListenFilter = .all

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: HayReelMetrics.largePadding) {
                header
                summaryRow
                filterRow
                continueSection
                if showsAudiobooks {
                    audiobooksSection
                }
                if showsPodcasts {
                    podcastsSection
                    latestEpisodesSection
                }
                if let message = store.statusMessage, !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(HayReelColor.secondaryText)
                }
            }
            .padding(.horizontal, HayReelMetrics.padding)
            .padding(.top, HayReelMetrics.smallPadding)
            .padding(.bottom, HayReelMetrics.largePadding)
        }
        .background(HayReelColor.background.ignoresSafeArea())
        .navigationTitle("Listen")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(HayReelColor.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .navigationDestination(for: HayReelAudioDetailRoute.self) { route in
            HayReelAudioDetailView(store: store, route: route, onPlay: onPlay)
        }
    }

    private var showsAudiobooks: Bool {
        filter == .all || filter == .audiobooks || filter == .favorites
    }

    private var showsPodcasts: Bool {
        filter == .all || filter == .podcasts || filter == .favorites
    }

    private var visibleAudiobooks: [HayReelAudiobook] {
        switch filter {
        case .favorites: store.favoriteAudiobooks
        default: store.audiobooks
        }
    }

    private var visibleShows: [HayReelPodcastShow] {
        switch filter {
        case .favorites: store.favoritePodcastShows
        default: store.podcastShows
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("LISTEN")
                .font(.caption.bold())
                .tracking(1.2)
                .foregroundStyle(HayReelColor.secondaryText)
            Text("Audiobooks and podcasts")
                .font(.hayHeadline)
                .foregroundStyle(HayReelColor.onSurface)
            Text(store.catalogSummary)
                .font(.caption)
                .foregroundStyle(HayReelColor.secondaryText)
        }
    }

    private var summaryRow: some View {
        HStack(spacing: 10) {
            summaryChip(title: "Books", value: "\(store.audiobooks.count)")
            summaryChip(title: "Shows", value: "\(store.podcastShows.count)")
            summaryChip(title: "Episodes", value: "\(store.podcastEpisodes.count)")
            summaryChip(title: "Continue", value: "\(store.continueListening.count)")
        }
    }

    private func summaryChip(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased())
                .font(.caption2.weight(.bold))
                .foregroundStyle(HayReelColor.secondaryText)
            Text(value)
                .font(.haySubheadline)
                .foregroundStyle(HayReelColor.onSurface)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(HayReelMetrics.smallPadding)
        .background(HayReelColor.surface, in: RoundedRectangle(cornerRadius: HayReelMetrics.cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: HayReelMetrics.cornerRadius, style: .continuous)
                .stroke(HayReelColor.outline, lineWidth: 1)
        )
    }

    private var filterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(HayReelListenFilter.allCases) { option in
                    Button {
                        filter = option
                    } label: {
                        Text(option.title)
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(
                                filter == option ? HayReelColor.surfaceElevated : HayReelColor.chromeRestingFill,
                                in: Capsule()
                            )
                            .overlay(Capsule().stroke(HayReelColor.outline, lineWidth: 1))
                            .foregroundStyle(HayReelColor.onSurface)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var continueSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Continue Listening")
            if store.continueListening.isEmpty {
                Text("Start a chapter or episode to build this shelf.")
                    .font(.caption)
                    .foregroundStyle(HayReelColor.secondaryText)
            } else {
                VStack(spacing: 10) {
                    ForEach(store.continueListening) { item in
                        continueRow(item)
                    }
                }
            }
        }
    }

    private func continueRow(_ item: HayReelAudioPlayable) -> some View {
        Button {
            play(item)
        } label: {
            HStack(spacing: 12) {
                artBadge(systemImage: item.kind.systemImage, accent: item.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(HayReelColor.onSurface)
                        .lineLimit(1)
                    Text(item.subtitle)
                        .font(.caption)
                        .foregroundStyle(HayReelColor.secondaryText)
                        .lineLimit(1)
                    ProgressView(value: item.progressFraction)
                        .tint(Color(hexAccent: item.accent))
                }
                Image(systemName: "play.fill")
                    .foregroundStyle(HayReelColor.onSurface)
            }
            .padding(HayReelMetrics.smallPadding)
            .background(HayReelColor.surface, in: RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous)
                    .stroke(HayReelColor.outline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var audiobooksSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle(filter == .favorites ? "Favorite Audiobooks" : "Audiobooks")
            if visibleAudiobooks.isEmpty {
                Text(filter == .favorites ? "Favorite an audiobook to pin it here." : "No audiobooks yet.")
                    .font(.caption)
                    .foregroundStyle(HayReelColor.secondaryText)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(visibleAudiobooks) { book in
                            NavigationLink(value: HayReelAudioDetailRoute.audiobook(id: book.id)) {
                                audiobookCard(book)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func audiobookCard(_ book: HayReelAudiobook) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: HayReelMetrics.cornerRadius, style: .continuous)
                    .fill(Color(hexAccent: book.accent).opacity(0.35))
                Image(systemName: "headphones")
                    .font(.title2)
                    .foregroundStyle(HayReelColor.onSurface)
            }
            .frame(width: HayReelMetrics.posterCardWidth, height: HayReelMetrics.posterCardWidth)

            Text(book.title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(HayReelColor.onSurface)
                .lineLimit(2)
                .frame(width: HayReelMetrics.posterCardWidth, alignment: .leading)
            Text(book.author)
                .font(.caption2)
                .foregroundStyle(HayReelColor.secondaryText)
                .lineLimit(1)
                .frame(width: HayReelMetrics.posterCardWidth, alignment: .leading)
            if book.hasProgress {
                ProgressView(value: book.progressFraction)
                    .tint(Color(hexAccent: book.accent))
                    .frame(width: HayReelMetrics.posterCardWidth)
            }
        }
    }

    private var podcastsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle(filter == .favorites ? "Favorite Shows" : "Podcast Shows")
            if visibleShows.isEmpty {
                Text(filter == .favorites ? "Favorite a show to pin it here." : "No podcast shows yet.")
                    .font(.caption)
                    .foregroundStyle(HayReelColor.secondaryText)
            } else {
                VStack(spacing: 10) {
                    ForEach(visibleShows) { show in
                        NavigationLink(value: HayReelAudioDetailRoute.podcastShow(id: show.id)) {
                            showRow(show)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func showRow(_ show: HayReelPodcastShow) -> some View {
        HStack(spacing: 12) {
            artBadge(systemImage: "mic.fill", accent: show.accent)
            VStack(alignment: .leading, spacing: 4) {
                Text(show.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(HayReelColor.onSurface)
                    .lineLimit(1)
                Text("\(show.publisher) · \(show.episodeIDs.count) episodes")
                    .font(.caption)
                    .foregroundStyle(HayReelColor.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(HayReelColor.secondaryText)
        }
        .padding(HayReelMetrics.smallPadding)
        .background(HayReelColor.surface, in: RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous)
                .stroke(HayReelColor.outline, lineWidth: 1)
        )
    }

    private var latestEpisodesSection: some View {
        let episodes = Array(store.latestPodcastEpisodes.prefix(8))
        return VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Latest Episodes")
            if episodes.isEmpty {
                Text("Episodes appear here when a show catalog is loaded.")
                    .font(.caption)
                    .foregroundStyle(HayReelColor.secondaryText)
            } else {
                VStack(spacing: 10) {
                    ForEach(episodes) { episode in
                        episodeRow(episode)
                    }
                }
            }
        }
    }

    private func episodeRow(_ episode: HayReelPodcastEpisode) -> some View {
        Button {
            if let source = store.beginPodcastEpisode(episode.id) {
                onPlay?(source, episode.title)
            }
        } label: {
            HStack(spacing: 12) {
                artBadge(systemImage: "play.circle.fill", accent: episode.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text(episode.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(HayReelColor.onSurface)
                        .lineLimit(2)
                    Text("\(episode.showTitle) · \(episode.publishedLabel) · \(episode.durationLabel)")
                        .font(.caption)
                        .foregroundStyle(HayReelColor.secondaryText)
                        .lineLimit(1)
                    if episode.hasProgress {
                        ProgressView(value: episode.progressFraction)
                            .tint(Color(hexAccent: episode.accent))
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(HayReelMetrics.smallPadding)
            .background(HayReelColor.surface, in: RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous)
                    .stroke(HayReelColor.outline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.caption.bold())
            .tracking(1.1)
            .foregroundStyle(HayReelColor.secondaryText)
    }

    private func artBadge(systemImage: String, accent: String) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: HayReelMetrics.smallCornerRadius, style: .continuous)
                .fill(Color(hexAccent: accent).opacity(0.35))
            Image(systemName: systemImage)
                .foregroundStyle(HayReelColor.onSurface)
        }
        .frame(width: 52, height: 52)
    }

    private func play(_ item: HayReelAudioPlayable) {
        switch item.source {
        case .audiobookChapter(let bookID, let chapterID):
            if let source = store.beginAudiobook(bookID, chapterID: chapterID) {
                onPlay?(source, item.title)
            }
        case .podcastEpisode(let episodeID):
            if let source = store.beginPodcastEpisode(episodeID) {
                onPlay?(source, item.title)
            }
        }
    }
}

/// Detail for an audiobook or podcast show.
struct HayReelAudioDetailView: View {
    @Bindable var store: HayReelListenStore
    let route: HayReelAudioDetailRoute
    var onPlay: ((PlaybackSource, String) -> Void)?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: HayReelMetrics.largePadding) {
                switch route {
                case .audiobook(let id):
                    if let book = store.audiobook(id: id) {
                        audiobookContent(book)
                    } else {
                        missing("Audiobook not found.")
                    }
                case .podcastShow(let id):
                    if let show = store.podcastShow(id: id) {
                        podcastContent(show)
                    } else {
                        missing("Podcast show not found.")
                    }
                }
                if let message = store.statusMessage, !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(HayReelColor.secondaryText)
                }
            }
            .padding(.horizontal, HayReelMetrics.padding)
            .padding(.top, HayReelMetrics.smallPadding)
            .padding(.bottom, HayReelMetrics.largePadding)
        }
        .background(HayReelColor.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(HayReelColor.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }

    private func audiobookContent(_ book: HayReelAudiobook) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous)
                        .fill(Color(hexAccent: book.accent).opacity(0.4))
                    Image(systemName: "headphones")
                        .font(.largeTitle)
                        .foregroundStyle(HayReelColor.onSurface)
                }
                .frame(width: 112, height: 112)

                VStack(alignment: .leading, spacing: 8) {
                    Text("AUDIOBOOK")
                        .font(.caption.bold())
                        .foregroundStyle(HayReelColor.secondaryText)
                    Text(book.title)
                        .font(.title3.bold())
                        .foregroundStyle(HayReelColor.onSurface)
                    Text(book.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(HayReelColor.secondaryText)
                    Text("\(book.chapterCount) chapters · \(book.durationLabel)")
                        .font(.caption)
                        .foregroundStyle(HayReelColor.secondaryText)
                }
            }

            if book.hasProgress {
                ProgressView(value: book.progressFraction)
                    .tint(Color(hexAccent: book.accent))
                if let chapter = book.currentChapter {
                    Text("Resume \(chapter.title)")
                        .font(.caption)
                        .foregroundStyle(HayReelColor.onSurface)
                }
            }

            if let overview = book.overview, !overview.isEmpty {
                Text(overview)
                    .font(.body)
                    .foregroundStyle(HayReelColor.secondaryText)
            }

            HStack(spacing: 10) {
                Button {
                    if let source = store.beginAudiobook(book.id) {
                        onPlay?(source, book.title)
                    }
                } label: {
                    Label(book.hasProgress ? "Resume" : "Play", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                Button {
                    store.toggleAudiobookFavorite(book.id)
                } label: {
                    Label(
                        store.isAudiobookFavorite(book.id) ? "Favorited" : "Favorite",
                        systemImage: store.isAudiobookFavorite(book.id) ? "heart.fill" : "heart"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("CHAPTERS")
                    .font(.caption.bold())
                    .tracking(1.1)
                    .foregroundStyle(HayReelColor.secondaryText)
                ForEach(book.chapters) { chapter in
                    Button {
                        if let source = store.beginAudiobook(book.id, chapterID: chapter.id) {
                            onPlay?(source, "\(book.title) · \(chapter.title)")
                        }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(chapter.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(HayReelColor.onSurface)
                                Text(HayReelAudioPresentation.formatDuration(chapter.durationSeconds))
                                    .font(.caption2)
                                    .foregroundStyle(HayReelColor.secondaryText)
                            }
                            Spacer()
                            if book.resumeChapterID == chapter.id {
                                Text("NOW")
                                    .font(.caption2.bold())
                                    .foregroundStyle(HayReelColor.onSurface)
                            }
                            Image(systemName: "play.fill")
                                .foregroundStyle(HayReelColor.secondaryText)
                        }
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.plain)
                    Divider().overlay(HayReelColor.outline)
                }
            }
        }
        .navigationTitle(book.title)
    }

    private func podcastContent(_ show: HayReelPodcastShow) -> some View {
        let episodes = store.episodes(forShow: show.id)
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous)
                        .fill(Color(hexAccent: show.accent).opacity(0.4))
                    Image(systemName: "mic.fill")
                        .font(.largeTitle)
                        .foregroundStyle(HayReelColor.onSurface)
                }
                .frame(width: 112, height: 112)

                VStack(alignment: .leading, spacing: 8) {
                    Text("PODCAST")
                        .font(.caption.bold())
                        .foregroundStyle(HayReelColor.secondaryText)
                    Text(show.title)
                        .font(.title3.bold())
                        .foregroundStyle(HayReelColor.onSurface)
                    Text(show.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(HayReelColor.secondaryText)
                    Text("\(episodes.count) episodes")
                        .font(.caption)
                        .foregroundStyle(HayReelColor.secondaryText)
                }
            }

            if let overview = show.overview, !overview.isEmpty {
                Text(overview)
                    .font(.body)
                    .foregroundStyle(HayReelColor.secondaryText)
            }

            Button {
                store.togglePodcastShowFavorite(show.id)
            } label: {
                Label(
                    store.isPodcastShowFavorite(show.id) ? "Favorited" : "Favorite",
                    systemImage: store.isPodcastShowFavorite(show.id) ? "heart.fill" : "heart"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)

            VStack(alignment: .leading, spacing: 10) {
                Text("EPISODES")
                    .font(.caption.bold())
                    .tracking(1.1)
                    .foregroundStyle(HayReelColor.secondaryText)
                ForEach(episodes) { episode in
                    Button {
                        if let source = store.beginPodcastEpisode(episode.id) {
                            onPlay?(source, episode.title)
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(episode.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(HayReelColor.onSurface)
                                    .multilineTextAlignment(.leading)
                                Spacer()
                                Image(systemName: "play.fill")
                                    .foregroundStyle(HayReelColor.secondaryText)
                            }
                            Text("\(episode.publishedLabel) · \(episode.durationLabel)")
                                .font(.caption)
                                .foregroundStyle(HayReelColor.secondaryText)
                            if episode.hasProgress {
                                ProgressView(value: episode.progressFraction)
                                    .tint(Color(hexAccent: episode.accent))
                            }
                        }
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.plain)
                    Divider().overlay(HayReelColor.outline)
                }
            }
        }
        .navigationTitle(show.title)
    }

    private func missing(_ message: String) -> some View {
        HayReelEmptyStateView(icon: "headphones", title: message, subtitle: "Go back and pick another title.")
            .frame(maxWidth: .infinity)
            .padding(.vertical, 48)
    }
}

private extension Color {
    init(hexAccent: String) {
        let cleaned = hexAccent.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let r = Double((value >> 16) & 0xFF) / 255
        let g = Double((value >> 8) & 0xFF) / 255
        let b = Double(value & 0xFF) / 255
        self.init(red: r, green: g, blue: b)
    }
}
