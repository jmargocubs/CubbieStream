import SwiftUI
import UIKit

struct DiagnosticsView: View {
    let iptv: IPTVService
    @State private var enabled = ArtworkDiagnostics.isEnabled
    @State private var sections = ArtworkDiagnostics.reportSections()
    @State private var copied = false
    @State private var probing = false
    @State private var probeLines: [String] = []
    @State private var playbackRoutes: [String] = []
    @State private var copiedPlaybackRoutes = false

    private var playbackReport: String {
        let version = PlaybackTransportDiagnosticToken.version(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        let build = PlaybackTransportDiagnosticToken.version(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let events = playbackRoutes.isEmpty ? ["No playback events recorded in this app session."] : playbackRoutes
        return (["HayReel Playback Route Report · \(version) (\(build)) · iOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"] + events)
            .joined(separator: "\n")
    }

    private var report: String {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
        var lines = ["HayReel diagnostics · build \(build)", "Times are milliseconds since device boot unless labeled otherwise.",
                     "Last playback phase: \(PlaybackStartupTrace.lastPhase ?? "none recorded")"]
        for category in ArtworkDiagnostics.Category.allCases {
            lines += ["", "— \(category.rawValue) —"] + (sections[category] ?? ["No events captured."])
        }
        if !probeLines.isEmpty { lines += ["", "— Xtream VOD Metadata Probe —"] + probeLines }
        return lines.joined(separator: "\n")
    }

    var body: some View {
        List {
            Section("Last Playback") {
                Text(PlaybackStartupTrace.lastPhase ?? "No playback attempt recorded yet.")
                    .font(.caption.monospaced()).textSelection(.enabled)
            }
            Section {
                if playbackRoutes.isEmpty {
                    Text("No playback events recorded in this app session.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(playbackRoutes.indices, id: \.self) { index in
                        Text(playbackRoutes[index]).font(.caption.monospaced()).textSelection(.enabled)
                    }
                    Button("Clear Playback Routes", role: .destructive) {
                        PlaybackRouteReport.shared.clear()
                        playbackRoutes = []
                        copiedPlaybackRoutes = false
                    }
                }
                Button(copiedPlaybackRoutes ? "Playback Report Copied" : "Copy Playback Route Report") {
                    playbackRoutes = PlaybackRouteReport.shared.snapshot()
                    UIPasteboard.general.string = playbackReport
                    copiedPlaybackRoutes = true
                }
                ShareLink(item: playbackReport) {
                    Label("Share Playback Route Report", systemImage: "square.and.arrow.up")
                }
            } header: {
                Text("Playback Routes")
            } footer: {
                Text("Playback recording is always on and separate from the capture switch below. Try one title, then copy this report without quitting the app. Reports exclude titles, URLs, IDs, and credentials.")
            }
            Section {
                Toggle("Capture Diagnostics", isOn: $enabled)
                    .onChange(of: enabled) { _, value in ArtworkDiagnostics.setEnabled(value) }
            } footer: {
                Text("Opt in, reproduce the issue, then return here. For startup, relaunch HayReel after turning capture on. Recent events are kept in memory and nothing is sent automatically.")
            }
            Section {
                Button(probing ? "Probing Xtream VOD…" : "Run Xtream VOD Metadata Probe") {
                    probing = true
                    copied = false
                }
                .disabled(probing)
                if !probeLines.isEmpty {
                    NavigationLink("Xtream VOD Probe Results") {
                        ScrollView {
                            Text(probeLines.joined(separator: "\n"))
                                .font(.caption.monospaced()).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading).padding()
                        }
                        .navigationTitle("Xtream VOD Metadata")
                    }
                }
            } footer: {
                Text("Checks up to three movies and three series from the saved Xtream catalog. Runs only when requested, and adds redacted findings to this report.")
            }
            Section {
                ForEach(ArtworkDiagnostics.Category.allCases, id: \.self) { category in
                    NavigationLink(category.rawValue) {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 8) {
                                let lines = ArtworkDiagnostics.reportSections()[category] ?? []
                                if lines.isEmpty { Text("No events captured.") }
                                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                                    Text(line).font(.caption.monospaced()).textSelection(.enabled)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading).padding()
                        }
                        .navigationTitle(category.rawValue)
                    }
                }
            }
            Section {
                Button(copied ? "Report Copied" : "Copy Report") {
                    sections = ArtworkDiagnostics.reportSections()
                    UIPasteboard.general.string = report
                    copied = true
                }
                ShareLink(item: report) { Label("Share Report", systemImage: "square.and.arrow.up") }
                Button("Clear Diagnostics", role: .destructive) {
                    ArtworkDiagnostics.clear()
                    sections = [:]
                    probeLines = []
                    copied = false
                }
                .disabled(probing)
            }
        }
        .navigationTitle("Diagnostics")
        .task(id: probing) {
            guard probing else { return }
            let results = await iptv.probeVODMetadata()
            guard !Task.isCancelled else { return }
            probeLines = results
            probing = false
        }
        .onDisappear { probing = false }
        .onAppear {
            sections = ArtworkDiagnostics.reportSections()
            copied = false
            playbackRoutes = PlaybackRouteReport.shared.snapshot()
            copiedPlaybackRoutes = false
        }
    }
}
