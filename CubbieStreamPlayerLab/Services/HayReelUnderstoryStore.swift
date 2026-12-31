import Foundation
import Observation

/// Persists Understory preferences and the active playback cue session.
@MainActor
@Observable
final class HayReelUnderstoryStore {
    private(set) var preferences: HayReelUnderstoryPreferences
    private(set) var session: HayReelUnderstorySession?
    private(set) var statusMessage: String?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var lastItem: MediaItem?
    @ObservationIgnored private var lastDuration: TimeInterval = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        preferences = HayReelUnderstoryPresentation.loadPreferences(from: defaults)
    }

    var settingsLabel: String {
        HayReelUnderstoryPresentation.settingsLabel(prefs: preferences)
    }

    var isEnabled: Bool { preferences.isEnabled }

    var cueCount: Int { session?.cues.count ?? 0 }

    var visibleCueCount: Int {
        guard let session else { return 0 }
        return HayReelUnderstoryPresentation.visibleCues(in: session, preferences: preferences).count
    }

    func setStatusMessage(_ message: String?) {
        statusMessage = message
    }

    func updatePreferences(_ mutate: (inout HayReelUnderstoryPreferences) -> Void) {
        var next = preferences
        mutate(&next)
        let densityChanged = next.density != preferences.density
        let languageChanged = next.language != preferences.language
        preferences = next
        HayReelUnderstoryPresentation.savePreferences(next, to: defaults)
        if (densityChanged || languageChanged), let item = lastItem {
            prepare(for: item, durationSeconds: lastDuration)
        }
    }

    func setEnabled(_ enabled: Bool) {
        updatePreferences { $0.isEnabled = enabled }
    }

    func prepare(for item: MediaItem, durationSeconds: TimeInterval) {
        lastItem = item
        lastDuration = durationSeconds
        let built = HayReelUnderstoryPresentation.generateCues(
            for: item,
            durationSeconds: durationSeconds,
            preferences: preferences
        )
        session = built
        defaults.set(item.id, forKey: HayReelUnderstoryPresentation.lastSessionKey)
        statusMessage = built.isPreview
            ? "On-device Understory ready · \(built.cues.count) cues"
            : "Understory ready · \(built.cues.count) cues"
    }

    func replaceCues(_ session: HayReelUnderstorySession) {
        self.session = session
        defaults.set(session.mediaID, forKey: HayReelUnderstoryPresentation.lastSessionKey)
    }

    func clearSession() {
        session = nil
        lastItem = nil
        lastDuration = 0
    }

    func cue(at seconds: TimeInterval) -> HayReelUnderstoryCue? {
        guard preferences.isEnabled, let session else { return nil }
        return HayReelUnderstoryPresentation.activeCue(
            at: seconds,
            in: session,
            preferences: preferences
        )
    }

    /// Seeds a demo session from the sample title for the Settings hub preview.
    func loadPreviewSample(durationSeconds: TimeInterval = 108 * 60) {
        let item = HayReelUnderstoryPresentation.previewSampleItem()
        prepare(for: item, durationSeconds: durationSeconds)
    }
}
