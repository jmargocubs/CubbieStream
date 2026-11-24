import Foundation

/// Explicit policy supplied by the application after checking the user's entitlement.
struct PlexPlaybackPolicy {
    let relay: Bool
    let relayLimitKbps: Int?
    let remotePlaybackAllowed: Bool
    let selectedMediaID: Int?

    static let direct = PlexPlaybackPolicy(relay: false, relayLimitKbps: nil,
                                          remotePlaybackAllowed: true, selectedMediaID: nil)
}

struct PlexPlaybackService {
    let api: PlexAPIClient

    func versions(session: MediaServerSession, itemID: String) async throws -> [PlexContainer.MediaVersion] {
        let body = try await api.container("library/metadata/\(itemID)", server: session.serverURL, token: session.credential)
        guard let item = body.Metadata?.first, item.type == "movie" || item.type == "episode" else {
            throw PlexError.unsupportedPlayback
        }
        return item.Media ?? []
    }

    func source(session: MediaServerSession, itemID: String, policy: PlexPlaybackPolicy) async throws -> PlaybackSource {
        guard policy.remotePlaybackAllowed else { throw PlexError.unsupportedPlayback }
        let available = try await versions(session: session, itemID: itemID)
        guard let media = policy.selectedMediaID.flatMap({ id in available.first { $0.id == id } }) ?? available.first,
              let part = media.Part?.first else { throw PlexError.unsupportedPlayback }
        let bitrate = media.bitrate ?? Int.max
        let capped = policy.relayLimitKbps
        if policy.relay && (capped ?? 0) <= 0 { throw PlexError.unsupportedPlayback }
        let headers = ["X-Plex-Token": session.credential, "X-Plex-Client-Identifier": api.clientIdentifier]
        let reporter = PlexProgressReporter(api: api, server: session.serverURL,
                                            token: session.credential, itemID: itemID)
        if !policy.relay || bitrate <= (capped ?? 0) {
            if let key = part.key, key.hasPrefix("/library/parts/"),
               let url = URL(string: key, relativeTo: session.serverURL)?.absoluteURL {
                return PlaybackSource(url: url, httpHeaders: headers, mode: .directPlay,
                                      container: media.container ?? part.container ?? "unknown",
                                      videoCodec: media.videoCodec ?? "unknown", audioCodec: media.audioCodec ?? "unknown",
                                      resolution: media.videoResolution ?? "unknown", reporting: reporter)
            }
        }
        // The server decides whether it can remux or transcode. Do not guess a stream URL or
        // promise Relay playback if its bandwidth ceiling cannot be negotiated.
        guard let cap = capped, cap > 0 else { throw PlexError.unsupportedPlayback }
        let query = [URLQueryItem(name: "path", value: "/library/metadata/\(itemID)"),
                     URLQueryItem(name: "mediaIndex", value: String(available.firstIndex { $0.id == media.id } ?? 0)),
                     URLQueryItem(name: "partIndex", value: "0"),
                     URLQueryItem(name: "protocol", value: "hls"),
                     URLQueryItem(name: "maxVideoBitrate", value: String(cap)),
                     URLQueryItem(name: "videoQuality", value: "100"),
                     URLQueryItem(name: "directPlay", value: "0"),
                     URLQueryItem(name: "directStream", value: "1")]
        let url = session.serverURL.appending(path: "video/:/transcode/universal/start.m3u8").appending(queryItems: query)
        return PlaybackSource(url: url, httpHeaders: headers, mode: .transcoding, container: "hls",
                              videoCodec: "h264", audioCodec: "aac", resolution: "Auto (Relay limited)",
                              reporting: reporter)
    }
}

struct PlexProgressReporter: PlaybackReportTransport {
    let api: PlexAPIClient
    let server: URL
    let token: String
    let itemID: String

    func send(_ event: PlaybackReportEvent) async throws {
        let state: String
        let ticks: Int64
        switch event {
        case .start(let position, let paused): state = paused ? "paused" : "playing"; ticks = position ?? 0
        case .progress(let position, let paused): state = paused ? "paused" : "playing"; ticks = position
        case .stop(let position): state = "stopped"; ticks = position ?? 0
        }
        let query = [URLQueryItem(name: "ratingKey", value: itemID),
                     URLQueryItem(name: "key", value: "/library/metadata/\(itemID)"),
                     URLQueryItem(name: "state", value: state),
                     URLQueryItem(name: "time", value: String(max(0, ticks / 10_000)))]
        let url = server.appending(path: ":/timeline").appending(queryItems: query)
        _ = try await api.request(url, token: token)
    }
}
