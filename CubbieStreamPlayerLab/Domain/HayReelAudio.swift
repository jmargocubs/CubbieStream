import Foundation

/// Audiobooks and podcasts for HayReel on iPhone.
/// Behavior-first Listen hub: shelves, continue listening, chapter/episode detail, favorites,
/// and resume progress. Provider-backed catalogs (Jellyfin/Emby audio libraries, podcast feeds)
/// plug into `HayReelListenStore.applyCatalog` when adapters wire in.

enum HayReelAudioKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case audiobook
    case podcastEpisode

    var id: String { rawValue }

    var title: String {
        switch self {
        case .audiobook: "Audiobook"
        case .podcastEpisode: "Podcast"
        }
    }

    var systemImage: String {
        switch self {
        case .audiobook: "headphones"
        case .podcastEpisode: "mic.fill"
        }
    }
}

enum HayReelListenFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case audiobooks
    case podcasts
    case favorites

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All"
        case .audiobooks: "Audiobooks"
        case .podcasts: "Podcasts"
        case .favorites: "Favorites"
        }
    }
}

struct HayReelAudioChapter: Identifiable, Codable, Equatable, Sendable {
    let id: String
    var index: Int
    var title: String
    var durationSeconds: TimeInterval
}

struct HayReelAudiobook: Identifiable, Codable, Equatable, Sendable {
    let id: String
    var title: String
    var author: String
    var narrator: String?
    var overview: String?
    var year: Int?
    var genres: [String]
    var accent: String
    var chapters: [HayReelAudioChapter]
    /// Seconds into the current chapter when last paused.
    var resumeChapterID: String?
    var resumePositionSeconds: TimeInterval
    var isFinished: Bool
    /// Optional direct-play URL when a provider supplies one. Preview catalog leaves this nil.
    var streamURL: URL?

    var totalDurationSeconds: TimeInterval {
        chapters.reduce(0) { $0 + $1.durationSeconds }
    }

    var chapterCount: Int { chapters.count }

    var subtitle: String {
        if let narrator, !narrator.isEmpty {
            return "\(author) · narrated by \(narrator)"
        }
        return author
    }

    var durationLabel: String {
        HayReelAudioPresentation.formatDuration(totalDurationSeconds)
    }

    var progressFraction: Double {
        guard !chapters.isEmpty, totalDurationSeconds > 0 else { return 0 }
        guard let resumeChapterID,
              let index = chapters.firstIndex(where: { $0.id == resumeChapterID })
        else { return isFinished ? 1 : 0 }
        let prior = chapters.prefix(index).reduce(0.0) { $0 + $1.durationSeconds }
        let clamped = min(max(resumePositionSeconds, 0), chapters[index].durationSeconds)
        return min(1, (prior + clamped) / totalDurationSeconds)
    }

    var hasProgress: Bool {
        !isFinished && (resumeChapterID != nil || resumePositionSeconds > 0)
    }

    var currentChapter: HayReelAudioChapter? {
        if let resumeChapterID,
           let chapter = chapters.first(where: { $0.id == resumeChapterID }) {
            return chapter
        }
        return chapters.first
    }
}

struct HayReelPodcastShow: Identifiable, Codable, Equatable, Sendable {
    let id: String
    var title: String
    var publisher: String
    var overview: String?
    var genres: [String]
    var accent: String
    var episodeIDs: [String]

    var subtitle: String { publisher }
}

struct HayReelPodcastEpisode: Identifiable, Codable, Equatable, Sendable {
    let id: String
    var showID: String
    var showTitle: String
    var title: String
    var subtitle: String
    var overview: String?
    var publishedAt: Date
    var durationSeconds: TimeInterval
    var accent: String
    var resumePositionSeconds: TimeInterval
    var isPlayed: Bool
    var streamURL: URL?

    var kind: HayReelAudioKind { .podcastEpisode }

    var durationLabel: String {
        HayReelAudioPresentation.formatDuration(durationSeconds)
    }

    var hasProgress: Bool {
        !isPlayed && resumePositionSeconds > 15
    }

    var progressFraction: Double {
        guard durationSeconds > 0 else { return isPlayed ? 1 : 0 }
        if isPlayed { return 1 }
        return min(1, max(0, resumePositionSeconds) / durationSeconds)
    }

    var publishedLabel: String {
        publishedAt.formatted(date: .abbreviated, time: .omitted)
    }
}

/// Unified playable audio identity for Continue Listening shelves and playback routes.
struct HayReelAudioPlayable: Identifiable, Equatable, Sendable {
    enum Source: Equatable, Sendable {
        case audiobookChapter(bookID: String, chapterID: String)
        case podcastEpisode(episodeID: String)
    }

    let id: String
    let source: Source
    var title: String
    var subtitle: String
    var accent: String
    var kind: HayReelAudioKind
    var progressFraction: Double
    var durationLabel: String
}

