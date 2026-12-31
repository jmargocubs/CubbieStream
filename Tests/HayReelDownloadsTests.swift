import Foundation

@main
struct HayReelDownloadsTests {
    @MainActor static func main() async {
        testEligibility()
        testEpisodeLabel()
        testRecordIdentity()
        testLocalPlaybackFromManifest()
        await testHLSMarkedUnsupported()
        print("HayReelDownloadsTests passed")
    }

    private static func testEligibility() {
        precondition(HayReelDownloadPresentation.canEnqueue(kind: .movie))
        precondition(HayReelDownloadPresentation.canEnqueue(kind: .episode))
        precondition(!HayReelDownloadPresentation.canEnqueue(kind: .series))
        precondition(!HayReelDownloadPresentation.canEnqueue(kind: .live))

        let file = PlaybackSource(url: URL(string: "https://cdn.example/movie.mp4")!,
                                  httpHeaders: ["X-Token": "a"], mode: .directPlay,
                                  container: "mp4", videoCodec: "h264", audioCodec: "aac",
                                  resolution: "1080p")
        precondition(HayReelDownloadPresentation.isOfflineEligible(source: file))

        let hls = PlaybackSource(url: URL(string: "https://cdn.example/movie.m3u8")!,
                                 httpHeaders: [:], mode: .directStream,
                                 container: "hls", videoCodec: "h264", audioCodec: "aac",
                                 resolution: "1080p")
        precondition(!HayReelDownloadPresentation.isOfflineEligible(source: hls))

        let live = PlaybackSource.live(url: URL(string: "https://cdn.example/live.ts")!)
        precondition(!HayReelDownloadPresentation.isOfflineEligible(source: live))

        let transcode = PlaybackSource(url: URL(string: "https://cdn.example/stream")!,
                                       httpHeaders: [:], mode: .transcoding,
                                       container: "hls", videoCodec: "h264", audioCodec: "aac",
                                       resolution: "720p")
        precondition(!HayReelDownloadPresentation.isOfflineEligible(source: transcode))
        precondition(HayReelDownloadPresentation.fileExtension(for: file) == "mp4")
    }

    private static func testEpisodeLabel() {
        let label = HayReelDownloadPresentation.episodeLabel(
            seriesName: "Show", season: 2, episode: 4, title: "Pilot")
        precondition(label == "Show · S02E04")
        precondition(HayReelDownloadPresentation.byteString(1_024) ==
                     ByteCountFormatter.string(fromByteCount: 1_024, countStyle: .file))
    }

    private static func testRecordIdentity() {
        let movie = MediaItem(id: "m1", title: "Film", subtitle: "2024", kind: .movie,
                              imageURL: nil, accent: "#fff")
        let record = HayReelDownloadPresentation.makeRecord(from: movie, providerScope: "scope-a")
        precondition(record.id == "scope-a|m1")
        precondition(record.state == .queued)
        precondition(record.kind == .movie)
    }

    @MainActor
    private static func testLocalPlaybackFromManifest() {
        let suite = "HayReelDownloadsTests.\(UUID().uuidString)"
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(suite, isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: root)
            UserDefaults().removePersistentDomain(forName: suite)
        }

        let movie = MediaItem(id: "offline-1", title: "Offline Film", subtitle: "2024",
                              kind: .movie, imageURL: nil, accent: "#fff")
        let relative = "ready-file.mp4"
        let fileURL = root.appendingPathComponent(relative)
        try! Data("offline-bytes".utf8).write(to: fileURL)

        var ready = HayReelDownloadPresentation.makeRecord(from: movie, providerScope: "lib")
        ready.state = .ready
        ready.progress = 1
        ready.localRelativePath = relative
        ready.byteCount = 13
        try! JSONEncoder().encode([ready]).write(to: root.appendingPathComponent("manifest.json"))

        let defaults = UserDefaults(suiteName: suite)!
        let store = HayReelDownloadStore(defaults: defaults, rootDirectory: root)
        precondition(store.ready.count == 1)
        precondition(store.localFileURL(for: store.ready[0])?.lastPathComponent == relative)
        let local = store.localPlaybackSource(mediaID: "offline-1", providerScope: "lib")
        precondition(local?.mode == .directPlay)
        precondition(local?.url.lastPathComponent == relative)
        precondition(local?.resolution == "Offline")
        store.remove(id: ready.id)
        precondition(store.ready.isEmpty)
        precondition(!FileManager.default.fileExists(atPath: fileURL.path))
    }

    @MainActor
    private static func testHLSMarkedUnsupported() async {
        let suite = "HayReelDownloadsHLS.\(UUID().uuidString)"
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(suite, isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: root)
            UserDefaults().removePersistentDomain(forName: suite)
        }

        let defaults = UserDefaults(suiteName: suite)!
        let store = HayReelDownloadStore(defaults: defaults, rootDirectory: root)
        store.resolveSource = { _ in
            PlaybackSource(url: URL(string: "https://cdn.example/show.m3u8")!,
                           httpHeaders: [:], mode: .directStream,
                           container: "hls", videoCodec: "h264", audioCodec: "aac",
                           resolution: "1080p")
        }
        let episode = MediaItem(id: "ep1", title: "Ep", subtitle: "S01E01", kind: .episode,
                                imageURL: nil, accent: "#fff", seriesName: "Series",
                                seasonNumber: 1, episodeNumber: 1)
        _ = store.enqueue(episode, providerScope: "lib")

        for _ in 0..<40 {
            if store.record(forMediaID: "ep1", scope: "lib")?.state == .unsupported { break }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        precondition(store.record(forMediaID: "ep1", scope: "lib")?.state == .unsupported,
                     "HLS titles must be marked unsupported offline")
    }
}
