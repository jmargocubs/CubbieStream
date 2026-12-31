import SwiftUI

/// HayReel offline Downloads hub: queue, ready library, storage, quality preference.
struct HayReelDownloadsHubView: View {
    @Bindable var store: HayReelDownloadStore
    var onPlay: ((HayReelDownloadRecord) -> Void)?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: HayReelMetrics.largePadding) {
                header
                qualitySection
                if store.downloading.isEmpty && store.ready.isEmpty && store.other.isEmpty {
                    emptyState
                } else {
                    if !store.downloading.isEmpty {
                        section(title: "In Progress", records: store.downloading, showsProgress: true)
                    }
                    if !store.ready.isEmpty {
                        section(title: "Ready to Watch", records: store.ready, showsProgress: false)
                        Button("Remove All Ready", role: .destructive) {
                            store.removeAllReady()
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(HayReelColor.error)
                    }
                    if !store.other.isEmpty {
                        section(title: "Needs Attention", records: store.other, showsProgress: false)
                    }
                }
            }
            .padding(.horizontal, HayReelMetrics.padding)
            .padding(.top, HayReelMetrics.smallPadding)
            .padding(.bottom, HayReelMetrics.largePadding)
        }
        .background(HayReelColor.background.ignoresSafeArea())
        .navigationTitle("Downloads")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(HayReelColor.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("DOWNLOADS")
                .font(.caption.bold())
                .tracking(1.2)
                .foregroundStyle(HayReelColor.secondaryText)
            Text("Save movies and episodes for offline playback.")
                .font(.hayHeadline)
                .foregroundStyle(HayReelColor.onSurface)
            Text(storageLine)
                .font(.caption)
                .foregroundStyle(HayReelColor.secondaryText)
        }
    }

    private var storageLine: String {
        let used = HayReelDownloadPresentation.byteString(store.totalBytesOnDisk)
        let count = store.ready.count
        if count == 0 { return "Nothing stored on this device yet." }
        return "\(count) ready · \(used) on this device"
    }

    private var qualitySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Preferred Quality")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(HayReelColor.onSurface)
            Picker("Quality", selection: Binding(
                get: { store.preferredQuality },
                set: { store.setPreferredQuality($0) }
            )) {
                ForEach(HayReelDownloadQuality.allCases) { quality in
                    Text(quality.title).tag(quality)
                }
            }
            .pickerStyle(.segmented)
            Text(store.preferredQuality.preferenceNote)
                .font(.caption)
                .foregroundStyle(HayReelColor.secondaryText)
        }
        .padding(HayReelMetrics.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HayReelColor.surface, in: RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous)
                .stroke(HayReelColor.outline, lineWidth: 1)
        )
    }

    private var emptyState: some View {
        HayReelEmptyStateView(
            icon: "arrow.down.circle",
            title: "No downloads yet",
            subtitle: "Open a movie or episode and tap Download. Direct-play titles can be saved for offline viewing."
        )
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    private func section(title: String, records: [HayReelDownloadRecord], showsProgress: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title.uppercased())
                .font(.caption2.bold())
                .tracking(1.1)
                .foregroundStyle(HayReelColor.secondaryText)
            ForEach(records) { record in
                HayReelDownloadRow(
                    record: record,
                    showsProgress: showsProgress,
                    onPlay: { onPlay?(record) },
                    onCancel: { store.cancel(id: record.id) },
                    onRemove: { store.remove(id: record.id) }
                )
            }
        }
    }
}

private struct HayReelDownloadRow: View {
    let record: HayReelDownloadRecord
    let showsProgress: Bool
    let onPlay: () -> Void
    let onCancel: () -> Void
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(HayReelColor.surfaceElevated)
                    .frame(width: 52, height: 78)
                    .overlay {
                        Image(systemName: record.kind == .episode ? "tv" : "film")
                            .foregroundStyle(HayReelColor.secondaryText)
                    }
                VStack(alignment: .leading, spacing: 4) {
                    Text(record.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(HayReelColor.onSurface)
                        .lineLimit(2)
                    if let episode = record.episodeLabel {
                        Text(episode)
                            .font(.caption)
                            .foregroundStyle(HayReelColor.secondaryText)
                            .lineLimit(1)
                    } else if !record.subtitle.isEmpty {
                        Text(record.subtitle)
                            .font(.caption)
                            .foregroundStyle(HayReelColor.secondaryText)
                            .lineLimit(1)
                    }
                    Text(record.statusLine)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(statusColor)
                }
                Spacer(minLength: 0)
            }
            if showsProgress, record.state == .downloading {
                ProgressView(value: min(max(record.progress, 0), 1))
                    .tint(HayReelColor.onSurface)
            }
            HStack(spacing: 10) {
                if record.state == .ready {
                    Button("Play", action: onPlay)
                        .buttonStyle(HayReelSecondaryButtonStyle())
                }
                if record.state == .queued || record.state == .downloading {
                    Button("Cancel", action: onCancel)
                        .buttonStyle(HayReelSecondaryButtonStyle())
                }
                Button(record.state == .ready ? "Remove" : "Delete", role: .destructive, action: onRemove)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(HayReelColor.error)
                Spacer(minLength: 0)
            }
        }
        .padding(HayReelMetrics.padding)
        .background(HayReelColor.surface, in: RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous)
                .stroke(HayReelColor.outline, lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(record.title), \(record.statusLine)")
    }

    private var statusColor: Color {
        switch record.state {
        case .ready: HayReelColor.onSurface
        case .failed, .unsupported: HayReelColor.error
        case .downloading, .queued: HayReelColor.warning
        case .cancelled: HayReelColor.secondaryText
        }
    }
}
