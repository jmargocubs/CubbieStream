import AVFoundation
import Foundation

@MainActor
final class AVPlayerEngine: PlayerEngine {
    let player = AVPlayer()
    private(set) var diagnostics = PlayerDiagnostics()
    var onDiagnosticsChanged: ((PlayerDiagnostics) -> Void)?

    private var timeObserver: Any?
    private var itemStatusObservation: NSKeyValueObservation?
    private var keepUpObservation: NSKeyValueObservation?
    private var rateObservation: NSKeyValueObservation?

    init() {
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.diagnostics.currentTime = time.seconds.isFinite ? max(0, time.seconds) : 0
                self.updateDurationAndResolution()
                self.publish()
            }
        }

        rateObservation = player.observe(\.rate, options: [.initial, .new]) { [weak self] player, _ in
            Task { @MainActor in
                guard let self else { return }
                self.diagnostics.rate = player.rate
                if player.rate > 0 { self.diagnostics.state = .playing }
                self.publish()
            }
        }
    }

    deinit {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
    }

    func load(url: URL) {
        diagnostics = PlayerDiagnostics(state: .loading)
        publish()

        let item = AVPlayerItem(url: url)
        observe(item)
        player.replaceCurrentItem(with: item)
    }

    func play() {
        guard player.currentItem != nil else { return }
        player.play()
    }

    func pause() {
        player.pause()
        diagnostics.state = .paused
        publish()
    }

    func stop() {
        player.pause()
        player.seek(to: .zero)
        diagnostics.currentTime = 0
        diagnostics.state = .stopped
        publish()
    }

    func seek(to seconds: TimeInterval) {
        let target = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func observe(_ item: AVPlayerItem) {
        itemStatusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self else { return }
                switch item.status {
                case .readyToPlay:
                    self.diagnostics.state = .ready
                    self.updateDurationAndResolution()
                case .failed:
                    self.diagnostics.state = .failed(item.error?.localizedDescription ?? "Playback failed")
                case .unknown:
                    self.diagnostics.state = .loading
                @unknown default:
                    self.diagnostics.state = .failed("Unknown player state")
                }
                self.publish()
            }
        }

        keepUpObservation = item.observe(\.isPlaybackLikelyToKeepUp, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor in
                self?.diagnostics.isLikelyToKeepUp = item.isPlaybackLikelyToKeepUp
                self?.publish()
            }
        }
    }

    private func updateDurationAndResolution() {
        guard let item = player.currentItem else { return }
        let seconds = item.duration.seconds
        diagnostics.duration = seconds.isFinite ? max(0, seconds) : 0

        if let track = item.tracks.first(where: { $0.assetTrack?.mediaType == .video }),
           let assetTrack = track.assetTrack {
            let size = assetTrack.naturalSize.applying(assetTrack.preferredTransform)
            diagnostics.resolution = "\(Int(abs(size.width)))×\(Int(abs(size.height)))"
        }
    }

    private func publish() {
        onDiagnosticsChanged?(diagnostics)
    }
}
