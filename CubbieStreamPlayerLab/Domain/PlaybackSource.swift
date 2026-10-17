import Foundation

enum PlaybackMode: String {
    case directPlay = "Direct play"
    case directStream = "Direct stream"
    case transcoding = "Transcoding / HLS"
}

struct PlaybackSource {
    let url: URL
    let httpHeaders: [String: String]
    let mode: PlaybackMode
    let container: String
    let videoCodec: String
    let audioCodec: String
    let resolution: String
    let isLive: Bool

    init(url: URL, httpHeaders: [String: String], mode: PlaybackMode, container: String,
         videoCodec: String, audioCodec: String, resolution: String, isLive: Bool = false) {
        self.url = url
        self.httpHeaders = httpHeaders
        self.mode = mode
        self.container = container
        self.videoCodec = videoCodec
        self.audioCodec = audioCodec
        self.resolution = resolution
        self.isLive = isLive
    }

    static func live(url: URL) -> PlaybackSource {
        let ext = url.pathExtension.lowercased()
        return PlaybackSource(url: url, httpHeaders: [:], mode: .directPlay,
                              container: ext.isEmpty ? "Live stream" : ext,
                              videoCodec: "—", audioCodec: "—", resolution: "—", isLive: true)
    }

    // Pure selection keeps the server's source order and never invents an endpoint.
    static func select(from info: JellyfinPlaybackInfo, client: JellyfinAPIClient) throws -> PlaybackSource {
        if let source = info.mediaSources.first(where: { $0.supportsDirectPlay && $0.directStreamUrl?.isEmpty == false && $0.isAetherCompatible }) {
            return try make(source, path: source.directStreamUrl!, mode: .directPlay, client: client)
        }
        if let source = info.mediaSources.first(where: { $0.supportsDirectStream && $0.directStreamUrl?.isEmpty == false }) {
            return try make(source, path: source.directStreamUrl!, mode: .directStream, client: client)
        }
        if let source = info.mediaSources.first(where: { $0.supportsTranscoding && $0.transcodingUrl?.isEmpty == false }) {
            return try make(source, path: source.transcodingUrl!, mode: .transcoding, client: client)
        }
        let reason = info.errorCode.map { " (\($0))" } ?? ""
        throw JellyfinAPIError.invalidPlayback("Silo offered no supported playback URL\(reason). Try another media version or check server transcoding availability.")
    }

    private static func make(_ source: JellyfinMediaSource, path: String, mode: PlaybackMode, client: JellyfinAPIClient) throws -> PlaybackSource {
        let video = source.mediaStreams?.first { $0.type.caseInsensitiveCompare("Video") == .orderedSame }
        let audio = source.mediaStreams?.first { $0.type.caseInsensitiveCompare("Audio") == .orderedSame }
        let resolution = (video?.width).flatMap { width in video?.height.map { "\(width)×\($0)" } } ?? "—"
        let deliveredContainer = switch mode {
        case .directPlay: source.container ?? "—"
        case .directStream: "MP4 remux"
        case .transcoding: "HLS"
        }
        return PlaybackSource(url: try client.resolvedPlaybackURL(path), httpHeaders: client.playbackHeaders, mode: mode,
                              container: deliveredContainer,
                              videoCodec: video?.codec ?? "—", audioCodec: audio?.codec ?? "—", resolution: resolution)
    }
}

private extension JellyfinMediaSource {
    var isAetherCompatible: Bool {
        guard let container else { return true }
        return ["mkv", "mp4", "m4v", "mov", "webm", "avi", "ts", "mpegts", "asf", "wmv", "flv", "ogg", "ogv"].contains(container.lowercased())
    }
}
