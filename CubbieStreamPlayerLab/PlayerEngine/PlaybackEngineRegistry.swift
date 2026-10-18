import Foundation

/// The engines Kyro can construct today. The raw value is stable for future
/// settings persistence; engine selection remains owned by PlaybackViewModel.
enum PlaybackEngineKind: String, CaseIterable, Identifiable {
    case aether
    case appleSystemPlayer

    var id: String { rawValue }
}

enum PlaybackCapabilitySupport: String, Codable {
    case supported
    case unsupported
    case unknown
}

/// Describes the behavior implemented by an engine, rather than the maximum
/// capability of the underlying framework.
struct EngineCapabilities: Equatable, Codable {
    let supportedContainers: Set<String>
    let supportedCodecs: Set<String>
    let httpAuthentication: PlaybackCapabilitySupport
    let subtitles: PlaybackCapabilitySupport
    let pictureInPicture: PlaybackCapabilitySupport
    let airPlay: PlaybackCapabilitySupport

    static let aether = EngineCapabilities(
        supportedContainers: ["mkv", "mp4", "m4v", "mov", "webm", "avi", "ts", "mpegts", "asf", "wmv", "flv", "ogg", "ogv"],
        supportedCodecs: [],
        httpAuthentication: .supported,
        subtitles: .supported,
        pictureInPicture: .supported,
        airPlay: .unknown)

    static let appleSystemPlayer = EngineCapabilities(
        supportedContainers: ["mp4", "m4v", "mov", "hls"],
        supportedCodecs: [],
        httpAuthentication: .unsupported,
        subtitles: .unsupported,
        pictureInPicture: .unsupported,
        airPlay: .unknown)
}

/// A small construction boundary for future engines such as VLC. It does not
/// participate in current selection or fallback behavior.
@MainActor
struct PlaybackEngineRegistry {
    static let `default` = PlaybackEngineRegistry()

    func capabilities(for kind: PlaybackEngineKind) -> EngineCapabilities {
        switch kind {
        case .aether: .aether
        case .appleSystemPlayer: .appleSystemPlayer
        }
    }

    func makeEngine(_ kind: PlaybackEngineKind) throws -> any StreamPlaybackEngine {
        switch kind {
        case .aether: return try AetherPlaybackEngine()
        case .appleSystemPlayer: return NativeStreamPlaybackEngine()
        }
    }
}
