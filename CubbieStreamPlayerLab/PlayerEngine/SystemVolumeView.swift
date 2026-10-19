import MediaPlayer
import SwiftUI

/// Apple's supported system-volume control. It reads and sets the output volume of the
/// current route (speaker, AirPods, AirPlay) and follows the hardware buttons by itself.
/// On the iOS Simulator it draws nothing; verify it on a device.
struct SystemVolumeView: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.showsRouteButton = false
        view.tintColor = .white
        return view
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

/// A vertical system volume slider for the landscape player. The view is a horizontal
/// slider turned a quarter turn, sized so the rotated frame is what layout sees.
struct VerticalSystemVolume: View {
    var length: CGFloat = 140

    var body: some View {
        SystemVolumeView()
            .frame(width: length, height: 44)
            .rotationEffect(.degrees(-90))
            .frame(width: 44, height: length)
            .accessibilityLabel("Volume")
    }
}
