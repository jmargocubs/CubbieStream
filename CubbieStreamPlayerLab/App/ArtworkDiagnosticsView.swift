#if DEBUG || ARTWORK_DIAGNOSTICS
import SwiftUI
import UIKit

/// Temporary DEBUG / artwork-diagnostics capture surface for on-device Feather installs.
struct ArtworkDiagnosticsView: View {
    @State private var lines: [String] = ArtworkDiagnostics.snapshot()
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Bounded in-memory artwork events. No credentials, tokens, or full URLs.")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.65))

            HStack(spacing: 10) {
                Button {
                    UIPasteboard.general.string = ArtworkDiagnostics.exportText()
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy Diagnostics", systemImage: "doc.on.doc")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(KyroTheme.highlight)

                ShareLink(item: ArtworkDiagnostics.exportText()) {
                    Label("Share", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }

            Button(role: .destructive) {
                ArtworkDiagnostics.clear()
                lines = []
                copied = false
            } label: {
                Label("Clear Buffer", systemImage: "trash")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)

            Text("\(lines.count) events")
                .font(.caption.bold())
                .foregroundStyle(KyroTheme.highlight)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if lines.isEmpty {
                        Text("No events yet. Open Home, wait for Hollyoaks / Continue Watching, then return here.")
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.55))
                            .padding(.top, 8)
                    } else {
                        ForEach(Array(lines.enumerated().reversed()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.86))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(AppPalette.background)
        .navigationTitle("Artwork Diagnostics")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { lines = ArtworkDiagnostics.snapshot() }
        .onReceive(NotificationCenter.default.publisher(for: ArtworkDiagnostics.didChangeNotification)) { _ in
            lines = ArtworkDiagnostics.snapshot()
            copied = false
        }
    }
}
#endif
