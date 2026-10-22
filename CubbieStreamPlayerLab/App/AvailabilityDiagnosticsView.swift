import SwiftUI
import UIKit

/// On-device timings for the last 20 detail-page library availability lookups, plus the separate
/// background prewarm history. Read-only: it never starts a lookup, contacts the server, or
/// changes an availability answer.
struct AvailabilityDiagnosticsView: View {
    @State private var checks: [AvailabilityDiagnosticCheck] = AvailabilityDiagnostics.snapshot()
    @State private var copied = false

    private var detailChecks: [AvailabilityDiagnosticCheck] {
        checks.filter { $0.origin == .detail }
    }

    private var backgroundChecks: [AvailabilityDiagnosticCheck] {
        checks.filter { $0.origin == .background }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Last \(AvailabilityDiagnostics.limit) detail-page checks and \(AvailabilityDiagnostics.backgroundLimit) background prewarm checks, kept in memory separately. Titles are TMDB metadata; no credentials, tokens, server URLs, or account data. Cleared on logout or account change.")
                .font(.footnote)
                .foregroundStyle(KyroTheme.textSecondary)

            HStack(spacing: 10) {
                Button {
                    UIPasteboard.general.string = AvailabilityDiagnostics.exportText()
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: "doc.on.doc")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(KyroTheme.highlight)

                ShareLink(item: AvailabilityDiagnostics.exportText()) {
                    Label("Share", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }

            Button(role: .destructive) {
                AvailabilityDiagnostics.clear()
                checks = []
                copied = false
            } label: {
                Label("Clear", systemImage: "trash")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)

            HStack {
                Text("\(detailChecks.count) of \(AvailabilityDiagnostics.limit) detail checks")
                    .font(.caption.bold())
                    .foregroundStyle(KyroTheme.highlight)
                Spacer()
                if let latest = detailChecks.last {
                    Text("latest \(durationText(latest.milliseconds))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(KyroTheme.textSecondary)
                }
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if checks.isEmpty {
                        Text("No availability checks yet. Open a trending title from Home; its checking state appears here with the exact, control, and catalog stages.")
                            .font(.footnote)
                            .foregroundStyle(KyroTheme.textSecondary)
                            .padding(.top, 8)
                    } else {
                        if !detailChecks.isEmpty {
                            sectionHeader("Detail page checks", count: detailChecks.count)
                            ForEach(detailChecks.reversed()) { check in
                                checkRow(check)
                            }
                        }
                        if !backgroundChecks.isEmpty {
                            sectionHeader("Background prewarm", count: backgroundChecks.count)
                            ForEach(backgroundChecks.reversed()) { check in
                                checkRow(check)
                            }
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(AppPalette.background)
        .navigationTitle("Availability Diagnostics")
        .navigationBarTitleDisplayMode(.inline)
        // Settings hides its own navigation bar; this pushed screen must ask for the bar back or
        // the system's floating back control is layered over the inherited hidden one. Every other
        // pushed detail screen in the app sets this explicitly.
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(AppPalette.background, for: .navigationBar)
        .onAppear { checks = AvailabilityDiagnostics.snapshot() }
        .onReceive(NotificationCenter.default.publisher(for: AvailabilityDiagnostics.didChangeNotification)) { _ in
            checks = AvailabilityDiagnostics.snapshot()
            copied = false
        }
    }

    private func sectionHeader(_ title: String, count: Int) -> some View {
        Text("\(title) · \(count)")
            .font(.caption.weight(.semibold))
            .foregroundStyle(KyroTheme.textSecondary)
            .padding(.top, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func checkRow(_ check: AvailabilityDiagnosticCheck) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(check.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(KyroTheme.textPrimary)
                    .lineLimit(2)
                Spacer(minLength: 8)
                Text(check.outcomeDescription)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(outcomeColor(check.outcome))
            }
            HStack(spacing: 8) {
                Text(check.kind.uppercased())
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(KyroTheme.highlight)
                if check.origin == .background {
                    Text("BACKGROUND")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(KyroTheme.textSecondary)
                }
                Text(check.startedAt, format: .dateTime.hour().minute().second())
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(KyroTheme.textSecondary)
                Spacer()
                Text(durationText(check.milliseconds))
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(KyroTheme.textPrimary)
            }
            Text(check.pathDescription)
                .font(.caption)
                .foregroundStyle(KyroTheme.textSecondary)
            if let capability = check.capability {
                Text(capability.label)
                    .font(.caption2)
                    .foregroundStyle(KyroTheme.textSecondary)
            }
            if let control = check.controlMilliseconds {
                Text("Control query \(durationText(control)) · \(check.controlVerified == true ? "verified" : "not verified")")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(KyroTheme.textSecondary)
            } else if check.controlVerified == true {
                Text("Control previously verified this session")
                    .font(.caption2)
                    .foregroundStyle(KyroTheme.textSecondary)
            }
            if let pages = check.catalogPages {
                Text(catalogText(pages: pages, complete: check.catalogComplete, cached: check.catalogFromCache))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(KyroTheme.textSecondary)
            }
            if let note = check.note {
                Text(note)
                    .font(.caption2)
                    .foregroundStyle(KyroTheme.textSecondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 14))
        .textSelection(.enabled)
    }

    private func catalogText(pages: Int, complete: Bool?, cached: Bool) -> String {
        if cached { return "Catalog index reused from memory" }
        let pageText = pages == 1 ? "1 page" : "\(pages) pages"
        switch complete {
        case true?: return "Catalog fallback \(pageText) · complete"
        case false?: return "Catalog fallback \(pageText) · incomplete"
        case nil: return "Catalog fallback \(pageText)"
        }
    }

    private func durationText(_ milliseconds: Int) -> String {
        if milliseconds >= 1_000 {
            return String(format: "%.2f s", Double(milliseconds) / 1_000)
        }
        return "\(milliseconds) ms"
    }

    private func outcomeColor(_ outcome: AvailabilityDiagnosticCheck.Outcome) -> Color {
        switch outcome {
        case .available: return .green
        case .unavailable: return KyroTheme.textSecondary
        case .ambiguous: return .orange
        case .failed: return .red
        case .pending: return .yellow
        }
    }
}
