import SwiftUI
import UIKit

struct DiagnosticsView: View {
    @State private var enabled = ArtworkDiagnostics.isEnabled
    @State private var sections = ArtworkDiagnostics.reportSections()
    @State private var copied = false

    private var report: String {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
        return (["Kyro X diagnostics · build \(build)", "Times are milliseconds since device boot unless labeled otherwise."] +
            ArtworkDiagnostics.Category.allCases.flatMap { category in
                ["", "— \(category.rawValue) —"] + (sections[category] ?? ["No events captured."])
            }).joined(separator: "\n")
    }

    var body: some View {
        List {
            Section {
                Toggle("Capture Diagnostics", isOn: $enabled)
                    .onChange(of: enabled) { _, value in ArtworkDiagnostics.setEnabled(value) }
            } footer: {
                Text("Opt in, reproduce the issue, then return here. For startup, relaunch Kyro X after turning capture on. Recent events are kept in memory and nothing is sent automatically.")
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
                    copied = false
                }
            }
        }
        .navigationTitle("Diagnostics")
        .onAppear {
            sections = ArtworkDiagnostics.reportSections()
            copied = false
        }
    }
}
