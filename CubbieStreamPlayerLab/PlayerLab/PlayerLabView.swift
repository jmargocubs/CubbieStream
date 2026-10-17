import AVKit
import SwiftUI

struct PlayerLabView: View {
    @State private var model = PlayerLabViewModel()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    VideoPlayer(player: model.engine.player)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .background(.black)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Media URL").font(.headline)
                        TextField("https://example.com/video.m3u8", text: $model.urlText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .textFieldStyle(.roundedBorder)
                        Button("Load Stream", systemImage: "arrow.down.circle", action: model.load)
                            .buttonStyle(.borderedProminent)
                    }

                    VStack(spacing: 10) {
                        Slider(
                            value: $model.seekPosition,
                            in: 0...max(model.diagnostics.duration, 1),
                            onEditingChanged: { editing in
                                editing ? model.beginSeeking() : model.finishSeeking()
                            }
                        )
                        HStack {
                            Text(formatTime(model.seekPosition))
                            Spacer()
                            Text(formatTime(model.diagnostics.duration))
                        }
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)

                        HStack(spacing: 24) {
                            Button("Stop", systemImage: "stop.fill", action: model.stop)
                            Button(
                                model.diagnostics.state == .playing ? "Pause" : "Play",
                                systemImage: model.diagnostics.state == .playing ? "pause.fill" : "play.fill",
                                action: model.playPause
                            )
                            .buttonStyle(.borderedProminent)
                        }
                        .buttonStyle(.bordered)
                    }

                    diagnosticsPanel
                }
                .padding()
            }
            .navigationTitle("Player Lab")
            .alert("Invalid URL", isPresented: Binding(
                get: { model.errorMessage != nil },
                set: { if !$0 { model.errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.errorMessage ?? "")
            }
        }
    }

    private var diagnosticsPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Diagnostics").font(.headline)
            diagnosticRow("State", model.diagnostics.state.label)
            diagnosticRow("Rate", String(format: "%.1fx", model.diagnostics.rate))
            diagnosticRow("Buffer", model.diagnostics.isLikelyToKeepUp ? "Healthy" : "Waiting")
            diagnosticRow("Resolution", model.diagnostics.resolution)
        }
        .padding()
        .frame(maxWidth: .infinity)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private func diagnosticRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).lineLimit(1)
        }
        .font(.subheadline)
    }

    private func formatTime(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "00:00" }
        return String(format: "%02d:%02d", Int(seconds) / 60, Int(seconds) % 60)
    }
}

#Preview {
    PlayerLabView()
}