enum HayReelAudioDetailRoute: Equatable, Hashable, Identifiable, Sendable {
    case audiobook(id: String)
    case podcastShow(id: String)

    var id: String {
        switch self {
        case .audiobook(let id): "audiobook|\(id)"
        case .podcastShow(let id): "podcast|\(id)"
        }
    }
}

enum HayReelAudioPresentation {
    static let audiobooksKey = "hayreel.ios.audio.audiobooks"
    static let episodesKey = "hayreel.ios.audio.episodes"
    static let favoriteBooksKey = "hayreel.ios.audio.favoriteBooks"
    static let favoriteShowsKey = "hayreel.ios.audio.favoriteShows"
    static let usingPreviewKey = "hayreel.ios.audio.usingPreview"

    struct BookProgressBlob: Codable, Equatable, Sendable {
        var resumeChapterID: String?
        var resumePositionSeconds: TimeInterval
        var isFinished: Bool
    }

    struct EpisodeProgressBlob: Codable, Equatable, Sendable {
        var resumePositionSeconds: TimeInterval
        var isPlayed: Bool
    }

    static func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        if hours > 0 {
            return "\(hours)h \(minutes)m"
        }
        return "\(max(minutes, 1))m"
    }

    static func settingsLabel(continueCount: Int, favoriteCount: Int) -> String {
        if continueCount > 0 { return "Listen (\(continueCount) in progress)" }
        if favoriteCount > 0 { return "Listen (\(favoriteCount) favorites)" }
        return "Listen"
    }

    static func playable(from book: HayReelAudiobook) -> HayReelAudioPlayable? {
        guard let chapter = book.currentChapter else { return nil }
        return HayReelAudioPlayable(
            id: "\(book.id)|\(chapter.id)",
            source: .audiobookChapter(bookID: book.id, chapterID: chapter.id),
            title: book.title,
            subtitle: "\(book.author) · \(chapter.title)",
            accent: book.accent,
            kind: .audiobook,
            progressFraction: book.progressFraction,
            durationLabel: book.durationLabel
        )
    }

    static func playable(from episode: HayReelPodcastEpisode) -> HayReelAudioPlayable {
        HayReelAudioPlayable(
            id: episode.id,
            source: .podcastEpisode(episodeID: episode.id),
            title: episode.title,
            subtitle: "\(episode.showTitle) · \(episode.publishedLabel)",
            accent: episode.accent,
            kind: .podcastEpisode,
            progressFraction: episode.progressFraction,
            durationLabel: episode.durationLabel
        )
    }

    /// Builds a PlaybackSource when a stream URL is known. Preview titles return nil.
    static func playbackSource(url: URL?) -> PlaybackSource? {
        guard let url else { return nil }
        let ext = url.pathExtension.lowercased()
        return PlaybackSource(
            url: url,
            httpHeaders: [:],
            mode: .directPlay,
            container: ext.isEmpty ? "audio" : ext,
            videoCodec: "—",
            audioCodec: ext.isEmpty ? "aac" : ext,
            resolution: "—"
        )
    }

    static func loadBookProgress(from defaults: UserDefaults) -> [String: BookProgressBlob] {
        guard let data = defaults.data(forKey: audiobooksKey) else { return [:] }
        return (try? JSONDecoder().decode([String: BookProgressBlob].self, from: data)) ?? [:]
    }

    static func saveBookProgress(_ values: [String: BookProgressBlob], to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(values) else { return }
        defaults.set(data, forKey: audiobooksKey)
    }

    static func loadEpisodeProgress(from defaults: UserDefaults) -> [String: EpisodeProgressBlob] {
        guard let data = defaults.data(forKey: episodesKey) else { return [:] }
        return (try? JSONDecoder().decode([String: EpisodeProgressBlob].self, from: data)) ?? [:]
    }

    static func saveEpisodeProgress(_ values: [String: EpisodeProgressBlob], to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(values) else { return }
        defaults.set(data, forKey: episodesKey)
    }
}

/// Seed catalog used until a connected audio library or podcast feed is wired.
enum HayReelAudioPreviewCatalog {
    static func audiobooks() -> [HayReelAudiobook] {
        bookSpecs.enumerated().map { index, spec in
            let bookID = "preview|audiobook|\(spec.id)"
            let chapters = (1...spec.chapterCount).map { chapterIndex in
                HayReelAudioChapter(
                    id: "\(bookID)|ch\(chapterIndex)",
                    index: chapterIndex,
                    title: chapterIndex == 1 ? "Opening" : "Chapter \(chapterIndex)",
                    durationSeconds: spec.chapterMinutes * 60
                )
            }
            return HayReelAudiobook(
                id: bookID,
                title: spec.title,
                author: spec.author,
                narrator: spec.narrator,
                overview: spec.overview,
                year: spec.year,
                genres: spec.genres,
                accent: accents[index % accents.count],
                chapters: chapters,
                resumeChapterID: nil,
                resumePositionSeconds: 0,
                isFinished: false,
                streamURL: nil
            )
        }
    }

