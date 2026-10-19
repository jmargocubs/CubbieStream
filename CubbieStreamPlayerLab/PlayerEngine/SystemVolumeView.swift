import AVFAudio
import MediaPlayer
import Observation
import SwiftUI
import UIKit

/// Apple's supported system-volume control. It reads and sets the output volume of the
/// current route (speaker, AirPods, AirPlay) and follows the hardware buttons by itself.
/// It keeps its normal track and thumb: a UISlider only tracks drags that begin on the
/// thumb, so an invisible thumb makes the control unreliable. On the iOS Simulator it
/// draws nothing; verify it on a device.
struct SystemVolumeView: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.showsRouteButton = false
        view.tintColor = .white
        return view
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

/// A vertical system volume slider. The view is a horizontal slider turned a quarter
/// turn, sized so the rotated frame is what layout sees.
struct VerticalSystemVolume: View {
    var length: CGFloat = 150
    var thickness: CGFloat = 44

    var body: some View {
        SystemVolumeView()
            .frame(width: length, height: thickness)
            .rotationEffect(.degrees(-90))
            .frame(width: thickness, height: length)
            .accessibilityLabel("Volume")
    }
}

/// Watches the current output volume so the player can show a brightness-style indicator
/// while the level changes, whether from the volume slider, the hardware buttons, or the
/// volume HUD. `outputVolume` is read-only and key-value observable; it is never set here.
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
