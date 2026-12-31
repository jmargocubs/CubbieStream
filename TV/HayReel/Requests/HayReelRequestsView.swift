import SwiftUI

/// Focus-first Requests hub for Apple TV: queue, discover, and availability.
private enum HayReelRequestsFilter: String, CaseIterable, Identifiable {
    case all, open, available, denied

    var id: Self { self }

    var title: String {
        switch self {
        case .all: "All"
        case .open: "In Progress"
        case .available: "Available"
        case .denied: "Denied"
        }
    }
}

struct HayReelRequestsView: View {
    @Environment(HayReelSession.self) private var session
    @State private var filter: HayReelRequestsFilter = .all

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 28) {
                header
                summaryRow
                filterRow
                if visibleRequests.isEmpty {
                    emptyQueue
                } else {
                    ForEach(visibleRequests) { item in
                        requestCard(item)
                    }
                }
                discoverSection
            }
            .padding(.horizontal, 60)
            .padding(.vertical, 40)
        }
        .background(HayReelBackdrop())
        .navigationTitle("Requests")
        .task {
            session.ensureRequestPumpRunning()
        }
    }

    private var visibleRequests: [HayReelMediaRequest] {
        switch filter {
        case .all: session.mediaRequests
        case .open: session.openMediaRequests
        case .available: session.availableMediaRequests
        case .denied: session.mediaRequests.filter { $0.status == .denied || $0.status == .cancelled }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Requests")
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(HayReelTheme.textPrimary)
            Text("Ask for movies and shows that are not in your library yet. Track approval through availability.")
                .font(.title3)
                .foregroundStyle(HayReelTheme.textSecondary)
        }
        .focusSection()
    }

    private var summaryRow: some View {
        HStack(spacing: 20) {
            summaryChip(title: "Open", value: "\(session.openMediaRequests.count)", tint: HayReelTheme.highlight)
            summaryChip(title: "Available", value: "\(session.availableMediaRequests.count)", tint: HayReelTheme.accent)
            summaryChip(title: "Total", value: "\(session.mediaRequests.count)", tint: HayReelTheme.textSecondary)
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
                ForEach(HayReelRequestsFilter.allCases) { option in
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

    private var emptyQueue: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(emptyTitle)
                .font(.title2.weight(.semibold))
                .foregroundStyle(HayReelTheme.textPrimary)
            Text(emptySubtitle)
                .font(.body)
                .foregroundStyle(HayReelTheme.textSecondary)
        }
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .focusSection()
    }

    private var emptyTitle: String {
        switch filter {
        case .all: "No requests yet"
        case .open: "Nothing in progress"
        case .available: "Nothing available yet"
        case .denied: "No denied requests"
        }
    }

    private var emptySubtitle: String {
        switch filter {
        case .all:
            "Pick a title from Discover below to start a request."
        case .open:
            "Approved and processing titles appear here while they move into the library."
        case .available:
            "When a request lands in the library, open it from here."
        case .denied:
            "Denied or cancelled requests stay listed so you can retry."
        }
    }

    private func requestCard(_ item: HayReelMediaRequest) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Label(item.status.title, systemImage: item.status.systemImage)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(statusColor(item.status))
                Text(item.kind.title.uppercased())
                    .font(.caption.weight(.bold))
                    .foregroundStyle(HayReelTheme.accent)
                if item.status.isOpen {
                    Text(item.percentLabel)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(HayReelTheme.highlight)
                }
                Spacer(minLength: 0)
                Text(item.requestedAt.formatted(date: .abbreviated, time: .omitted))
                    .font(.caption)
                    .foregroundStyle(HayReelTheme.textSecondary)
            }

            Text(item.title)
                .font(.title2.weight(.bold))
                .foregroundStyle(HayReelTheme.textPrimary)
            Text(item.subtitle)
                .font(.body)
                .foregroundStyle(HayReelTheme.textSecondary)
            Text(item.statusDetail)
                .font(.callout)
                .foregroundStyle(HayReelTheme.textSecondary)

            if item.status.isOpen {
                ProgressView(value: min(max(item.progress, 0), 1))
                    .tint(HayReelTheme.accent)
                    .frame(maxWidth: 480)
            }

            HStack(spacing: 16) {
                switch item.status {
                case .available:
                    Button {
                        session.openFulfilledRequest(item)
                    } label: {
                        Label("Open in Library", systemImage: "play.rectangle.fill")
                            .frame(minWidth: 200, minHeight: 56)
                    }
                    .buttonStyle(.borderedProminent)

                case .pending, .approved, .processing:
                    Button {
                        session.cancelMediaRequest(id: item.id)
                    } label: {
                        Label("Cancel", systemImage: "xmark.circle")
                            .frame(minWidth: 140, minHeight: 56)
                    }
                    .buttonStyle(.bordered)

                case .denied, .cancelled:
                    Button {
                        session.retryMediaRequest(id: item.id)
                    } label: {
                        Label("Request Again", systemImage: "arrow.clockwise")
                            .frame(minWidth: 180, minHeight: 56)
                    }
                    .buttonStyle(.borderedProminent)
                }

                if item.status != .available {
                    Button {
                        session.removeMediaRequest(id: item.id)
                    } label: {
                        Label("Remove", systemImage: "trash")
                            .frame(minWidth: 140, minHeight: 56)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HayReelTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(HayReelTheme.border, lineWidth: 2)
        )
        .focusSection()
    }

    private var discoverSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(
                title: "Discover",
                subtitle: session.requestDiscoverTitles.isEmpty
                    ? "Every discover title is already requested or in the library."
                    : "Titles missing from your library. Select to request."
            )
            if session.requestDiscoverTitles.isEmpty {
                Text("Reload the preview catalog from Settings to refresh discover titles.")
                    .font(.body)
                    .foregroundStyle(HayReelTheme.textSecondary)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 24) {
                        ForEach(session.requestDiscoverTitles) { title in
                            HayReelPosterCard(
                                title: title.title,
                                subtitle: title.year.map(String.init) ?? title.subtitle,
                                badge: "REQUEST",
                                accentHex: title.accent
                            ) {
                                session.submitMediaRequest(title)
                            }
                        }
                    }
                    .padding(.vertical, 8)
                }
                .focusSection()
            }
        }
    }

    private func statusColor(_ status: HayReelRequestStatus) -> Color {
        switch status {
        case .pending: HayReelTheme.highlight
        case .approved: HayReelTheme.accent
        case .processing: HayReelTheme.highlight
        case .available: Color(red: 0.35, green: 0.78, blue: 0.55)
        case .denied: HayReelTheme.live
        case .cancelled: HayReelTheme.textSecondary
        }
    }
}