    static func podcastShows() -> [HayReelPodcastShow] {
        showSpecs.enumerated().map { index, spec in
            let showID = "preview|podcast|\(spec.id)"
            let episodeIDs = (1...spec.episodeCount).map { "\(showID)|ep\($0)" }
            return HayReelPodcastShow(
                id: showID,
                title: spec.title,
                publisher: spec.publisher,
                overview: spec.overview,
                genres: spec.genres,
                accent: accents[(index + 2) % accents.count],
                episodeIDs: episodeIDs
            )
        }
    }

    static func podcastEpisodes(now: Date = .now) -> [HayReelPodcastEpisode] {
        var episodes: [HayReelPodcastEpisode] = []
        for (showIndex, spec) in showSpecs.enumerated() {
            let showID = "preview|podcast|\(spec.id)"
            for episodeIndex in 1...spec.episodeCount {
                let daysAgo = (showIndex * 3) + (spec.episodeCount - episodeIndex) * 4
                let published = Calendar.current.date(byAdding: .day, value: -daysAgo, to: now) ?? now
                episodes.append(
                    HayReelPodcastEpisode(
                        id: "\(showID)|ep\(episodeIndex)",
                        showID: showID,
                        showTitle: spec.title,
                        title: spec.episodeTitle(episodeIndex),
                        subtitle: "Episode \(episodeIndex)",
                        overview: spec.overview,
                        publishedAt: published,
                        durationSeconds: Double(spec.episodeMinutes) * 60,
                        accent: accents[(showIndex + 2) % accents.count],
                        resumePositionSeconds: 0,
                        isPlayed: false,
                        streamURL: nil
                    )
                )
            }
        }
        return episodes.sorted { $0.publishedAt > $1.publishedAt }
    }

    private static let accents = ["#C8A96E", "#6EA8C8", "#C86E8A", "#7BC86E", "#8A6EC8"]

    private struct BookSpec {
        let id: String
        let title: String
        let author: String
        let narrator: String?
        let overview: String
        let year: Int
        let genres: [String]
        let chapterCount: Int
        let chapterMinutes: TimeInterval
    }

    private struct ShowSpec {
        let id: String
        let title: String
        let publisher: String
        let overview: String
        let genres: [String]
        let episodeCount: Int
        let episodeMinutes: Int
        let episodeStem: String

        func episodeTitle(_ index: Int) -> String {
            "\(episodeStem) \(index)"
        }
    }

    private static let bookSpecs: [BookSpec] = [
        BookSpec(
            id: "harbor-signals",
            title: "Harbor Signals",
            author: "Mira Ellison",
            narrator: "Jonah Reed",
            overview: "A coastal engineer decodes a century of lighthouse messages that may still be guiding ships — and something else.",
            year: 2023,
            genres: ["Fiction", "Mystery"],
            chapterCount: 12,
            chapterMinutes: 28
        ),
        BookSpec(
            id: "quiet-circuits",
            title: "Quiet Circuits",
            author: "Dev Patel",
            narrator: nil,
            overview: "Field notes on building resilient home media stacks without turning the living room into a data center.",
            year: 2024,
            genres: ["Technology", "Nonfiction"],
            chapterCount: 8,
            chapterMinutes: 22
        ),
        BookSpec(
            id: "night-bus-north",
            title: "Night Bus North",
            author: "Asha Okonkwo",
            narrator: "Lena Ortiz",
            overview: "Linked short stories from overnight riders who share one terminal and many destinations.",
            year: 2022,
            genres: ["Fiction", "Literary"],
            chapterCount: 10,
            chapterMinutes: 19
        ),
    ]

    private static let showSpecs: [ShowSpec] = [
        ShowSpec(
            id: "reel-notes",
            title: "Reel Notes",
            publisher: "HayReel Audio",
            overview: "Short conversations about catalog design, EPG hygiene, and living-room playback.",
            genres: ["Technology", "Media"],
            episodeCount: 5,
            episodeMinutes: 34,
            episodeStem: "Cut"
        ),
        ShowSpec(
            id: "sideline-radio",
            title: "Sideline Radio",
            publisher: "North Pitch Media",
            overview: "Scores, schedules, and the stories behind tonight’s matchups.",
            genres: ["Sports"],
            episodeCount: 4,
            episodeMinutes: 41,
            episodeStem: "Kickoff"
        ),
        ShowSpec(
            id: "stack-hour",
            title: "The Stack Hour",
            publisher: "Lantern Labs",
            overview: "Independent media clients, provider adapters, and what “universal” should mean.",
            genres: ["Technology"],
            episodeCount: 3,
            episodeMinutes: 48,
            episodeStem: "Layer"
        ),
    ]
}
