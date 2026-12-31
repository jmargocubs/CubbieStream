import SwiftUI

/// HayReel Requests hub: connect Overseerr/Jellyseerr, search, queue, and track status.
struct HayReelRequestsHubView: View {
    @Bindable var store: HayReelRequestStore

    @State private var baseURLText = ""
    @State private var apiKeyText = ""
    @State private var serviceKind: HayReelRequestServiceKind = .jellyseerr
    @State private var searchText = ""
    @State private var showConnectionForm = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: HayReelMetrics.largePadding) {
                header
                connectionCard
                if store.isConnected {
                    searchCard
                }
                if store.openItems.isEmpty && store.settledItems.isEmpty && store.searchResults.isEmpty {
                    emptyState
                } else {
                    if !store.searchResults.isEmpty {
                        searchResultsSection
                    }
                    if !store.openItems.isEmpty {
                        section(title: "Open", records: store.openItems)
                    }
                    if !store.settledItems.isEmpty {
                        section(title: "History", records: store.settledItems)
                        Button("Clear History", role: .destructive) {
                            store.clearSettled()
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(HayReelColor.error)
                    }
                }
                if let message = store.statusMessage, !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(HayReelColor.secondaryText)
                }
            }
            .padding(.horizontal, HayReelMetrics.padding)
            .padding(.top, HayReelMetrics.smallPadding)
            .padding(.bottom, HayReelMetrics.largePadding)
        }
        .background(HayReelColor.background.ignoresSafeArea())
        .navigationTitle("Requests")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(HayReelColor.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            if store.isConnected {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await store.refreshRemote() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(store.isBusy)
                    .accessibilityLabel("Refresh requests")
                }
            }
        }
        .task {
            if let endpoint = store.endpoint {
                baseURLText = endpoint.baseURL.absoluteString
                serviceKind = endpoint.kind
            }
            if store.isConnected {
                await store.refreshRemote()
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("REQUESTS")
                .font(.caption.bold())
                .tracking(1.2)
                .foregroundStyle(HayReelColor.secondaryText)
            Text("Ask your library stack for movies and series that are not available yet.")
                .font(.hayHeadline)
                .foregroundStyle(HayReelColor.onSurface)
            Text(store.connectionSummary)
                .font(.caption)
                .foregroundStyle(HayReelColor.secondaryText)
        }
    }

    private var connectionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(store.isConnected ? "Connected" : "Request Service")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(HayReelColor.onSurface)
                Spacer(minLength: 0)
                if store.isConnected {
                    Button("Disconnect", role: .destructive) {
                        store.disconnect()
                        apiKeyText = ""
                        showConnectionForm = false
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(HayReelColor.error)
                } else {
                    Button(showConnectionForm ? "Hide" : "Connect") {
                        showConnectionForm.toggle()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(HayReelColor.onSurface)
                }
            }

            if store.isConnected, let endpoint = store.endpoint {
                Text("\(endpoint.kind.title) · \(endpoint.hostLine)")
                    .font(.caption)
                    .foregroundStyle(HayReelColor.secondaryText)
                if let user = store.lastVerifiedUser {
                    Text("Signed in as \(user)")
                        .font(.caption2)
                        .foregroundStyle(HayReelColor.secondaryText)
                }
                let drafts = store.items.filter { $0.status == .draft }
                if !drafts.isEmpty {
                    Button("Submit \(drafts.count) Draft\(drafts.count == 1 ? "" : "s")") {
                        Task { await store.submitDrafts() }
                    }
                    .buttonStyle(HayReelSecondaryButtonStyle())
                }
            } else if showConnectionForm {
                Picker("Service", selection: $serviceKind) {
                    ForEach(HayReelRequestServiceKind.allCases) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                .pickerStyle(.segmented)

                TextField("https://requests.example.com", text: $baseURLText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .padding(14)
                    .background(
                        HayReelColor.surfaceElevated,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                    .foregroundStyle(HayReelColor.onSurface)

                SecureField("API key", text: $apiKeyText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(14)
                    .background(
                        HayReelColor.surfaceElevated,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                    .foregroundStyle(HayReelColor.onSurface)

                Button(store.isBusy ? "Connecting…" : "Save Connection") {
                    Task {
                        let ok = await store.connect(
                            baseURLRaw: baseURLText,
                            apiKey: apiKeyText,
                            kind: serviceKind)
                        if ok {
                            apiKeyText = ""
                            showConnectionForm = false
                        }
                    }
                }
                .buttonStyle(HayReelPrimaryButtonStyle())
                .disabled(store.isBusy
                          || baseURLText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || apiKeyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Text("Create an API key in Overseerr or Jellyseerr settings. HayReel stores the key in the Keychain on this device.")
                    .font(.caption)
                    .foregroundStyle(HayReelColor.secondaryText)
            }
        }
        .padding(HayReelMetrics.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            HayReelColor.surface,
            in: RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous)
                .stroke(HayReelColor.outline, lineWidth: 1)
        )
    }

    private var searchCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Find a Title")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(HayReelColor.onSurface)
            HStack(spacing: 10) {
                TextField("Search movies or series", text: $searchText)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .padding(14)
                    .background(
                        HayReelColor.surfaceElevated,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                    .foregroundStyle(HayReelColor.onSurface)
                    .onSubmit {
                        Task { await store.search(searchText) }
                    }
                Button("Search") {
                    Task { await store.search(searchText) }
                }
                .buttonStyle(HayReelSecondaryButtonStyle())
                .disabled(store.isBusy || searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(HayReelMetrics.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            HayReelColor.surface,
            in: RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous)
                .stroke(HayReelColor.outline, lineWidth: 1)
        )
    }

    private var searchResultsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("SEARCH RESULTS")
                .font(.caption2.bold())
                .tracking(1.1)
                .foregroundStyle(HayReelColor.secondaryText)
            ForEach(store.searchResults) { hit in
                HayReelRequestSearchRow(hit: hit) {
                    Task { _ = await store.request(hit) }
                }
            }
        }
    }

    private var emptyState: some View {
        HayReelEmptyStateView(
            icon: "plus.circle",
            title: store.isConnected ? "No requests yet" : "Connect to start requesting",
            subtitle: store.isConnected
                ? "Search above or tap Request on a movie or series detail screen."
                : "Add Overseerr or Jellyseerr in this hub, then request titles from search or detail."
        )
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    private func section(title: String, records: [HayReelRequestRecord]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title.uppercased())
                .font(.caption2.bold())
                .tracking(1.1)
                .foregroundStyle(HayReelColor.secondaryText)
            ForEach(records) { record in
                HayReelRequestRow(record: record) {
                    Task { await store.cancel(id: record.id) }
                } onRemove: {
                    store.remove(id: record.id)
                }
            }
        }
    }
}

private struct HayReelRequestSearchRow: View {
    let hit: HayReelRequestSearchHit
    let onRequest: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(HayReelColor.surfaceElevated)
                .frame(width: 52, height: 78)
                .overlay {
                    Image(systemName: hit.kind.systemImage)
                        .foregroundStyle(HayReelColor.secondaryText)
                }
            VStack(alignment: .leading, spacing: 4) {
                Text(hit.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(HayReelColor.onSurface)
                    .lineLimit(2)
                Text(hit.detailLine)
                    .font(.caption)
                    .foregroundStyle(HayReelColor.secondaryText)
                    .lineLimit(1)
                Text(hit.kind.title)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(HayReelColor.secondaryText)
            }
            Spacer(minLength: 0)
            Button("Request", action: onRequest)
                .buttonStyle(HayReelSecondaryButtonStyle())
        }
        .padding(HayReelMetrics.padding)
        .background(
            HayReelColor.surface,
            in: RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous)
                .stroke(HayReelColor.outline, lineWidth: 1)
        )
    }
}

