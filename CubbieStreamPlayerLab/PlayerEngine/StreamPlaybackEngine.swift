import AetherEngine
import AVKit
import Combine
import SwiftUI

@MainActor
protocol StreamPlaybackEngine: AnyObject {
    var name: String { get }
    var capabilities: EngineCapabilities { get }
    var surface: AnyView { get }
    var diagnostics: PlayerDiagnostics { get }
    var volume: Float { get set }
    var onDiagnosticsChanged: ((PlayerDiagnostics) -> Void)? { get set }
    func load(_ source: PlaybackSource, startPosition: TimeInterval?) async throws
    func play()
    func pause()
    func seek(to seconds: TimeInterval) async
    func stop()

    var audioTracks: [PlaybackTrackItem] { get }
    var activeAudioTrackID: Int? { get }
    func selectAudioTrack(id: Int)

    var subtitleTracks: [PlaybackTrackItem] { get }
    var activeSubtitleTrackID: Int? { get }
    var isSubtitleActive: Bool { get }
    func selectSubtitleTrack(id: Int?)

    var videoGravity: AVLayerVideoGravity { get set }
    var playbackSpeed: Float { get set }
    var decoderInfo: String { get }
    var streamBitrate: Int64 { get }
    var droppedFrames: Int? { get }
    var isAudioOnlyBackend: Bool { get }
}

@MainActor
final class AetherPlaybackEngine: StreamPlaybackEngine {
    var name: String { "AetherEngine \(AetherEngine.version)" }
    let capabilities = EngineCapabilities.aether
    let player: AetherEngine
    private let cachedSurface: AnyView
    var surface: AnyView { cachedSurface }
    var isAudioOnlyBackend: Bool {
        if case .audio = player.playbackBackend { return true }
        return false
    }
    var volume: Float {
        get { player.volume }
        set { player.volume = min(1, max(0, newValue)) }
    }
    private(set) var diagnostics = PlayerDiagnostics()
    var onDiagnosticsChanged: ((PlayerDiagnostics) -> Void)?
    private var subscriptions = Set<AnyCancellable>()
    private var wasStalled = false

    var audioTracks: [PlaybackTrackItem] {
        player.audioTracks.map { track in
            PlaybackTrackItem(
                id: track.id,
                name: track.name,
                language: track.language,
                codec: track.codec,
                channels: track.channels,
                isDefault: track.isDefault,
                isForced: track.isForced,
                isHearingImpaired: track.isHearingImpaired,
                isAtmos: track.isAtmos,
                isDTSX: track.isDTSX,
                isExternal: track.isExternal
            )
        }
    }

    var activeAudioTrackID: Int? {
        player.activeAudioTrackIndex
    }

    func selectAudioTrack(id: Int) {
        player.selectAudioTrack(index: id)
    }

    var subtitleTracks: [PlaybackTrackItem] {
        player.subtitleTracks.map { track in
            PlaybackTrackItem(
                id: track.id,
                name: track.name,
                language: track.language,
                codec: track.codec,
                channels: track.channels,
                isDefault: track.isDefault,
                isForced: track.isForced,
                isHearingImpaired: track.isHearingImpaired,
                isAtmos: track.isAtmos,
                isDTSX: track.isDTSX,
                isExternal: track.isExternal
            )
        }
    }

    var activeSubtitleTrackID: Int? {
        player.isSubtitleActive ? player.activeSubtitleTrackIndex : nil
    }

    var isSubtitleActive: Bool {
        player.isSubtitleActive
    }

    func selectSubtitleTrack(id: Int?) {
        if let id {
            player.selectSubtitleTrack(index: id)
        } else {
            player.clearSubtitle()
        }
    }

    var videoGravity: AVLayerVideoGravity {
        get { player.videoGravity }
        set { player.videoGravity = newValue }
    }

    private var currentSpeed: Float = 1.0

    var playbackSpeed: Float {
        get { currentSpeed }
        set {
            currentSpeed = newValue
            player.setRate(newValue)
        }
    }

