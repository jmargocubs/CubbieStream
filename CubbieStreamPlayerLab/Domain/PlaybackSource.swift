import Foundation

enum PlaybackReportEvent: Equatable, Sendable {
    case start(positionTicks: Int64?, isPaused: Bool)
    case progress(positionTicks: Int64, isPaused: Bool)
    case stop(positionTicks: Int64?)
}

protocol PlaybackReportTransport: Sendable {
    func send(_ event: PlaybackReportEvent) async throws
}

enum PlaybackMode: String {
    case directPlay = "Direct play"
    case directStream = "Direct stream"
    case transcoding = "Transcoding / HLS"
}

/// Kept on the resolved source so an older player cannot record a newer tap's timing.
struct PlaybackStartupTiming {
    let startedAt: UInt64
    let sourceReadyMilliseconds: Int

    init(startedAt: UInt64) {
        self.startedAt = startedAt
        sourceReadyMilliseconds = Int((DispatchTime.now().uptimeNanoseconds - startedAt) / 1_000_000)
    }

    func firstPlayingMilliseconds() -> Int {
        Int((DispatchTime.now().uptimeNanoseconds - startedAt) / 1_000_000)
    }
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
    let reporting: (any PlaybackReportTransport)?
    var startupTiming: PlaybackStartupTiming?
    /// Source second where a resumed server HLS playlist begins; the engine keeps item time.
    /// shortcut: a seek before it is ignored, reopen the stream there if users need that.
    var timelineOrigin: Double? = nil

    init(url: URL, httpHeaders: [String: String], mode: PlaybackMode, container: String,
         videoCodec: String, audioCodec: String, resolution: String, isLive: Bool = false,
         reporting: (any PlaybackReportTransport)? = nil) {
        self.url = url
        self.httpHeaders = httpHeaders
        self.mode = mode
        self.container = container
        self.videoCodec = videoCodec
        self.audioCodec = audioCodec
        self.resolution = resolution
        self.isLive = isLive
        self.reporting = reporting
    }

    static func live(url: URL) -> PlaybackSource {
        let ext = url.pathExtension.lowercased()
        return PlaybackSource(url: url, httpHeaders: [:], mode: .directPlay,
                              container: ext.isEmpty ? "Live stream" : ext,
                              videoCodec: "—", audioCodec: "—", resolution: "—", isLive: true)
    }

}
