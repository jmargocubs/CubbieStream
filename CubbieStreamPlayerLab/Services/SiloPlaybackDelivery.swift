import Foundation

/// The v3 server plan's delivery is authoritative. Match only documented wire values;
/// never infer policy from URL shape, codec, container, or partial string matches.
enum SiloPlaybackDelivery {
    static func mode(for delivery: String) -> PlaybackMode {
        switch delivery {
        case "original_http":
            return .directPlay
        case "server_remux_progressive", "server_remux_hls":
            return .directStream
        case "server_transcode_hls":
            return .transcoding
        default:
            // Preserve existing behavior for older or unknown server values. This mode
            // also affects engine routing, so do not force HLS for unknown values.
            if delivery.contains("transcode") { return .transcoding }
            return delivery.contains("remux") ? .directStream : .directPlay
        }
    }
}

