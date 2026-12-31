import AetherEngine
import Combine
import Foundation
import Observation
import SwiftUI

/// Lean tvOS AetherEngine host for Live TV / Sports / Library playback.
/// Fresh shell code under `TV/` — does not reuse the iOS PlaybackCoordinator UI stack.
@MainActor
@Observable
final class HayReelPlayerController {
    enum Phase: Equatable {
        case idle
        case loading
        case playing
        case paused
        case rebuffering
        case stalled
        case ended
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var engineVersion: String = ""
    private(set) var activeURL: URL?
    /// Bumped when the AetherEngine instance is created so SwiftUI refreshes the surface.
    private(set) var surfaceGeneration = 0

    @ObservationIgnored private var engine: AetherEngine?
    @ObservationIgnored private var subscriptions = Set<AnyCancellable>()
    @ObservationIgnored private var loadGeneration = 0

    var hasEngine: Bool { engine != nil }

    var statusText: String {
        switch phase {
        case .idle: "Ready"
        case .loading: "Loading…"
        case .playing: "Playing"
        case .paused: "Paused"
        case .rebuffering: "Buffering…"
        case .stalled: "Reconnecting…"
        case .ended: "Ended"
        case .failed(let message): message
        }
    }

    var isPlaying: Bool {
        if case .playing = phase { return true }
        return false
    }

    var isBusy: Bool {
        switch phase {
        case .loading, .rebuffering, .stalled: true
        default: false
        }
    }

    @ViewBuilder
    var surface: some View {
        let _ = surfaceGeneration
        if let engine {
            AetherPlayerSurface(engine: engine)
                .ignoresSafeArea()
        } else {
            Color.black.ignoresSafeArea()
        }
    }

    func prepare() throws {
        if engine != nil { return }
        let next = try AetherEngine()
        engine = next
        engineVersion = AetherEngine.version
        surfaceGeneration += 1
        next.$playbackPhase
            .receive(on: RunLoop.main)
            .sink { [weak self] phase in
                self?.apply(enginePhase: phase)
            }
            .store(in: &subscriptions)
    }

    func play(url: URL, headers: [String: String] = [:], isLive: Bool) {
        loadGeneration += 1
        let generation = loadGeneration
        phase = .loading
        activeURL = url

        Task { @MainActor in
            do {
                try prepare()
                guard generation == loadGeneration, let engine else { return }
                var options = LoadOptions(
                    httpHeaders: headers,
                    isLive: isLive,
                    liveJoinProfile: .fastZap,
                    autoplay: true
                )
                // Remote HLS IPTV playlists need headers on the AVURLAsset path.
                if url.pathExtension.lowercased() == "m3u8" || isLive {
                    options.nativeRemoteHLS = true
                }
                _ = try await engine.load(url: url, startPosition: nil, options: options)
                guard generation == loadGeneration else { return }
                engine.play()
            } catch is CancellationError {
                return
            } catch {
                guard generation == loadGeneration else { return }
                phase = .failed(Self.describe(error))
            }
        }
    }

    func togglePlayPause() {
        guard let engine else { return }
        switch phase {
        case .playing, .rebuffering:
            engine.pause()
        case .paused, .ended:
            engine.play()
        case .failed:
            if let activeURL {
                play(url: activeURL, isLive: true)
            }
        default:
            break
        }
    }

    func stop() {
        loadGeneration += 1
        engine?.stop()
        activeURL = nil
        phase = .idle
    }

    func fail(_ message: String) {
        loadGeneration += 1
        engine?.stop()
        activeURL = nil
        phase = .failed(message)
    }

    private func apply(enginePhase: PlaybackPhase) {
        switch enginePhase {
        case .idle:
            phase = .idle
        case .loading, .seeking:
            phase = .loading
        case .playing:
            phase = .playing
        case .paused:
            phase = .paused
        case .rebuffering:
            phase = .rebuffering
        case .stalled:
            phase = .stalled
        case .ended:
            phase = .ended
        case .error(let message):
            let detail = engine?.errorInfo.map { info in
                let code = info.underlyingCode.map { " (code \($0))" } ?? ""
                return "\(info.kind.rawValue)\(code)"
            } ?? message
            phase = .failed(detail.isEmpty ? message : detail)
        }
    }

    private static func describe(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        return error.localizedDescription
    }
}
