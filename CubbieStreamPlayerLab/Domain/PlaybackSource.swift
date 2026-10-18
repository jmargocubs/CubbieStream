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

}