    var decoderInfo: String {
        switch player.videoRoute {
        case .loopback, .remoteBypass:
            return "Native (AVPlayer)"
        case .software:
            return "Software (FFmpeg / dav1d)"
        case .audio, .none:
            return ""
        }
    }

    var streamBitrate: Int64 {
        if let active = player.audioTracks.first(where: { $0.id == player.activeAudioTrackIndex }) {
            return active.bitrate
        }
        return 0
    }

    var droppedFrames: Int? {
        nil
    }

    init() throws {
        let player = AetherEngine()
        self.player = player
        cachedSurface = AnyView(AetherPlayerSurface(engine: player))
        player.$playbackPhase.sink { [weak self] phase in
            guard let self else { return }
            switch phase {
            case .idle: self.diagnostics.state = .idle; self.diagnostics.streamPhase = .normal
            case .loading: self.diagnostics.state = .loading; self.diagnostics.streamPhase = .normal
            case .playing: self.diagnostics.state = .playing; self.diagnostics.streamPhase = .normal
            case .paused: self.diagnostics.state = .paused; self.diagnostics.streamPhase = .normal
            case .seeking: self.diagnostics.state = .loading; self.diagnostics.streamPhase = .normal
            case .rebuffering:
                self.diagnostics.state = .loading
                self.diagnostics.streamPhase = .rebuffering
            case .stalled(let reconnecting):
                self.diagnostics.state = .loading
                self.diagnostics.streamPhase = reconnecting ? .stalledReconnecting : .stalledReconnectExhausted
            case .ended: self.diagnostics.state = .stopped; self.diagnostics.streamPhase = .normal
            case .error:
                self.diagnostics.streamPhase = .normal
                PlaybackRouteReport.shared.recordEngineStateFailure(code: self.player.errorInfo?.underlyingCode,
                                                                   ffmpegCode: self.player.errorInfo?.ffmpegErrorCode)
                let kind = self.player.errorInfo?.kind.rawValue ?? "unknown"
                let code = self.player.errorInfo?.underlyingCode.map { ", code \($0)" } ?? ""
                self.diagnostics.lastError = "Playback error (\(kind)\(code))."
                self.diagnostics.state = .failed(self.diagnostics.lastError!)
            }
            let isStall = {
                switch phase { case .rebuffering, .stalled: true; default: false }
            }()
            if isStall && !self.wasStalled { self.diagnostics.stallCount += 1 }
            self.wasStalled = isStall
            self.diagnostics.isBuffering = {
                switch phase { case .loading, .seeking, .rebuffering, .stalled: true; default: false }
            }()
            self.publish()
        }.store(in: &subscriptions)
        player.clock.$currentTime.sink { [weak self] time in
            guard let self else { return }
            self.diagnostics.currentTime = time.isFinite ? max(0, time) : 0
            self.diagnostics.bufferedDuration = max(0, self.player.clock.bufferedPosition - self.diagnostics.currentTime)
            self.publish()
        }.store(in: &subscriptions)
        player.$duration.sink { [weak self] duration in
            guard let self else { return }
            self.diagnostics.duration = duration.isFinite ? max(0, duration) : 0
            self.publish()
        }.store(in: &subscriptions)
        player.clock.$bufferedPosition.sink { [weak self] position in
            guard let self else { return }
            self.diagnostics.bufferedDuration = max(0, position - self.diagnostics.currentTime)
            self.publish()
        }.store(in: &subscriptions)
        player.$audioTracks.sink { [weak self] _ in
            self?.publish()
        }.store(in: &subscriptions)
        player.$subtitleTracks.sink { [weak self] _ in
            self?.publish()
        }.store(in: &subscriptions)
        player.$activeAudioTrackIndex.sink { [weak self] _ in
            self?.publish()
        }.store(in: &subscriptions)
        player.$activeSubtitleTrackIndex.sink { [weak self] _ in
            self?.publish()
        }.store(in: &subscriptions)
        player.$isSubtitleActive.sink { [weak self] _ in
            self?.publish()
        }.store(in: &subscriptions)
    }

