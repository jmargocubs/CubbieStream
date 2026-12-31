import Foundation

@main
struct HayReelUnderstoryTests {
    @MainActor static func main() async {
        testPreferenceLabels()
        testCueGenerationAndSpoilerFilter()
        testActiveCueTiming()
        testStorePersistence()
        print("HayReelUnderstoryTests passed")
    }

    private static func testPreferenceLabels() {
        let off = HayReelUnderstoryPreferences.default
        precondition(HayReelUnderstoryPresentation.settingsLabel(prefs: off) == "Understory")

        var on = off
        on.isEnabled = true
        on.density = .rich
        on.spoilerSafe = true
        precondition(
            HayReelUnderstoryPresentation.settingsLabel(prefs: on)
                == "Understory (on · rich · spoiler-safe)"
        )

        on.spoilerSafe = false
        precondition(
            HayReelUnderstoryPresentation.settingsLabel(prefs: on) == "Understory (on · rich)"
        )
    }

    private static func testCueGenerationAndSpoilerFilter() {
        let item = HayReelUnderstoryPresentation.previewSampleItem()
        var prefs = HayReelUnderstoryPreferences.default
        prefs.isEnabled = true
        prefs.density = .standard
        prefs.spoilerSafe = true
        prefs.language = .spanish

        let session = HayReelUnderstoryPresentation.generateCues(
            for: item, durationSeconds: 108 * 60, preferences: prefs)
        precondition(session.isPreview)
        precondition(session.cues.count == prefs.density.targetCueCount)
        precondition(session.cues.contains { $0.headline.hasPrefix("[ES]") })
        precondition(session.cues.contains { $0.kind == .character })
        precondition(session.cues.contains { $0.isSpoiler })

        let visible = HayReelUnderstoryPresentation.visibleCues(in: session, preferences: prefs)
        precondition(visible.allSatisfy { !$0.isSpoiler })
        precondition(visible.count < session.cues.count)

        prefs.spoilerSafe = false
        let all = HayReelUnderstoryPresentation.visibleCues(in: session, preferences: prefs)
        precondition(all.count == session.cues.count)
    }

    private static func testActiveCueTiming() {
        let item = HayReelUnderstoryPresentation.previewSampleItem()
        var prefs = HayReelUnderstoryPreferences.default
        prefs.isEnabled = true
        prefs.density = .sparse
        prefs.spoilerSafe = true
        let session = HayReelUnderstoryPresentation.generateCues(
            for: item, durationSeconds: 3_600, preferences: prefs)
        precondition(!session.cues.isEmpty)
        let first = session.cues[0]
        let active = HayReelUnderstoryPresentation.activeCue(
            at: first.startSeconds + 1, in: session, preferences: prefs)
        precondition(active?.id == first.id)
        let miss = HayReelUnderstoryPresentation.activeCue(
            at: first.endSeconds + 0.5, in: session, preferences: prefs)
        precondition(miss?.id != first.id || miss == nil || session.cues.count == 1)
    }

    @MainActor
    private static func testStorePersistence() {
        let suite = "HayReelUnderstoryTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = HayReelUnderstoryStore(defaults: defaults)
        precondition(!store.isEnabled)
        store.setEnabled(true)
        store.updatePreferences {
            $0.density = .rich
            $0.style = .captionStrip
            $0.language = .french
            $0.spoilerSafe = false
        }
        store.loadPreviewSample(durationSeconds: 90 * 60)
        precondition(store.cueCount == HayReelUnderstoryDensity.rich.targetCueCount)
        precondition(store.session?.cues.contains { $0.headline.hasPrefix("[FR]") } == true)

        let reloaded = HayReelUnderstoryStore(defaults: defaults)
        precondition(reloaded.isEnabled)
        precondition(reloaded.preferences.density == .rich)
        precondition(reloaded.preferences.style == .captionStrip)
        precondition(reloaded.preferences.language == .french)
        precondition(reloaded.preferences.spoilerSafe == false)
        precondition(reloaded.settingsLabel.contains("rich"))
    }
}
