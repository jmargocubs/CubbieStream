import SwiftUI

/// Settings hub for HayReel local notifications (Sports, Downloads, Requests, Live TV).
struct HayReelNotificationsHubView: View {
    @Bindable var store: HayReelNotificationStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: HayReelMetrics.largePadding) {
                header
                masterCard
                categorySection
                leadSection
                statusSection
                inboxSection
            }
            .padding(.horizontal, HayReelMetrics.padding)
            .padding(.top, HayReelMetrics.smallPadding)
            .padding(.bottom, HayReelMetrics.largePadding)
        }
        .background(HayReelColor.background.ignoresSafeArea())
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(HayReelColor.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .task { await store.refreshAuthorization() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("NOTIFICATIONS")
                .font(.caption.bold())
                .tracking(1.2)
                .foregroundStyle(HayReelColor.secondaryText)
            Text("Stay ahead of games and queues")
                .font(.hayHeadline)
                .foregroundStyle(HayReelColor.onSurface)
            Text("Local alerts for favorite-team tip-offs, favorite Live TV programs, finished downloads, and request status. Nothing leaves this device.")
                .font(.caption)
                .foregroundStyle(HayReelColor.secondaryText)
        }
    }

    private var masterCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: Binding(
                get: { store.preferences.isEnabled },
                set: { store.setEnabled($0) }
            )) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Enable notifications")
                        .font(.haySubheadline)
                        .foregroundStyle(HayReelColor.onSurface)
                    Text(store.authStatus.title)
                        .font(.caption)
                        .foregroundStyle(HayReelColor.secondaryText)
                }
            }
            .tint(HayReelColor.onSurface)

            if store.preferences.isEnabled, store.authStatus != .authorized {
                Button {
                    Task { _ = await store.requestAuthorization() }
                } label: {
                    Label("Allow notifications", systemImage: "bell.badge")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(HayReelColor.chromeRestingFill, in: RoundedRectangle(cornerRadius: HayReelMetrics.cornerRadius))
                }
                .buttonStyle(.plain)
                .foregroundStyle(HayReelColor.onSurface)
            }
        }
        .padding(HayReelMetrics.padding)
        .background(HayReelColor.surface, in: RoundedRectangle(cornerRadius: HayReelMetrics.cornerRadius))
    }

    private var categorySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("CATEGORIES")
            ForEach(HayReelNotificationCategory.allCases) { category in
                Toggle(isOn: binding(for: category)) {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(category.title)
                                .font(.haySubheadline)
                                .foregroundStyle(HayReelColor.onSurface)
                            Text(category.detail)
                                .font(.caption)
                                .foregroundStyle(HayReelColor.secondaryText)
                        }
                    } icon: {
                        Image(systemName: category.systemImage)
                            .foregroundStyle(HayReelColor.secondaryText)
                    }
                }
                .tint(HayReelColor.onSurface)
                .disabled(!store.preferences.isEnabled)
                .padding(HayReelMetrics.padding)
                .background(HayReelColor.surface, in: RoundedRectangle(cornerRadius: HayReelMetrics.cornerRadius))
            }
        }
    }

    private var leadSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("TIMING")
            leadPicker(
                title: "Sports lead time",
                selection: Binding(
                    get: { store.preferences.sportsLead },
                    set: { value in store.updatePreferences { $0.sportsLead = value } }
                )
            )
            leadPicker(
                title: "Live TV lead time",
                selection: Binding(
                    get: { store.preferences.liveTVLead },
                    set: { value in store.updatePreferences { $0.liveTVLead = value } }
                )
            )
        }
    }

    private var statusSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("SCHEDULE")
            HStack {
                metric("Sports pending", value: "\(store.pendingSportsCount)")
                metric("Live TV pending", value: "\(store.pendingLiveTVCount)")
            }
            if let message = store.statusMessage, !message.isEmpty {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(HayReelColor.secondaryText)
            }
        }
    }

    private var inboxSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                sectionTitle("RECENT")
                Spacer()
                if !store.inbox.isEmpty {
                    Button("Clear") { store.clearInbox() }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(HayReelColor.secondaryText)
                }
            }
            if store.inbox.isEmpty {
                Text("Scheduled and delivered alerts appear here.")
                    .font(.caption)
                    .foregroundStyle(HayReelColor.secondaryText)
                    .padding(HayReelMetrics.padding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(HayReelColor.surface, in: RoundedRectangle(cornerRadius: HayReelMetrics.cornerRadius))
            } else {
                ForEach(store.inbox.prefix(12)) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(item.category.title.uppercased())
                                .font(.caption2.bold())
                                .tracking(0.8)
                                .foregroundStyle(HayReelColor.secondaryText)
                            Spacer()
                            Text(item.kind.rawValue.capitalized)
                                .font(.caption2)
                                .foregroundStyle(HayReelColor.secondaryText)
                        }
                        Text(item.title)
                            .font(.haySubheadline)
                            .foregroundStyle(HayReelColor.onSurface)
                        Text(item.body)
                            .font(.caption)
                            .foregroundStyle(HayReelColor.secondaryText)
                    }
                    .padding(HayReelMetrics.padding)
                    .background(HayReelColor.surface, in: RoundedRectangle(cornerRadius: HayReelMetrics.cornerRadius))
                }
            }
        }
    }

    private func leadPicker(
        title: String,
        selection: Binding<HayReelNotificationLeadMinutes>
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.bold())
                .foregroundStyle(HayReelColor.secondaryText)
            HStack(spacing: 8) {
                ForEach(HayReelNotificationLeadMinutes.allCases) { lead in
                    Button {
                        selection.wrappedValue = lead
                    } label: {
                        Text(lead.title)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(
                                selection.wrappedValue == lead
                                    ? HayReelColor.onSurface.opacity(0.18)
                                    : HayReelColor.chromeRestingFill,
                                in: Capsule()
                            )
                            .overlay(
                                Capsule().strokeBorder(
                                    selection.wrappedValue == lead
                                        ? HayReelColor.onSurface.opacity(0.35)
                                        : HayReelColor.chromeRestingBorder
                                )
                            )
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(HayReelColor.onSurface)
                    .disabled(!store.preferences.isEnabled)
                }
            }
        }
        .padding(HayReelMetrics.padding)
        .background(HayReelColor.surface, in: RoundedRectangle(cornerRadius: HayReelMetrics.cornerRadius))
    }

    private func metric(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased())
                .font(.caption2.bold())
                .tracking(0.8)
                .foregroundStyle(HayReelColor.secondaryText)
            Text(value)
                .font(.title3.bold())
                .foregroundStyle(HayReelColor.onSurface)
        }
        .padding(HayReelMetrics.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HayReelColor.surface, in: RoundedRectangle(cornerRadius: HayReelMetrics.cornerRadius))
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.caption.bold())
            .tracking(1.2)
            .foregroundStyle(HayReelColor.secondaryText)
    }

    private func binding(for category: HayReelNotificationCategory) -> Binding<Bool> {
        Binding(
            get: {
                switch category {
                case .sports: store.preferences.sportsEnabled
                case .downloads: store.preferences.downloadsEnabled
                case .requests: store.preferences.requestsEnabled
                case .liveTV: store.preferences.liveTVEnabled
                }
            },
            set: { value in
                store.updatePreferences { prefs in
                    switch category {
                    case .sports: prefs.sportsEnabled = value
                    case .downloads: prefs.downloadsEnabled = value
                    case .requests: prefs.requestsEnabled = value
                    case .liveTV: prefs.liveTVEnabled = value
                    }
                }
            }
        )
    }
}
