import AVFAudio
import MediaPlayer
import Observation
import SwiftUI
import UIKit

/// Apple's supported system-volume control. It reads and sets the output volume of the
/// current route (speaker, AirPods, AirPlay) and follows the hardware buttons by itself.
/// iOS has no public API to set the output volume from code, so this slider must stay
/// interactive: a vertical drag on it is the only supported gesture that changes volume.
/// Its artwork is cleared so nothing is drawn while idle; Kyro shows its own indicator
/// while the level changes. On the iOS Simulator it draws nothing; verify it on a device.
struct SystemVolumeView: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.showsRouteButton = false
        view.tintColor = .clear
        for state: UIControl.State in [.normal, .highlighted, .selected, .disabled] {
            view.setMinimumVolumeSliderImage(Self.clearImage, for: state)
            view.setMaximumVolumeSliderImage(Self.clearImage, for: state)
            view.setVolumeThumbImage(Self.clearImage, for: state)
        }
        return view
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {}

    private static let clearImage = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1))
        .image { _ in }
}

/// A vertical system volume slider for the landscape player. The view is a horizontal
/// slider turned a quarter turn, sized so the rotated frame is what layout sees. It draws
/// nothing, so it stays a live volume surface without the always-visible track. It is kept
/// tall and reasonably thick because it is invisible: a swipe has to land on it blind.
struct VerticalSystemVolume: View {
    var length: CGFloat = 240
    var thickness: CGFloat = 56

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
