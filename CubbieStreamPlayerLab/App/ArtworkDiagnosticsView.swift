#if DEBUG || ARTWORK_DIAGNOSTICS
import SwiftUI
import UIKit

/// Temporary DEBUG / artwork-diagnostics capture surface for on-device Feather installs.
struct ArtworkDiagnosticsView: View {
    @State private var flash: [String] = ArtworkDiagnostics.flashSnapshot()
    @State private var lines: [String] = ArtworkDiagnostics.snapshot()
    @State private var copied = false
    @State private var diagnosticsEnabled = ArtworkDiagnostics.isEnabled

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Bounded in-memory artwork events. No credentials, tokens, or full URLs.")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.65))

            Toggle("Capture artwork diagnostics", isOn: $diagnosticsEnabled)
                .tint(KyroTheme.highlight)
                .onChange(of: diagnosticsEnabled) { _, enabled in
                    ArtworkDiagnostics.setEnabled(enabled)
                }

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
                flash = []
                lines = []
                copied = false
                diagnosticsEnabled = ArtworkDiagnostics.isEnabled
            } label: {
                Label("Clear Buffer", systemImage: "trash")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)

            Text("\(flash.count) flash events · \(lines.count) recent events")
                .font(.caption.bold())
                .foregroundStyle(KyroTheme.highlight)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if flash.isEmpty && lines.isEmpty {
                        Text("No events yet. Open Home, scroll until artwork loads, scroll away and back until a card flashes, then return here.")
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.55))
                            .padding(.top, 8)
                    } else {
                        if !flash.isEmpty {
                            Text("Scroll flash")
                                .font(.caption.bold())
                                .foregroundStyle(KyroTheme.textSecondary)
                            ForEach(Array(flash.enumerated().reversed()), id: \.offset) { _, line in
                                diagnosticLine(line)
                            }
                        }
                        if !lines.isEmpty {
                            Text("Recent events")
                                .font(.caption.bold())
                                .foregroundStyle(KyroTheme.textSecondary)
                                .padding(.top, 8)
                            ForEach(Array(lines.enumerated().reversed()), id: \.offset) { _, line in
                                diagnosticLine(line)
                            }
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(AppPalette.background)
        .navigationTitle("Artwork Diagnostics")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            flash = ArtworkDiagnostics.flashSnapshot()
            lines = ArtworkDiagnostics.snapshot()
        }
        .onReceive(NotificationCenter.default.publisher(for: ArtworkDiagnostics.didChangeNotification)) { _ in
            flash = ArtworkDiagnostics.flashSnapshot()
            lines = ArtworkDiagnostics.snapshot()
            copied = false
        }
    }

    private func diagnosticLine(_ line: String) -> some View {
        Text(line)
            .font(.system(.caption2, design: .monospaced))
            .foregroundStyle(.white.opacity(0.86))
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
    }
}
#endif
