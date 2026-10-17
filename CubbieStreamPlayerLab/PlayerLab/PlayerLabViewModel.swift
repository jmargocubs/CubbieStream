import Foundation
import Observation

@MainActor
@Observable
final class PlayerLabViewModel {
    let engine: PlayerEngine
    var urlText = "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_ts/master.m3u8"
    var diagnostics = PlayerDiagnostics()
    var seekPosition: Double = 0
    var errorMessage: String?
    private var isDraggingSeek = false

    convenience init() {
        self.init(engine: AVPlayerEngine())
    }

    init(engine: PlayerEngine) {
        self.engine = engine
        engine.onDiagnosticsChanged = { [weak self] diagnostics in
            guard let self else { return }
            self.diagnostics = diagnostics
            if !self.isDraggingSeek { self.seekPosition = diagnostics.currentTime }
        }
    }

    func load() {
        guard let url = URL(string: urlText), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            errorMessage = "Enter a valid HTTP or HTTPS media URL."
            return
        }
        errorMessage = nil
        engine.load(url: url)
    }

    func playPause() {
        diagnostics.state == .playing ? engine.pause() : engine.play()
    }

    func stop() { engine.stop() }
    func beginSeeking() { isDraggingSeek = true }

    func finishSeeking() {
        engine.seek(to: seekPosition)
        isDraggingSeek = false
    }
}
