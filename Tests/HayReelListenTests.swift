import Foundation

@main
struct HayReelListenTests {
    @MainActor static func main() async {
        testDurationAndLabels()
        testPreviewCatalogShape()
        testProgressAndFavorites()
        testPlaybackSourceGating()
        testPodcastRSSImport()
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

    @MainActor
    private static func testPodcastRSSImport() {
        let suite = "HayReelListenRSS.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = HayReelListenStore(defaults: defaults, seedPreview: true)
        let originalBookIDs = Set(store.audiobooks.map(\.id))
        let feedURL = URL(string: "https://feeds.example.test/show.xml?token=private")!
        func feed(title: String) -> Data {
            Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">
              <channel><title>Sample Show</title><itunes:author>Host Name</itunes:author>
                <item><title>\(title)</title><guid isPermaLink="false">episode-001</guid>
                  <pubDate>Wed, 01 Jan 2025 12:00:00 +0000</pubDate>
                  <enclosure url="https://media.example.test/episode.mp3" length="123" type="audio/mpeg"/>
                  <description><![CDATA[<p>Feed description</p>]]></description>
                  <itunes:duration>00:12:30</itunes:duration>
                </item>
                <item><title>Duplicate GUID</title><guid>episode-001</guid>
                  <enclosure url="https://media.example.test/duplicate.mp3"/>
                  <itunes:duration>00:12:30</itunes:duration></item>
                <item><title>Bad duration</title><guid>episode-bad</guid>
                  <enclosure url="https://media.example.test/bad.mp3"/>
                  <itunes:duration>00:NaN:30</itunes:duration></item>
              </channel>
            </rss>
            """.utf8)
        }

        let show = try! store.importPodcastFeed(data: feed(title: "First title"), feedURL: feedURL)
        precondition(show.title == "Sample Show")
        precondition(!show.id.contains("token"))
        precondition(Set(store.audiobooks.map(\.id)) == originalBookIDs)
        precondition(store.podcastEpisodes.contains { $0.title == "First title" })
        let episode = store.podcastEpisodes.first { $0.title == "First title" }!
        precondition(episode.durationSeconds == 750)
        precondition(episode.streamURL?.absoluteString == "https://media.example.test/episode.mp3")
        precondition(episode.overview == "<p>Feed description</p>")
        precondition(store.podcastEpisodes.filter { $0.showID == show.id }.count == 1,
                     "Duplicate GUIDs and malformed durations must be ignored")
        store.togglePodcastShowFavorite(show.id)
        store.updatePodcastProgress(episodeID: episode.id, positionSeconds: 101)

        let refreshed = try! store.importPodcastFeed(data: feed(title: "Updated title"), feedURL: feedURL)
        precondition(refreshed.id == show.id)
        precondition(store.podcastEpisodes.filter { $0.showID == show.id }.count == 1)
        let refreshedEpisode = store.podcastEpisodes.first { $0.showID == show.id }!
        precondition(refreshedEpisode.id == episode.id)
        precondition(refreshedEpisode.title == "Updated title")
        precondition(refreshedEpisode.resumePositionSeconds == 101)
        precondition(store.isPodcastShowFavorite(show.id))
        precondition(Set(store.audiobooks.map(\.id)) == originalBookIDs)
        precondition(!store.usingPreviewCatalog)
        let otherURL = URL(string: "https://feeds.example.test/show.xml?show=another")!
        let other = try! store.importPodcastFeed(data: feed(title: "Other show episode"), feedURL: otherURL)
        precondition(other.id != show.id && store.podcastShow(id: show.id) != nil,
                     "Query-routed feeds are independent even when they share a path")
        let withoutDuration = String(decoding: feed(title: "Unknown duration"), as: UTF8.self)
            .replacingOccurrences(of: "<itunes:duration>00:12:30</itunes:duration>", with: "")
        let unknownDuration = try! store.importPodcastFeed(data: Data(withoutDuration.utf8), feedURL: otherURL)
        let durationlessEpisode = store.episodes(forShow: unknownDuration.id).first!
        store.updatePodcastProgress(episodeID: durationlessEpisode.id, positionSeconds: 30)
        precondition(store.episodes(forShow: unknownDuration.id).first?.resumePositionSeconds == 30)
        precondition(store.episodes(forShow: unknownDuration.id).first?.isPlayed == false)

        do {
            _ = try HayReelPodcastRSS.parse(Data("<rss><channel></channel></rss>".utf8), feedURL: feedURL)
            preconditionFailure("RSS without a channel title must fail")
        } catch HayReelPodcastFeedError.missingChannelTitle { } catch { preconditionFailure("Unexpected RSS error: \(error)") }
        do {
            _ = try HayReelPodcastRSS.parse(Data("<rss><wrapper><channel><title>Nested</title></channel></wrapper></rss>".utf8), feedURL: feedURL)
            preconditionFailure("Nested channel elements must not be treated as RSS channel data")
        } catch HayReelPodcastFeedError.malformedXML { } catch { preconditionFailure("Unexpected RSS error: \(error)") }
        do {
            _ = try HayReelPodcastRSS.parse(feed(title: "x"), feedURL: URL(string: "http://feeds.example.test/show.xml")!)
            preconditionFailure("Non-HTTPS feed URLs must fail")
        } catch HayReelPodcastFeedError.invalidFeedURL { } catch { preconditionFailure("Unexpected RSS error: \(error)") }
        let authenticatedEnclosure = Data("""
        <rss><channel><title>Auth Show</title><item><title>Private</title><guid>auth-episode</guid>
          <enclosure url="https://user:pass@media.example.test/file.mp3"/>
        </item></channel></rss>
        """.utf8)
        let rejected = try! HayReelPodcastRSS.parse(authenticatedEnclosure,
            feedURL: URL(string: "https://feeds.example.test/auth.xml")!)
        precondition(rejected.episodes.isEmpty, "Authenticated enclosure URLs must be rejected")
        do {
            _ = try HayReelPodcastRSS.parse(feed(title: "x"), feedURL: URL(string: "https://user:pass@feeds.example.test/show.xml")!)
            preconditionFailure("Authenticated feed URLs must fail")
        } catch HayReelPodcastFeedError.invalidFeedURL { } catch { preconditionFailure("Unexpected RSS error: \(error)") }
    }
}
