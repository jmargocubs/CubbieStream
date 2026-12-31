import SwiftUI

/// Focus-first Notifications inbox for Apple TV.
private enum HayReelNotificationsFilter: String, CaseIterable, Identifiable {
    case all, unread, sports, downloads, requests, together, listen, liveTV, library

    var id: Self { self }

    var title: String {
        switch self {
        case .all: "All"
        case .unread: "Unread"
        case .sports: "Sports"
        case .downloads: "Downloads"
        case .requests: "Requests"
        case .together: "Together"
        case .listen: "Listen"
        case .liveTV: "Live TV"
        case .library: "Library"
        }
    }

    var category: HayReelNotificationCategory? {
        switch self {
        case .all, .unread: nil
        case .sports: .sports
        case .downloads: .downloads
        case .requests: .requests
        case .together: .together
        case .listen: .listen
        case .liveTV: .liveTV
        case .library: .library
        }
    }
}

struct HayReelNotificationsView: View {
    @Environment(HayReelSession.self) private var session
    @State private var filter: HayReelNotificationsFilter = .unread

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
                        notificationCard(item)
                    }
                }
                preferencesSection
            }
            .padding(.horizontal, 60)
            .padding(.vertical, 40)
        }
        .background(HayReelBackdrop())
        .navigationTitle("Notifications")
        .task {
            session.refreshDerivedNotifications()
        }
    }

    private var visibleItems: [HayReelNotificationItem] {
        let base: [HayReelNotificationItem]
        switch filter {
        case .all:
            base = session.notifications
        case .unread:
            base = session.unreadNotifications
        case .sports, .downloads, .requests, .together, .listen, .liveTV, .library:
            guard let category = filter.category else { return [] }
            base = session.notifications.filter { $0.category == category }
        }
        return base
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Notifications")
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(HayReelTheme.textPrimary)
            Text("Sports tips, downloads, requests, Watch Together, and Listen updates for the living room.")
                .font(.title3)
                .foregroundStyle(HayReelTheme.textSecondary)
        }
        .focusSection()
    }

    private var summaryRow: some View {
        HStack(spacing: 20) {
            summaryChip(title: "Unread", value: "\(session.unreadNotifications.count)", tint: HayReelTheme.live)
            summaryChip(title: "Total", value: "\(session.notifications.count)", tint: HayReelTheme.accent)
            if session.unreadNotifications.count > 0 {
                Button {
                    session.markAllNotificationsRead()
                } label: {
                    Label("Mark All Read", systemImage: "checkmark.circle")
                        .frame(minWidth: 200, minHeight: 72)
                }
                .buttonStyle(.borderedProminent)
            }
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
        .frame(minWidth: 160, alignment: .leading)
        .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var filterRow: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 16) {
                ForEach(HayReelNotificationsFilter.allCases) { option in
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
        case .all: "No notifications yet"
        case .unread: "You're caught up"
        default: "Nothing in \(filter.title)"
        }
    }

    private var emptySubtitle: String {
        switch filter {
        case .all:
            "Downloads, request availability, sports tip-offs, and Watch Together invites appear here."
        case .unread:
            "New alerts from enabled categories land in Unread."
        default:
            "Turn the category on below if you want these alerts."
        }
    }

    private func notificationCard(_ item: HayReelNotificationItem) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Label(item.category.title, systemImage: item.category.systemImage)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(HayReelTheme.accent)
                if !item.isRead {
                    Text("NEW")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(HayReelTheme.live)
                }
                Spacer(minLength: 0)
                Text(item.createdAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(HayReelTheme.textSecondary)
            }

            Text(item.title)
                .font(.title2.weight(.bold))
                .foregroundStyle(HayReelTheme.textPrimary)
            Text(item.body)
                .font(.body)
                .foregroundStyle(HayReelTheme.textSecondary)

            HStack(spacing: 16) {
                Button {
                    session.openNotification(item)
                } label: {
                    Label(actionTitle(for: item), systemImage: "arrow.forward.circle.fill")
                        .frame(minWidth: 200, minHeight: 56)
                }
                .buttonStyle(.borderedProminent)

                if !item.isRead {
                    Button {
                        session.markNotificationRead(id: item.id)
                    } label: {
                        Label("Mark Read", systemImage: "checkmark")
                            .frame(minWidth: 160, minHeight: 56)
                    }
                    .buttonStyle(.bordered)
                }

                Button {
                    session.removeNotification(id: item.id)
                } label: {
                    Label("Dismiss", systemImage: "xmark")
                        .frame(minWidth: 140, minHeight: 56)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            item.isRead ? HayReelTheme.surface : HayReelTheme.surfaceElevated,
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(item.isRead ? Color.clear : HayReelTheme.border, lineWidth: 2)
        )
        .focusSection()
    }

    private func actionTitle(for item: HayReelNotificationItem) -> String {
        switch item.action {
        case .openSportsEvent: "Open Matchup"
        case .playLiveChannel: "Tune Channel"
        case .openLiveGuide: "Open Guide"
        case .playLibraryItem: "Play"
        case .openLibraryItem: "Open Title"
        case .openDownloads: "Open Downloads"
        case .openRequest: "Open Request"
        case .openWatchParty: "Open Party"
        case .playAudio: "Play"
        case .openAudiobook, .openPodcastShow: "Open"
        case .openListen: "Open Listen"
        case .openTab: "Open"
        case .none: "View"
        }
    }

    private var preferencesSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(
                title: "Alert Preferences",
                subtitle: "Choose which living-room alerts HayReel keeps in this inbox."
            )
            ForEach(HayReelNotificationCategory.allCases) { category in
                Button {
                    session.toggleNotificationCategory(category)
                } label: {
                    HStack(spacing: 20) {
                        Label(category.title, systemImage: category.systemImage)
                            .font(.headline)
                            .foregroundStyle(HayReelTheme.textPrimary)
                        Spacer()
                        Text(session.notificationPreferences.isEnabled(category) ? "On" : "Off")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(
                                session.notificationPreferences.isEnabled(category)
                                    ? HayReelTheme.accent
                                    : HayReelTheme.textSecondary
                            )
                    }
                    .padding(.horizontal, 24)
                    .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
                }
                .buttonStyle(.card)
            }
        }
        .focusSection()
    }
}
