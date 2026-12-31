import SwiftUI

/// Focus-first Downloads hub for Apple TV: queue, active transfers, ready cache.
private enum HayReelDownloadsFilter: String, CaseIterable, Identifiable {
    case all, active, ready, paused, failed

    var id: Self { self }

    var title: String {
        switch self {
        case .all: "All"
        case .active: "Active"
        case .ready: "Ready"
        case .paused: "Paused"
        case .failed: "Failed"
        }
    }
}

struct HayReelDownloadsView: View {
    @Environment(HayReelSession.self) private var session
    @State private var filter: HayReelDownloadsFilter = .all

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 28) {
                header
                summaryRow
                filterRow
                if visibleItems.isEmpty {
                    emptyState
                } else {
                    ForEach(visibleItems) { item in
                        downloadCard(item)
                    }
                }
            }
            .padding(.horizontal, 60)
            .padding(.vertical, 40)
        }
        .background(HayReelBackdrop())
        .navigationTitle("Downloads")
        .task {
            session.ensureDownloadPumpRunning()
        }
    }

    private var visibleItems: [HayReelDownloadItem] {
        switch filter {
        case .all: session.downloads
        case .active: session.activeDownloads
        case .ready: session.readyDownloads
        case .paused: session.downloads.filter { $0.status == .paused }
        case .failed: session.downloads.filter { $0.status == .failed }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Downloads")
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(HayReelTheme.textPrimary)
            Text("Cache movies and episodes for living-room playback. Enqueue from Library detail.")
                .font(.title3)
                .foregroundStyle(HayReelTheme.textSecondary)
        }
        .focusSection()
    }

    private var summaryRow: some View {
        HStack(spacing: 20) {
            summaryChip(title: "Ready", value: "\(session.readyDownloads.count)", tint: HayReelTheme.accent)
            summaryChip(title: "Active", value: "\(session.activeDownloads.count)", tint: HayReelTheme.highlight)
            summaryChip(
                title: "Storage",
                value: session.downloadStorageLabel,
                tint: HayReelTheme.textSecondary
            )
        }
        .focusSection()
    }

    private func summaryChip(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased())
                .font(.caption.weight(.bold))
                .foregroundStyle(tint)
            Text(value)
                .font(.title2.weight(.semibold))
                .foregroundStyle(HayReelTheme.textPrimary)
        }
        .padding(20)
        .frame(minWidth: 180, alignment: .leading)
        .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var filterRow: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 16) {
                ForEach(HayReelDownloadsFilter.allCases) { option in
                    Button {
                        filter = option
                    } label: {
                        Text(option.title)
                            .font(.headline)
                            .padding(.horizontal, 22)
                            .frame(minHeight: 56)
                    }
                    .buttonStyle(.bordered)
                    .tint(filter == option ? HayReelTheme.accent : HayReelTheme.textSecondary)
                }
            }
            .padding(.vertical, 4)
        }
        .focusSection()
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(emptyTitle)
                .font(.title2.weight(.semibold))
                .foregroundStyle(HayReelTheme.textPrimary)
            Text(emptyMessage)
                .font(.body)
                .foregroundStyle(HayReelTheme.textSecondary)
            Button {
                session.selectedTab = .library
            } label: {
                Label("Browse Library", systemImage: "square.stack.fill")
                    .frame(minWidth: 220, minHeight: 64)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .focusSection()
    }

    private var emptyTitle: String {
        switch filter {
        case .all: "No downloads yet"
        case .active: "Nothing transferring"
        case .ready: "No ready titles"
        case .paused: "No paused downloads"
        case .failed: "No failures"
        }
    }

    private var emptyMessage: String {
        switch filter {
        case .all:
            "Open a movie or episode in Library, then choose Download to add it to this queue."
        case .active:
            "Queued and downloading titles appear here."
        case .ready:
            "Finished caches are ready to play offline from this list."
        case .paused:
            "Pause an active download to hold bandwidth for Live TV or Sports."
        case .failed:
            "Failed transfers can be retried from their card."
        }
    }

    private func downloadCard(_ item: HayReelDownloadItem) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 24) {
                accentPoster(item)
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        Label(item.status.title, systemImage: item.status.systemImage)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(statusColor(item.status))
                        Text(item.kindRaw.uppercased())
                            .font(.caption.weight(.bold))
                            .foregroundStyle(HayReelTheme.accent)
                        Spacer(minLength: 0)
                        Text(item.sizeLabel)
                            .font(.caption)
                            .foregroundStyle(HayReelTheme.textSecondary)
                    }
                    Text(item.title)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(HayReelTheme.textPrimary)
                    Text(item.subtitle)
                        .font(.body)
                        .foregroundStyle(HayReelTheme.textSecondary)
                        .lineLimit(2)
                    if item.status == .downloading || item.status == .paused || item.status == .queued {
                        progressBar(item)
                    }
                    if let error = item.errorMessage, item.status == .failed {
                        Text(error)
                            .font(.callout)
                            .foregroundStyle(HayReelTheme.live)
                    }
                }
            }
            actionRow(for: item)
        }
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .focusSection()
    }

    private func accentPoster(_ item: HayReelDownloadItem) -> some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [
                        Self.color(from: item.accent) ?? HayReelTheme.accent,
                        HayReelTheme.surfaceElevated,
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .frame(width: 120, height: 180)
            .overlay {
                Image(systemName: item.status == .ready ? "arrow.down.circle.fill" : "arrow.down.circle")
                    .font(.system(size: 36))
                    .foregroundStyle(HayReelTheme.textPrimary.opacity(0.45))
            }
    }

    private func progressBar(_ item: HayReelDownloadItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(HayReelTheme.surfaceElevated)
                    Capsule()
                        .fill(HayReelTheme.accent)
                        .frame(width: max(8, geo.size.width * min(max(item.progress, 0), 1)))
                }
            }
            .frame(height: 10)
            Text(item.percentLabel)
                .font(.caption.weight(.semibold))
                .foregroundStyle(HayReelTheme.textSecondary)
        }
    }

    private func actionRow(for item: HayReelDownloadItem) -> some View {
        HStack(spacing: 16) {
            if item.isPlayable {
                Button {
                    session.playDownload(item)
                } label: {
                    Label("Play", systemImage: "play.fill")
                        .frame(minWidth: 140, minHeight: 56)
                }
                .buttonStyle(.borderedProminent)
            }

            if item.status == .downloading || item.status == .queued {
                Button {
                    session.pauseDownload(id: item.id)
                } label: {
                    Label("Pause", systemImage: "pause.fill")
                        .frame(minWidth: 140, minHeight: 56)
                }
                .buttonStyle(.bordered)
            }

            if item.status == .paused || item.status == .failed {
                Button {
                    session.resumeDownload(id: item.id)
                } label: {
                    Label(item.status == .failed ? "Retry" : "Resume", systemImage: "arrow.clockwise")
                        .frame(minWidth: 140, minHeight: 56)
                }
                .buttonStyle(.bordered)
            }

            Button {
                session.openLibraryDetail(itemID: item.id)
            } label: {
                Label("Details", systemImage: "info.circle")
                    .frame(minWidth: 140, minHeight: 56)
            }
            .buttonStyle(.bordered)

            Button {
                session.removeDownload(id: item.id)
            } label: {
                Label(item.status == .ready ? "Remove" : "Cancel", systemImage: "trash")
                    .frame(minWidth: 140, minHeight: 56)
            }
            .buttonStyle(.bordered)
        }
    }

    private func statusColor(_ status: HayReelDownloadStatus) -> Color {
        switch status {
        case .ready: HayReelTheme.accent
        case .downloading: HayReelTheme.highlight
        case .failed: HayReelTheme.live
        case .queued, .paused: HayReelTheme.textSecondary
        }
    }

    private static func color(from hex: String) -> Color? {
        guard hex.hasPrefix("#"), hex.count == 7 else { return nil }
        let raw = hex.dropFirst()
        guard let value = UInt64(raw, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xFF) / 255
        let g = Double((value >> 8) & 0xFF) / 255
        let b = Double(value & 0xFF) / 255
        return Color(red: r, green: g, blue: b)
    }
}
