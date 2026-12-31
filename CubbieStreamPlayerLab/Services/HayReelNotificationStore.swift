import Foundation
import Observation
import UserNotifications

/// Schedules and delivers HayReel local notifications. Domain planning stays pure;
/// this store owns authorization, UNUserNotificationCenter, and the in-app inbox.
@MainActor
@Observable
final class HayReelNotificationStore {
    private(set) var preferences: HayReelNotificationPreferences
    private(set) var authStatus: HayReelNotificationAuthStatus = .notDetermined
    private(set) var inbox: [HayReelNotificationInboxItem] = []
    private(set) var pendingSportsCount = 0
    private(set) var pendingLiveTVCount = 0
    private(set) var statusMessage: String?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var scheduler: any HayReelNotificationScheduling

    init(defaults: UserDefaults = .standard,
         scheduler: (any HayReelNotificationScheduling)? = nil) {
        self.defaults = defaults
        self.scheduler = scheduler ?? HayReelSystemNotificationScheduler()
        preferences = HayReelNotificationPresentation.loadPreferences(from: defaults)
        inbox = HayReelNotificationPresentation.loadInbox(from: defaults)
    }

    var settingsLabel: String {
        HayReelNotificationPresentation.settingsLabel(prefs: preferences, auth: authStatus)
    }

    func setScheduler(_ scheduler: any HayReelNotificationScheduling) {
        self.scheduler = scheduler
    }

    func refreshAuthorization() async {
        authStatus = await scheduler.authorizationStatus()
    }

    @discardableResult
    func requestAuthorization() async -> Bool {
        let granted = await scheduler.requestAuthorization()
        await refreshAuthorization()
        if granted {
            statusMessage = "Notifications allowed"
        } else if authStatus == .denied {
            statusMessage = "Notifications denied in system Settings"
        } else {
            statusMessage = "Notifications not enabled"
        }
        return granted
    }

    func updatePreferences(_ mutate: (inout HayReelNotificationPreferences) -> Void) {
        var next = preferences
        mutate(&next)
        preferences = next
        HayReelNotificationPresentation.savePreferences(next, to: defaults)
        if !next.isEnabled {
            Task { await clearDeferredSchedules() }
        }
    }

    func setEnabled(_ enabled: Bool) {
        updatePreferences { $0.isEnabled = enabled }
        if enabled {
            Task {
                _ = await requestAuthorization()
            }
        }
    }

    func clearInbox() {
        inbox = []
        HayReelNotificationPresentation.saveInbox(inbox, to: defaults)
    }

    // MARK: - Sports / Live TV sync

    func syncSportsReminders(_ candidates: [HayReelSportsReminderCandidate], now: Date = .now) async {
        await refreshAuthorization()
        let planned = HayReelNotificationPresentation.planSportsReminders(
            candidates: candidates, preferences: preferences, now: now)
        if preferences.isCategoryEnabled(.sports), authStatus.canDeliver {
            await scheduler.replacePending(
                categoryPrefix: HayReelNotificationCategory.sports.idPrefix,
                requests: planned)
            pendingSportsCount = planned.count
            for item in planned.prefix(3) {
                recordInbox(HayReelNotificationPresentation.inboxItem(from: item, kind: .scheduled, at: now))
            }
        } else {
            await scheduler.cancelAll(categoryPrefix: HayReelNotificationCategory.sports.idPrefix)
            pendingSportsCount = 0
        }
    }

    func syncLiveTVReminders(_ candidates: [HayReelLiveTVReminderCandidate], now: Date = .now) async {
        await refreshAuthorization()
        let planned = HayReelNotificationPresentation.planLiveTVReminders(
            candidates: candidates, preferences: preferences, now: now)
        if preferences.isCategoryEnabled(.liveTV), authStatus.canDeliver {
            await scheduler.replacePending(
                categoryPrefix: HayReelNotificationCategory.liveTV.idPrefix,
                requests: planned)
            pendingLiveTVCount = planned.count
            for item in planned.prefix(3) {
                recordInbox(HayReelNotificationPresentation.inboxItem(from: item, kind: .scheduled, at: now))
            }
        } else {
            await scheduler.cancelAll(categoryPrefix: HayReelNotificationCategory.liveTV.idPrefix)
            pendingLiveTVCount = 0
        }
    }

    // MARK: - Immediate alerts

    func notifyDownloadReady(title: String, mediaID: String) async {
        guard preferences.isCategoryEnabled(.downloads) else { return }
        await refreshAuthorization()
        guard authStatus.canDeliver else { return }
        let planned = HayReelNotificationPresentation.downloadReadyNotification(
            title: title, mediaID: mediaID)
        await scheduler.deliverImmediate(planned)
        recordInbox(HayReelNotificationPresentation.inboxItem(from: planned, kind: .delivered))
    }

