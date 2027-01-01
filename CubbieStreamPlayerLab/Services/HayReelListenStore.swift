import Foundation
import Observation

/// HayReel Listen store: audiobooks, podcasts, favorites, and resume progress.
/// Starts with a preview catalog; call `applyCatalog` when a provider audio library is ready.
@MainActor
@Observable
final class HayReelListenStore {
    private(set) var audiobooks: [HayReelAudiobook] = []
    private(set) var podcastShows: [HayReelPodcastShow] = []
    private(set) var podcastEpisodes: [HayReelPodcastEpisode] = []
    private(set) var favoriteAudiobookIDs: Set<String> = []
    private(set) var favoritePodcastShowIDs: Set<String> = []
    private(set) var usingPreviewCatalog = true
    private(set) var statusMessage: String?

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard, seedPreview: Bool = true) {
        self.defaults = defaults
        favoriteAudiobookIDs = Set(defaults.stringArray(forKey: HayReelAudioPresentation.favoriteBooksKey) ?? [])
        favoritePodcastShowIDs = Set(defaults.stringArray(forKey: HayReelAudioPresentation.favoriteShowsKey) ?? [])
        if seedPreview {
            applyCatalog(
                audiobooks: HayReelAudioPreviewCatalog.audiobooks(),
                podcastShows: HayReelAudioPreviewCatalog.podcastShows(),
                podcastEpisodes: HayReelAudioPreviewCatalog.podcastEpisodes(),
                preview: true
            )
        }
    }

    var favoriteAudiobooks: [HayReelAudiobook] {
        audiobooks.filter { favoriteAudiobookIDs.contains($0.id) }
    }

    var favoritePodcastShows: [HayReelPodcastShow] {
        podcastShows.filter { favoritePodcastShowIDs.contains($0.id) }
    }

    var latestPodcastEpisodes: [HayReelPodcastEpisode] {
        podcastEpisodes.sorted { $0.publishedAt > $1.publishedAt }
    }

    var continueListening: [HayReelAudioPlayable] {
        var items: [HayReelAudioPlayable] = []
        for book in audiobooks where book.hasProgress {
            if let playable = HayReelAudioPresentation.playable(from: book) {
                items.append(playable)
            }
        }
        for episode in podcastEpisodes where episode.hasProgress {
            items.append(HayReelAudioPresentation.playable(from: episode))
        }
        return items.sorted { $0.progressFraction > $1.progressFraction }
    }

    var settingsLabel: String {
        HayReelAudioPresentation.settingsLabel(
            continueCount: continueListening.count,
            favoriteCount: favoriteAudiobookIDs.count + favoritePodcastShowIDs.count
        )
    }

    var catalogSummary: String {
        if usingPreviewCatalog {
            return "Preview catalog · \(audiobooks.count) audiobooks · \(podcastShows.count) shows"
        }
        return "\(audiobooks.count) audiobooks · \(podcastShows.count) shows · \(podcastEpisodes.count) episodes"
    }

    func audiobook(id: String) -> HayReelAudiobook? {
        audiobooks.first { $0.id == id }
    }

    func podcastShow(id: String) -> HayReelPodcastShow? {
        podcastShows.first { $0.id == id }
    }

    func episodes(forShow id: String) -> [HayReelPodcastEpisode] {
        podcastEpisodes
            .filter { $0.showID == id }
            .sorted { $0.publishedAt > $1.publishedAt }
    }

    func isAudiobookFavorite(_ id: String) -> Bool {
        favoriteAudiobookIDs.contains(id)
    }

    func isPodcastShowFavorite(_ id: String) -> Bool {
        favoritePodcastShowIDs.contains(id)
    }

    func setStatusMessage(_ message: String?) {
        statusMessage = message
    }

    func applyCatalog(
        audiobooks: [HayReelAudiobook],
        podcastShows: [HayReelPodcastShow],
        podcastEpisodes: [HayReelPodcastEpisode],
        preview: Bool
    ) {
        let bookProgress = HayReelAudioPresentation.loadBookProgress(from: defaults)
        let episodeProgress = HayReelAudioPresentation.loadEpisodeProgress(from: defaults)
        self.audiobooks = audiobooks.map { book in
            var next = book
            if let saved = bookProgress[book.id] {
                next.resumeChapterID = saved.resumeChapterID
                next.resumePositionSeconds = saved.resumePositionSeconds
                next.isFinished = saved.isFinished
            }
            return next
        }
        self.podcastShows = podcastShows
        self.podcastEpisodes = podcastEpisodes.map { episode in
            var next = episode
            if let saved = episodeProgress[episode.id] {
                next.resumePositionSeconds = saved.resumePositionSeconds
                next.isPlayed = saved.isPlayed
            }
            return next
        }
        usingPreviewCatalog = preview
        defaults.set(preview, forKey: HayReelAudioPresentation.usingPreviewKey)
    }

    /// Adds or refreshes one public RSS show without replacing audiobooks or other
    /// podcast sources. Stable RSS IDs let the existing resume/favorite stores reattach.
    @discardableResult
    func importPodcastFeed(data: Data, feedURL: URL) throws -> HayReelPodcastShow {
        let imported = try HayReelPodcastRSS.parse(data, feedURL: feedURL)
        var shows = podcastShows.filter { $0.id != imported.show.id }
        shows.append(imported.show)
        let episodes = podcastEpisodes.filter { $0.showID != imported.show.id } + imported.episodes
        applyCatalog(
            audiobooks: audiobooks,
            podcastShows: shows,
            podcastEpisodes: episodes,
            preview: false
        )
        statusMessage = nil
        return imported.show
    }

    func toggleAudiobookFavorite(_ id: String) {
        if !favoriteAudiobookIDs.insert(id).inserted {
            favoriteAudiobookIDs.remove(id)
        }
        defaults.set(Array(favoriteAudiobookIDs).sorted(), forKey: HayReelAudioPresentation.favoriteBooksKey)
    }

    func togglePodcastShowFavorite(_ id: String) {
        if !favoritePodcastShowIDs.insert(id).inserted {
            favoritePodcastShowIDs.remove(id)
        }
        defaults.set(Array(favoritePodcastShowIDs).sorted(), forKey: HayReelAudioPresentation.favoriteShowsKey)
    }

    /// Records listening progress for an audiobook chapter and returns a stream source when available.
    @discardableResult
    func beginAudiobook(_ bookID: String, chapterID: String? = nil) -> PlaybackSource? {
        guard let index = audiobooks.firstIndex(where: { $0.id == bookID }) else {
            statusMessage = "Audiobook not found."
            return nil
        }
        var book = audiobooks[index]
        let chapter = chapterID.flatMap { id in book.chapters.first { $0.id == id } }
            ?? book.currentChapter
            ?? book.chapters.first
        guard let chapter else {
            statusMessage = "This audiobook has no chapters."
            return nil
        }
        if book.resumeChapterID != chapter.id {
            book.resumeChapterID = chapter.id
            book.resumePositionSeconds = 0
        } else if book.resumePositionSeconds <= 0 {
            book.resumePositionSeconds = 1
        }
        book.isFinished = false
        audiobooks[index] = book
        persistBookProgress()
        if let source = HayReelAudioPresentation.playbackSource(url: book.streamURL) {
            statusMessage = nil
            return source
        }
        statusMessage = usingPreviewCatalog
            ? "Preview title — progress saved. Connect an audio library to stream."
            : "No stream URL for this audiobook yet."
        return nil
    }

    func updateAudiobookProgress(bookID: String, chapterID: String, positionSeconds: TimeInterval) {
        guard let index = audiobooks.firstIndex(where: { $0.id == bookID }) else { return }
        var book = audiobooks[index]
        guard let chapter = book.chapters.first(where: { $0.id == chapterID }) else { return }
        book.resumeChapterID = chapterID
        book.resumePositionSeconds = min(max(positionSeconds, 0), chapter.durationSeconds)
        book.isFinished = false
        audiobooks[index] = book
        persistBookProgress()
    }

    func markAudiobookFinished(_ bookID: String) {
        guard let index = audiobooks.firstIndex(where: { $0.id == bookID }) else { return }
        var book = audiobooks[index]
        book.isFinished = true
        book.resumeChapterID = book.chapters.last?.id
        book.resumePositionSeconds = book.chapters.last?.durationSeconds ?? 0
        audiobooks[index] = book
        persistBookProgress()
    }

    /// Records podcast episode progress and returns a stream source when available.
    @discardableResult
    func beginPodcastEpisode(_ episodeID: String) -> PlaybackSource? {
        guard let index = podcastEpisodes.firstIndex(where: { $0.id == episodeID }) else {
            statusMessage = "Episode not found."
            return nil
        }
        var episode = podcastEpisodes[index]
        if episode.resumePositionSeconds <= 15 {
            episode.resumePositionSeconds = 16
        }
        episode.isPlayed = false
        podcastEpisodes[index] = episode
        persistEpisodeProgress()
        if let source = HayReelAudioPresentation.playbackSource(url: episode.streamURL) {
            statusMessage = nil
            return source
        }
        statusMessage = usingPreviewCatalog
            ? "Preview episode — progress saved. Connect a podcast source to stream."
            : "No stream URL for this episode yet."
        return nil
    }

    func updatePodcastProgress(episodeID: String, positionSeconds: TimeInterval) {
        guard positionSeconds.isFinite,
              let index = podcastEpisodes.firstIndex(where: { $0.id == episodeID }) else { return }
        var episode = podcastEpisodes[index]
        let position = max(positionSeconds, 0)
        episode.resumePositionSeconds = episode.durationSeconds > 0 ? min(position, episode.durationSeconds) : position
        episode.isPlayed = episode.durationSeconds > 0 && episode.resumePositionSeconds >= episode.durationSeconds * 0.95
        podcastEpisodes[index] = episode
        persistEpisodeProgress()
    }

    func markPodcastPlayed(_ episodeID: String) {
        guard let index = podcastEpisodes.firstIndex(where: { $0.id == episodeID }) else { return }
        var episode = podcastEpisodes[index]
        episode.isPlayed = true
        episode.resumePositionSeconds = episode.durationSeconds
        podcastEpisodes[index] = episode
        persistEpisodeProgress()
    }

    func clearFinishedProgress() {
        for index in audiobooks.indices where audiobooks[index].isFinished {
            audiobooks[index].isFinished = false
            audiobooks[index].resumeChapterID = nil
            audiobooks[index].resumePositionSeconds = 0
        }
        for index in podcastEpisodes.indices where podcastEpisodes[index].isPlayed {
            podcastEpisodes[index].isPlayed = false
            podcastEpisodes[index].resumePositionSeconds = 0
        }
        persistBookProgress()
        persistEpisodeProgress()
        statusMessage = "Cleared finished listening history."
    }

    private func persistBookProgress() {
        var blob: [String: HayReelAudioPresentation.BookProgressBlob] = [:]
        for book in audiobooks where book.hasProgress || book.isFinished {
            blob[book.id] = .init(
                resumeChapterID: book.resumeChapterID,
                resumePositionSeconds: book.resumePositionSeconds,
                isFinished: book.isFinished
            )
        }
        HayReelAudioPresentation.saveBookProgress(blob, to: defaults)
    }

    private func persistEpisodeProgress() {
        var blob: [String: HayReelAudioPresentation.EpisodeProgressBlob] = [:]
        for episode in podcastEpisodes where episode.hasProgress || episode.isPlayed {
            blob[episode.id] = .init(
                resumePositionSeconds: episode.resumePositionSeconds,
                isPlayed: episode.isPlayed
            )
        }
        HayReelAudioPresentation.saveEpisodeProgress(blob, to: defaults)
    }
}
