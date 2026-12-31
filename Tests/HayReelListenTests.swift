import Foundation

@main
struct HayReelListenTests {
    @MainActor static func main() async {
        testDurationAndLabels()
        testPreviewCatalogShape()
        testProgressAndFavorites()
        testPlaybackSourceGating()
        print("HayReelListenTests passed")
    }

    private static func testDurationAndLabels() {
        precondition(HayReelAudioPresentation.formatDuration(90) == "1m")
        precondition(HayReelAudioPresentation.formatDuration(119) == "1m")
        precondition(HayReelAudioPresentation.formatDuration(3_600) == "1h 0m")
        precondition(HayReelAudioPresentation.formatDuration(3_900) == "1h 5m")
        precondition(HayReelAudioPresentation.settingsLabel(continueCount: 0, favoriteCount: 0) == "Listen")
        precondition(HayReelAudioPresentation.settingsLabel(continueCount: 2, favoriteCount: 9) == "Listen (2 in progress)")
        precondition(HayReelAudioPresentation.settingsLabel(continueCount: 0, favoriteCount: 3) == "Listen (3 favorites)")
    }

    private static func testPreviewCatalogShape() {
        let books = HayReelAudioPreviewCatalog.audiobooks()
        let shows = HayReelAudioPreviewCatalog.podcastShows()
        let episodes = HayReelAudioPreviewCatalog.podcastEpisodes(
            now: Date(timeIntervalSince1970: 1_700_000_000))
        precondition(books.count == 3)
        precondition(shows.count == 3)
        precondition(!episodes.isEmpty)
        precondition(books.allSatisfy { !$0.chapters.isEmpty })
        precondition(books.allSatisfy { $0.id.hasPrefix("preview|audiobook|") })
        precondition(shows.allSatisfy { $0.id.hasPrefix("preview|podcast|") })
        precondition(episodes.allSatisfy { $0.id.contains("|ep") })
        let first = books[0]
        precondition(first.progressFraction == 0)
        precondition(!first.hasProgress)
        precondition(first.currentChapter?.index == 1)
    }

    @MainActor
    private static func testProgressAndFavorites() {
        let suite = "HayReelListenTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = HayReelListenStore(defaults: defaults, seedPreview: true)
        precondition(store.usingPreviewCatalog)
        precondition(store.continueListening.isEmpty)

        let book = store.audiobooks[0]
        let chapter = book.chapters[0]
        let source = store.beginAudiobook(book.id, chapterID: chapter.id)
        precondition(source == nil, "Preview catalog has no stream URLs")
        precondition(store.audiobook(id: book.id)?.hasProgress == true)
        precondition(!store.continueListening.isEmpty)

        store.updateAudiobookProgress(bookID: book.id, chapterID: chapter.id, positionSeconds: 120)
        precondition(abs((store.audiobook(id: book.id)?.resumePositionSeconds ?? 0) - 120) < 0.01)

        store.toggleAudiobookFavorite(book.id)
        precondition(store.isAudiobookFavorite(book.id))
        precondition(store.favoriteAudiobooks.contains { $0.id == book.id })

        let episode = store.podcastEpisodes[0]
        precondition(store.beginPodcastEpisode(episode.id) == nil)
        precondition(store.podcastEpisodes.first { $0.id == episode.id }?.hasProgress == true)

        store.markPodcastPlayed(episode.id)
        precondition(store.podcastEpisodes.first { $0.id == episode.id }?.isPlayed == true)

        store.togglePodcastShowFavorite(store.podcastShows[0].id)
        precondition(store.isPodcastShowFavorite(store.podcastShows[0].id))

        // Reload from the same defaults and confirm progress/favorites survive.
        let reloaded = HayReelListenStore(defaults: defaults, seedPreview: true)
        precondition(reloaded.audiobook(id: book.id)?.hasProgress == true)
        precondition(reloaded.isAudiobookFavorite(book.id))
        precondition(reloaded.isPodcastShowFavorite(store.podcastShows[0].id))
        precondition(reloaded.settingsLabel.contains("in progress"))
    }

    private static func testPlaybackSourceGating() {
        precondition(HayReelAudioPresentation.playbackSource(url: nil) == nil)
        let url = URL(string: "https://cdn.example/chapter.m4a")!
        let source = HayReelAudioPresentation.playbackSource(url: url)
        precondition(source?.url == url)
        precondition(source?.mode == .directPlay)
        precondition(source?.isLive == false)
        precondition(source?.audioCodec == "m4a")
    }
}
