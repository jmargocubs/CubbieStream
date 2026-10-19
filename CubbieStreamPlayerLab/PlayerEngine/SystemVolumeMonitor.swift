import AVFAudio
import Observation

/// Watches the current output volume so the player can show a brightness-style indicator
/// while the level changes from the hardware buttons or AirPods. Kyro draws no volume control of
/// its own: the system owns volume. `outputVolume` is read-only and key-value observable, and
/// nothing here ever sets it.
@MainActor @Observable
final class SystemVolumeMonitor {
    private(set) var level: Double
    @ObservationIgnored private var observation: NSKeyValueObservation?

    init() {
        level = Double(AVAudioSession.sharedInstance().outputVolume)
    }

    func begin() {
        let session = AVAudioSession.sharedInstance()
        level = Double(session.outputVolume)
        guard observation == nil else { return }
        observation = session.observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            guard let value = change.newValue else { return }
            Task { @MainActor in self?.level = Double(value) }
        }
    }

    func end() {
        observation = nil
    }
}
