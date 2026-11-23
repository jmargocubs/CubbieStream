import AVFoundation
import Foundation

enum PlayerEngineState: Equatable {
    case idle
    case loading
    case ready
    case playing
    case paused
    case stopped
    case failed(String)

    var label: String {
        switch self {
        case .idle: "Idle"
        case .loading: "Loading"
        case .ready: "Ready"
        case .playing: "Playing"
        case .paused: "Paused"
        case .stopped: "Stopped"
        case .failed(let message): "Error: \(message)"
        }
    }
}

struct PlayerDiagnostics: Equatable {
    var state: PlayerEngineState = .idle
    var currentTime: TimeInterval = 0
    var duration: TimeInterval = 0
    var rate: Float = 0
    var isLikelyToKeepUp = false
    var resolution = "—"
    var bufferedDuration: TimeInterval = 0
    var isBuffering = false
    var stallCount = 0
    var lastError: String?
    var streamPhase: StreamPlaybackDiagnosticPhase = .normal
}

enum StreamPlaybackDiagnosticPhase: Equatable {
    case normal
    case rebuffering
    case stalledReconnecting
    case stalledReconnectExhausted

    var label: String {
        switch self {
        case .normal: "Normal"
        case .rebuffering: "Rebuffering"
        case .stalledReconnecting: "Stalled · reconnecting"
        case .stalledReconnectExhausted: "Stalled · reconnect exhausted"
        }
    }
}

@MainActor
protocol PlayerEngine: AnyObject {
    var player: AVPlayer { get }
    var diagnostics: PlayerDiagnostics { get }
    var onDiagnosticsChanged: ((PlayerDiagnostics) -> Void)? { get set }

    func load(url: URL)
    func play()
    func pause()
    func stop()
    func seek(to seconds: TimeInterval)
}
