import SwiftUI

/// Focus destination detail for an audiobook or podcast show.
struct HayReelAudioDetailView: View {
    @Environment(HayReelSession.self) private var session
    let route: HayReelAudioDetailRoute

    var body: some View {
        ZStack {
            HayReelBackdrop()
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 28) {
                    switch route {
                    case .audiobook(let id):
                        if let book = session.audiobook(id: id) {
                            audiobookContent(book)
                        } else {
                            missing("Audiobook not found.")
                        }
                    case .podcastShow(let id):
                        if let show = session.podcastShow(id: id) {
                            podcastContent(show)
                        } else {
                            missing("Podcast show not found.")
                        }
                    }
                }
                .padding(.horizontal, 60)
                .padding(.vertical, 40)
            }
        }
        .onExitCommand {
            session.dismissAudioDetail()
        }
    }

    private func audiobookContent(_ book: HayReelAudiobook) -> some View {
        VStack(alignment: .leading, spacing: 28) {
            HStack(alignment: .top, spacing: 36) {
                artBlock(systemImage: "headphones", accent: book.accent)
                VStack(alignment: .leading, spacing: 14) {
                    Text("AUDIOBOOK")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(HayReelTheme.accent)
                    Text(book.title)
                        .font(.largeTitle.weight(.bold))
                        .foregroundStyle(HayReelTheme.textPrimary)
                    Text(book.subtitle)
                        .font(.title3)
                        .foregroundStyle(HayReelTheme.textSecondary)
                    Text("\(book.chapterCount) chapters · \(book.durationLabel)")
                        .font(.body)
                        .foregroundStyle(HayReelTheme.textSecondary)
                    if book.hasProgress {
                        ProgressView(value: book.progressFraction)
                            .tint(HayReelTheme.accent)
                            .frame(maxWidth: 420)
                        if let chapter = book.currentChapter {
                            Text("Resume \(chapter.title)")
                                .font(.callout)
                                .foregroundStyle(HayReelTheme.highlight)
                        }
                    }
                    if let overview = book.overview, !overview.isEmpty {
                        Text(overview)
                            .font(.body)
                            .foregroundStyle(HayReelTheme.textSecondary)
                            .frame(maxWidth: 780, alignment: .leading)
                    }
                    HStack(spacing: 16) {
                        Button {
                            session.playAudiobook(book)
                        } label: {
                            Label(book.hasProgress ? "Resume" : "Play", systemImage: "play.fill")
                                .frame(minWidth: 180, minHeight: 64)
                        }
                        .buttonStyle(.borderedProminent)

                        Button {
                            session.toggleAudiobookFavorite(book.id)
                        } label: {
                            Label(
                                session.isAudiobookFavorite(book.id) ? "Favorited" : "Favorite",
                                systemImage: session.isAudiobookFavorite(book.id) ? "heart.fill" : "heart"
                            )
                            .frame(minWidth: 180, minHeight: 64)
                        }
                        .buttonStyle(.bordered)

                        Button {
                            session.dismissAudioDetail()
                        } label: {
                            Text("Close")
                                .frame(minWidth: 120, minHeight: 64)
                        }
                        .buttonStyle(.bordered)
                    }
                    .focusSection()
                }
            }

            HayReelSectionHeader(title: "Chapters")
            VStack(spacing: 14) {
                ForEach(book.chapters) { chapter in
                    chapterRow(book: book, chapter: chapter)
                }
            }
            .focusSection()
        }
    }

    private func podcastContent(_ show: HayReelPodcastShow) -> some View {
        let episodes = session.episodes(forPodcastShowID: show.id)
        return VStack(alignment: .leading, spacing: 28) {
            HStack(alignment: .top, spacing: 36) {
                artBlock(systemImage: "mic.fill", accent: show.accent)
                VStack(alignment: .leading, spacing: 14) {
                    Text("PODCAST")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(HayReelTheme.accent)
                    Text(show.title)
                        .font(.largeTitle.weight(.bold))
                        .foregroundStyle(HayReelTheme.textPrimary)
                    Text(show.publisher)
                        .font(.title3)
                        .foregroundStyle(HayReelTheme.textSecondary)
                    Text("\(episodes.count) episode\(episodes.count == 1 ? "" : "s")")
                        .font(.body)
                        .foregroundStyle(HayReelTheme.textSecondary)
                    if let overview = show.overview, !overview.isEmpty {
                        Text(overview)
                            .font(.body)
                            .foregroundStyle(HayReelTheme.textSecondary)
                            .frame(maxWidth: 780, alignment: .leading)
                    }
                    HStack(spacing: 16) {
                        if let latest = episodes.first {
                            Button {
                                session.playPodcastEpisode(latest)
                            } label: {
                                Label("Play Latest", systemImage: "play.fill")
                                    .frame(minWidth: 180, minHeight: 64)
                            }
                            .buttonStyle(.borderedProminent)
                        }

                        Button {
                            session.togglePodcastShowFavorite(show.id)
                        } label: {
                            Label(
                                session.isPodcastShowFavorite(show.id) ? "Favorited" : "Favorite",
                                systemImage: session.isPodcastShowFavorite(show.id) ? "heart.fill" : "heart"
                            )
                            .frame(minWidth: 180, minHeight: 64)
                        }
                        .buttonStyle(.bordered)

                        Button {
                            session.dismissAudioDetail()
                        } label: {
                            Text("Close")
                                .frame(minWidth: 120, minHeight: 64)
                        }
                        .buttonStyle(.bordered)
                    }
                    .focusSection()
                }
            }

            HayReelSectionHeader(title: "Episodes")
            VStack(spacing: 14) {
                ForEach(episodes) { episode in
                    episodeRow(episode)
                }
            }
            .focusSection()
        }
    }

    private func chapterRow(book: HayReelAudiobook, chapter: HayReelAudioChapter) -> some View {
        let isCurrent = book.resumeChapterID == chapter.id || (book.resumeChapterID == nil && chapter.index == 1)
        return HStack(spacing: 18) {
            Text(String(format: "%02d", chapter.index))
                .font(.headline.monospacedDigit())
                .foregroundStyle(HayReelTheme.accent)
                .frame(width: 44, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                Text(chapter.title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(HayReelTheme.textPrimary)
                Text(HayReelAudiobook.formatDuration(chapter.durationSeconds))
                    .font(.callout)
                    .foregroundStyle(HayReelTheme.textSecondary)
            }
            Spacer(minLength: 0)
            if isCurrent && book.hasProgress {
                Text("RESUME")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(HayReelTheme.highlight)
            }
            Button {
                session.playAudiobookChapter(bookID: book.id, chapterID: chapter.id)
            } label: {
                Label("Play", systemImage: "play.fill")
                    .frame(minWidth: 120, minHeight: 52)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(20)
        .background(
            isCurrent ? HayReelTheme.surfaceElevated : HayReelTheme.surface,
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
    }

    private func episodeRow(_ episode: HayReelPodcastEpisode) -> some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Text(episode.publishedLabel)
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
                Text("\(episode.subtitle) · \(episode.durationLabel)")
                    .font(.callout)
                    .foregroundStyle(HayReelTheme.textSecondary)
                if episode.hasProgress {
                    ProgressView(value: episode.progressFraction)
                        .tint(HayReelTheme.accent)
                        .frame(maxWidth: 360)
                }
            }
            Spacer(minLength: 0)
            Button {
                session.playPodcastEpisode(episode)
            } label: {
                Label(episode.hasProgress ? "Resume" : "Play", systemImage: "play.fill")
                    .frame(minWidth: 140, minHeight: 52)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(20)
        .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func artBlock(systemImage: String, accent: String) -> some View {
        let color = Self.color(from: accent) ?? HayReelTheme.accent
        return RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [color.opacity(0.9), HayReelTheme.surface],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .frame(width: 260, height: 260)
            .overlay {
                Image(systemName: systemImage)
                    .font(.system(size: 64, weight: .semibold))
                    .foregroundStyle(HayReelTheme.textPrimary.opacity(0.45))
            }
    }

    private func missing(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(message)
                .font(.title2.weight(.semibold))
                .foregroundStyle(HayReelTheme.textPrimary)
            Button {
                session.dismissAudioDetail()
            } label: {
                Text("Close")
                    .frame(minWidth: 140, minHeight: 56)
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private static func color(from hex: String) -> Color? {
        guard hex.hasPrefix("#"), hex.count == 7 else { return nil }
        let raw = hex.dropFirst()
        guard let value = UInt64(raw, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xFF) / 255
        let g = Double((value >> 8) & 0xFF) / 255
        let b = Double(value & 0xFF) / 255
        return Color(red: r, green: g, blue: b)
    }
}
