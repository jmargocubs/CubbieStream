import Foundation

/// Audiobooks and podcasts for HayReel on Apple TV.
/// Behavior-first shell: shelves, continue listening, chapter/episode detail, and playback.
/// Provider-backed catalogs (Jellyfin/Plex audio libraries, podcast feeds) land when adapters wire in.

enum HayReelAudioKind: String, Codable, CaseIterable, Sendable {
    case audiobook
    case podcastEpisode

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
        Self.formatDuration(totalDurationSeconds)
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

    static func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        if hours > 0 {
            return "\(hours)h \(minutes)m"
        }
        return "\(max(minutes, 1))m"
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

    var kind: HayReelAudioKind { .podcastEpisode }

    var durationLabel: String {
        HayReelAudiobook.formatDuration(durationSeconds)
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

enum HayReelAudioProgressStore {
    static let audiobooksKey = "hayreel.tv.audio.audiobooks"
    static let episodesKey = "hayreel.tv.audio.episodes"
    static let favoriteBooksKey = "hayreel.tv.audio.favoriteBooks"
    static let favoriteShowsKey = "hayreel.tv.audio.favoriteShows"

    struct ProgressBlob: Codable, Equatable, Sendable {
        var resumeChapterID: String?
        var resumePositionSeconds: TimeInterval
        var isFinished: Bool
    }

    struct EpisodeProgressBlob: Codable, Equatable, Sendable {
        var resumePositionSeconds: TimeInterval
        var isPlayed: Bool
    }

    static func loadBookProgress(from defaults: UserDefaults = .standard) -> [String: ProgressBlob] {
        guard let data = defaults.data(forKey: audiobooksKey) else { return [:] }
        return (try? JSONDecoder().decode([String: ProgressBlob].self, from: data)) ?? [:]
    }

    static func saveBookProgress(_ values: [String: ProgressBlob], to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(values) else { return }
        defaults.set(data, forKey: audiobooksKey)
    }

    static func loadEpisodeProgress(from defaults: UserDefaults = .standard) -> [String: EpisodeProgressBlob] {
        guard let data = defaults.data(forKey: episodesKey) else { return [:] }
        return (try? JSONDecoder().decode([String: EpisodeProgressBlob].self, from: data)) ?? [:]
    }

    static func saveEpisodeProgress(_ values: [String: EpisodeProgressBlob], to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(values) else { return }
        defaults.set(data, forKey: episodesKey)
    }
}