private struct HayReelRequestRow: View {
    let record: HayReelRequestRecord
    let onCancel: () -> Void
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(HayReelColor.surfaceElevated)
                    .frame(width: 52, height: 78)
                    .overlay {
                        Image(systemName: record.kind.systemImage)
                            .foregroundStyle(HayReelColor.secondaryText)
                    }
                VStack(alignment: .leading, spacing: 4) {
                    Text(record.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(HayReelColor.onSurface)
                        .lineLimit(2)
                    Text(record.detailLine)
                        .font(.caption)
                        .foregroundStyle(HayReelColor.secondaryText)
                        .lineLimit(1)
                    Text(record.statusLine)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(statusColor)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 10) {
                if record.status.canCancel {
                    Button("Cancel", action: onCancel)
                        .buttonStyle(HayReelSecondaryButtonStyle())
                }
                Button(record.status.isOpen ? "Remove" : "Delete", role: .destructive, action: onRemove)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(HayReelColor.error)
                Spacer(minLength: 0)
            }
        }
        .padding(HayReelMetrics.padding)
        .background(
            HayReelColor.surface,
            in: RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous)
                .stroke(HayReelColor.outline, lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(record.title), \(record.statusLine)")
    }

    private var statusColor: Color {
        switch record.status {
        case .available: HayReelColor.onSurface
        case .declined, .failed: HayReelColor.error
        case .pending, .approved, .processing, .draft: HayReelColor.warning
        case .cancelled: HayReelColor.secondaryText
        }
    }
}