    func notifyDownloadFailed(title: String, mediaID: String, message: String) async {
        guard preferences.isCategoryEnabled(.downloads) else { return }
        await refreshAuthorization()
        guard authStatus.canDeliver else { return }
        let planned = HayReelNotificationPresentation.downloadFailedNotification(
            title: title, mediaID: mediaID, message: message)
        await scheduler.deliverImmediate(planned)
        recordInbox(HayReelNotificationPresentation.inboxItem(from: planned, kind: .delivered))
    }

    func notifyRequestStatus(title: String, requestID: String, statusTitle: String) async {
        guard preferences.isCategoryEnabled(.requests) else { return }
        await refreshAuthorization()
        guard authStatus.canDeliver else { return }
        let planned = HayReelNotificationPresentation.requestStatusNotification(
            title: title, requestID: requestID, statusTitle: statusTitle)
        await scheduler.deliverImmediate(planned)
        recordInbox(HayReelNotificationPresentation.inboxItem(from: planned, kind: .delivered))
    }

    private func clearDeferredSchedules() async {
        await scheduler.cancelAll(categoryPrefix: HayReelNotificationCategory.sports.idPrefix)
        await scheduler.cancelAll(categoryPrefix: HayReelNotificationCategory.liveTV.idPrefix)
        pendingSportsCount = 0
        pendingLiveTVCount = 0
    }

    private func recordInbox(_ item: HayReelNotificationInboxItem) {
        HayReelNotificationPresentation.prependInbox(item, into: &inbox)
        HayReelNotificationPresentation.saveInbox(inbox, to: defaults)
    }
}

// MARK: - Scheduler protocol

@MainActor
protocol HayReelNotificationScheduling: AnyObject {
    func requestAuthorization() async -> Bool
    func authorizationStatus() async -> HayReelNotificationAuthStatus
    func replacePending(categoryPrefix: String, requests: [HayReelPlannedNotification]) async
    func cancelAll(categoryPrefix: String) async
    func deliverImmediate(_ notification: HayReelPlannedNotification) async
}

@MainActor
final class HayReelMemoryNotificationScheduler: HayReelNotificationScheduling {
    var authStatus: HayReelNotificationAuthStatus = .authorized
    var grantOnRequest = true
    private(set) var pending: [HayReelPlannedNotification] = []
    private(set) var delivered: [HayReelPlannedNotification] = []

    func requestAuthorization() async -> Bool {
        authStatus = grantOnRequest ? .authorized : .denied
        return grantOnRequest
    }

    func authorizationStatus() async -> HayReelNotificationAuthStatus { authStatus }

    func replacePending(categoryPrefix: String, requests: [HayReelPlannedNotification]) async {
        pending.removeAll { $0.id.hasPrefix(categoryPrefix) }
        pending.append(contentsOf: requests)
    }

    func cancelAll(categoryPrefix: String) async {
        pending.removeAll { $0.id.hasPrefix(categoryPrefix) }
    }

    func deliverImmediate(_ notification: HayReelPlannedNotification) async {
        delivered.append(notification)
    }
}

@MainActor
final class HayReelSystemNotificationScheduler: HayReelNotificationScheduling {
    private let center: UNUserNotificationCenter

    init(center: UNUserNotificationCenter = .current()) {
        self.center = center
    }

    func requestAuthorization() async -> Bool {
        do {
            return try await center.requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            return false
        }
    }

    func authorizationStatus() async -> HayReelNotificationAuthStatus {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        case .authorized: return .authorized
        case .provisional: return .provisional
        case .ephemeral: return .ephemeral
        @unknown default: return .notDetermined
        }
    }

    func replacePending(categoryPrefix: String, requests: [HayReelPlannedNotification]) async {
        let existing = await center.pendingNotificationRequests()
        let removeIDs = existing.map(\.identifier).filter { $0.hasPrefix(categoryPrefix) }
        if !removeIDs.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: removeIDs)
        }
        for request in requests {
            guard let fireDate = request.fireDate else { continue }
            let content = makeContent(request)
            let comps = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute, .second], from: fireDate)
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            let unRequest = UNNotificationRequest(
                identifier: request.id, content: content, trigger: trigger)
            try? await center.add(unRequest)
        }
    }

    func cancelAll(categoryPrefix: String) async {
        let existing = await center.pendingNotificationRequests()
        let removeIDs = existing.map(\.identifier).filter { $0.hasPrefix(categoryPrefix) }
        if !removeIDs.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: removeIDs)
        }
    }

    func deliverImmediate(_ notification: HayReelPlannedNotification) async {
        let content = makeContent(notification)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 0.5, repeats: false)
        let request = UNNotificationRequest(
            identifier: notification.id, content: content, trigger: trigger)
        try? await center.add(request)
    }

    private func makeContent(_ notification: HayReelPlannedNotification) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.body = notification.body
        content.sound = .default
        content.threadIdentifier = notification.threadID ?? notification.category.rawValue
        content.userInfo = notification.userInfo
        return content
    }
}
