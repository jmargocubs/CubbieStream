import Foundation

@main
struct HayReelNotificationsTests {
    @MainActor static func main() async {
        testPreferenceLabels()
        testSportsPlanning()
        testLiveTVPlanning()
        testImmediateBuilders()
        await testStoreSchedulingAndDownloads()
        print("HayReelNotificationsTests passed")
    }

    private static func testPreferenceLabels() {
        let off = HayReelNotificationPreferences.default
        precondition(
            HayReelNotificationPresentation.settingsLabel(prefs: off, auth: .notDetermined)
                == "Notifications"
        )

        var on = off
        on.isEnabled = true
        precondition(
            HayReelNotificationPresentation.settingsLabel(prefs: on, auth: .denied)
                == "Notifications (on · denied)"
        )
        precondition(
            HayReelNotificationPresentation.settingsLabel(prefs: on, auth: .authorized)
                == "Notifications (on · all)"
        )

        on.liveTVEnabled = false
        on.requestsEnabled = false
        precondition(
            HayReelNotificationPresentation.settingsLabel(prefs: on, auth: .authorized)
                == "Notifications (on · 2)"
        )
    }

    private static func testSportsPlanning() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var prefs = HayReelNotificationPreferences.default
        prefs.isEnabled = true
        prefs.sportsLead = .fifteen

        let favorite = HayReelSportsReminderCandidate(
            id: "g1", title: "Cubs vs Sox", leagueLabel: "MLB",
            start: now.addingTimeInterval(3600), isScheduled: true, involvesFavoriteTeam: true)
        let other = HayReelSportsReminderCandidate(
            id: "g2", title: "Lakers vs Celtics", leagueLabel: "NBA",
            start: now.addingTimeInterval(7200), isScheduled: true, involvesFavoriteTeam: false)
        let live = HayReelSportsReminderCandidate(
            id: "g3", title: "Live game", leagueLabel: "NHL",
            start: now.addingTimeInterval(-600), isScheduled: false, involvesFavoriteTeam: true)
        let tooSoon = HayReelSportsReminderCandidate(
            id: "g4", title: "Tip-off soon", leagueLabel: "NBA",
            start: now.addingTimeInterval(30), isScheduled: true, involvesFavoriteTeam: true)

        let planned = HayReelNotificationPresentation.planSportsReminders(
            candidates: [favorite, other, live, tooSoon], preferences: prefs, now: now)
        precondition(planned.count == 1)
        precondition(planned[0].id.hasPrefix(HayReelNotificationCategory.sports.idPrefix))
        precondition(planned[0].userInfo["gameID"] == "g1")
        let expectedFire = favorite.start.addingTimeInterval(-prefs.sportsLead.timeInterval)
        precondition(planned[0].fireDate == expectedFire)

        prefs.isEnabled = false
        precondition(
            HayReelNotificationPresentation.planSportsReminders(
                candidates: [favorite], preferences: prefs, now: now).isEmpty
        )
    }

    private static func testLiveTVPlanning() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var prefs = HayReelNotificationPreferences.default
        prefs.isEnabled = true
        prefs.liveTVLead = .five

        let upcoming = HayReelLiveTVReminderCandidate(
            channelID: "ch1", channelName: "ESPN", programID: "p1",
            programTitle: "SportsCenter",
            start: now.addingTimeInterval(900), end: now.addingTimeInterval(3600))
        let ended = HayReelLiveTVReminderCandidate(
            channelID: "ch2", channelName: "News", programID: "p2",
            programTitle: "Old show",
            start: now.addingTimeInterval(-3600), end: now.addingTimeInterval(-60))
        let tooSoon = HayReelLiveTVReminderCandidate(
            channelID: "ch3", channelName: "Local", programID: "p3",
            programTitle: "Weather",
            start: now.addingTimeInterval(20), end: now.addingTimeInterval(1200))

        let planned = HayReelNotificationPresentation.planLiveTVReminders(
            candidates: [upcoming, ended, tooSoon], preferences: prefs, now: now)
        precondition(planned.count == 1)
        precondition(planned[0].title == "ESPN")
        precondition(planned[0].userInfo["channelID"] == "ch1")
    }

    private static func testImmediateBuilders() {
        let ready = HayReelNotificationPresentation.downloadReadyNotification(
            title: "Arrival", mediaID: "m1")
        precondition(ready.isImmediate)
        precondition(ready.category == .downloads)
        precondition(ready.body.contains("Arrival"))

        let failed = HayReelNotificationPresentation.downloadFailedNotification(
            title: "Arrival", mediaID: "m1", message: "HTTP 500")
        precondition(failed.title == "Download failed")
        precondition(failed.body.contains("HTTP 500"))

        let request = HayReelNotificationPresentation.requestStatusNotification(
            title: "Dune", requestID: "r1", statusTitle: "Available")
        precondition(request.category == .requests)
        precondition(request.body.contains("available"))
    }

    @MainActor
    private static func testStoreSchedulingAndDownloads() async {
        let suite = "HayReelNotificationsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let scheduler = HayReelMemoryNotificationScheduler()
        let store = HayReelNotificationStore(defaults: defaults, scheduler: scheduler)
        store.setEnabled(true)
        await store.refreshAuthorization()
        precondition(store.authStatus == .authorized)

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let candidates = [
            HayReelSportsReminderCandidate(
                id: "g1", title: "Cubs vs Sox", leagueLabel: "MLB",
                start: now.addingTimeInterval(3600), isScheduled: true, involvesFavoriteTeam: true)
        ]
        await store.syncSportsReminders(candidates, now: now)
        precondition(store.pendingSportsCount == 1)
        precondition(scheduler.pending.count == 1)

        await store.notifyDownloadReady(title: "Arrival", mediaID: "m1")
        precondition(scheduler.delivered.count == 1)
        precondition(!store.inbox.isEmpty)

        store.updatePreferences { $0.isEnabled = false }
        await store.syncSportsReminders(candidates, now: now)
        precondition(store.pendingSportsCount == 0)
        precondition(scheduler.pending.isEmpty)
    }
}