    func load(_ source: PlaybackSource, startPosition: TimeInterval? = nil) async throws {
        diagnostics.state = .loading
        publish()
        // Server HLS (remux/transcode) must bypass the FFmpeg probe and play
        // natively, matching the known-good Kyro route; probing an m3u8 as a
        // media file crashes before any segment fetch. Host owns transport,
        // so autoplay stays off and PlaybackViewModel calls play() itself.
        let container = source.container.lowercased()
        let isHLS = container == "hls" || container == "m3u8"
            || source.url.pathExtension.lowercased() == "m3u8"
            || source.mode == .transcoding
        let stage: PlaybackRouteReport.Stage = isHLS ? .stream_load_hls : .stream_load_probe
        PlaybackStartupTrace.event(isHLS ? "aether_load_route_native_hls" : "aether_load_route_probe")
        PlaybackRouteReport.shared.recordStreamLoad(stage, source: source)
        do {
            try await player.load(url: source.url, startPosition: startPosition,
                                  options: .init(httpHeaders: source.httpHeaders,
                                                 isLive: source.isLive,
                                                 nativeRemoteHLS: isHLS,
                                                 timelineOrigin: isHLS ? source.timelineOrigin : nil,
                                                 autoplay: false))
            PlaybackRouteReport.shared.record(.aether, stage, .ready)
        } catch {
            PlaybackRouteReport.shared.recordFailure(.aether, stage, error: error)
            throw error
        }
    }

    func play() { player.play() }
    func pause() { player.pause() }
    func seek(to seconds: TimeInterval) async { await player.seek(to: seconds) }
    func stop() { player.stop() }
    private func publish() { onDiagnosticsChanged?(diagnostics) }
}

@MainActor
final class NativeStreamPlaybackEngine: StreamPlaybackEngine {
    let name = "AVPlayer"
    let capabilities = EngineCapabilities.appleSystemPlayer
    private let engine: AVPlayerEngine
    private let cachedSurface: AnyView
    var surface: AnyView { cachedSurface }
    var isAudioOnlyBackend: Bool { false }

    init() {
        let engine = AVPlayerEngine()
        self.engine = engine
        cachedSurface = AnyView(NativePlayerSurface(player: engine.player))
    }
    var volume: Float {
        get { engine.player.volume }
        set { engine.player.volume = min(1, max(0, newValue)) }
    }
    var diagnostics: PlayerDiagnostics { engine.diagnostics }
    var onDiagnosticsChanged: ((PlayerDiagnostics) -> Void)? {
        get { engine.onDiagnosticsChanged }
        set { engine.onDiagnosticsChanged = newValue }
    }

    var audioTracks: [PlaybackTrackItem] { [] }
    var activeAudioTrackID: Int? { nil }
    func selectAudioTrack(id: Int) {}

    var subtitleTracks: [PlaybackTrackItem] { [] }
    var activeSubtitleTrackID: Int? { nil }
    var isSubtitleActive: Bool { false }
    func selectSubtitleTrack(id: Int?) {}

    var videoGravity: AVLayerVideoGravity {
        get { .resizeAspect }
        set {}
    }

    var playbackSpeed: Float {
        get { engine.player.rate }
        set { engine.player.rate = newValue }
    }

    var decoderInfo: String {
        switch diagnostics.state {
        case .idle, .failed:
            return ""
        case .loading, .ready, .playing, .paused, .stopped:
            return "Native (AVPlayer)"
        }
    }
    var streamBitrate: Int64 { 0 }
    var droppedFrames: Int? { nil }

    func load(_ source: PlaybackSource, startPosition: TimeInterval? = nil) async throws {
        guard source.httpHeaders.isEmpty, source.timelineOrigin == nil else {
            throw JellyfinAPIError.invalidPlayback("Native fallback cannot safely authenticate this stream.")
        }
        try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        engine.load(url: source.url)
        if let startPosition { engine.seek(to: startPosition) }
    }
    func play() { engine.play() }
    func pause() { engine.pause() }
    func seek(to seconds: TimeInterval) async { engine.seek(to: seconds) }
    func stop() { engine.stop() }
}

private struct NativePlayerSurface: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.showsPlaybackControls = false
        controller.player = player
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        controller.player = player
    }
}
