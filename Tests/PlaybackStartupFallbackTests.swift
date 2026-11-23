import Foundation
// host-test-extra: CubbieStreamPlayerLab/App/UnifiedSourceSettingsView.swift

@main struct PlaybackStartupFallbackTests {
    static func main() async throws {
        let p1 = UnifiedProviderID("provider-1")
        let p2 = UnifiedProviderID("provider-2")
        let p3 = UnifiedProviderID("provider-3")

        let avail1 = UnifiedAvailability(providerID: p1, providerItemID: "item-1", isPlayable: true,
                                         progress: UnifiedPlaybackProgress(positionSeconds: 100, isPlayed: false),
                                         quality: UnifiedQuality(height: 720, bitrate: nil), compatibility: nil, dataCost: nil)
        let avail2 = UnifiedAvailability(providerID: p2, providerItemID: "item-2", isPlayable: true,
                                         progress: UnifiedPlaybackProgress(positionSeconds: 100, isPlayed: false),
                                         quality: UnifiedQuality(height: 1080, bitrate: nil), compatibility: nil, dataCost: nil)
        let avail3 = UnifiedAvailability(providerID: p3, providerItemID: "item-3", isPlayable: true,
                                         progress: UnifiedPlaybackProgress(positionSeconds: 100, isPlayed: false),
                                         quality: UnifiedQuality(height: 2160, bitrate: nil), compatibility: nil, dataCost: nil)

        let playable = UnifiedLibraryItem(id: "movie:tmdb:100", title: "Test Title", year: 2024,
                                          kind: .movie, externalIDs: UnifiedExternalIDs(tmdb: "100"),
                                          availability: [avail1, avail2, avail3])

        // 1. Automatic Bounded Fallback in Smart Auto Mode
        var autoPrefs = UnifiedSourcePreferences()
        autoPrefs.mode = .smartAuto
        autoPrefs.priority = .quality
        autoPrefs.allowsFallback = true

        let autoController = await UnifiedPlaybackFallbackController(playable: playable, preferences: autoPrefs, isManualSelection: false)
        let initial = await autoController.initialSelection()
        try expect(initial?.providerID == p3, "Quality priority should initially choose 4K provider 3")

        // First startup failure: should cleanly advance to provider 2 (1080p)
        let fallbackAction1 = await autoController.handleStartupFailure(error: "Provider 3 stream timed out")
        guard case let .start(candidate2, remainingCount) = fallbackAction1 else {
            throw TestFailure("Expected .start fallback to provider 2, got \(fallbackAction1)")
        }
        try expect(candidate2.providerID == p2, "Fallback should select provider 2 next")
        try expect(remainingCount == 1, "Should have 1 candidate remaining (provider 1)")

        // Second startup failure: should advance to provider 1 (720p)
        let fallbackAction2 = await autoController.handleStartupFailure(error: "Provider 2 transcode error")
        guard case let .start(candidate1, remainingCount2) = fallbackAction2 else {
            throw TestFailure("Expected .start fallback to provider 1, got \(fallbackAction2)")
        }
        try expect(candidate1.providerID == p1, "Fallback should select provider 1 next")
        try expect(remainingCount2 == 0, "Should have 0 candidates remaining")

        // 2. Fallback Exhaustion: All candidates failed
        let fallbackAction3 = await autoController.handleStartupFailure(error: "Provider 1 codec unsupported")
        guard case let .exhausted(lastError) = fallbackAction3 else {
            throw TestFailure("Expected .exhausted after all sources failed, got \(fallbackAction3)")
        }
        try expect(lastError == "Provider 1 codec unsupported", "Exhaustion should report the final error")

        // 3. Explicit Manual Override: Must NEVER silently switch providers
        let manualController = await UnifiedPlaybackFallbackController(playable: playable, preferences: autoPrefs, isManualSelection: true)
        let manualInitial = await manualController.initialSelection(override: p1)
        try expect(manualInitial?.providerID == p1, "Manual selection of provider 1 honored")
        let manualFailure = await manualController.handleStartupFailure(error: "Manual source connection refused")
        guard case let .manualPrompt(reason) = manualFailure else {
            throw TestFailure("Expected .manualPrompt on manual selection failure, got \(manualFailure)")
        }
        try expect(reason.contains("manually selected source"), "Manual failure must prompt user without auto-switch")

        // 4. 'Ask Every Time' Mode: Must NEVER silently switch providers
        var askPrefs = autoPrefs
        askPrefs.mode = .ask
        let askController = await UnifiedPlaybackFallbackController(playable: playable, preferences: askPrefs, isManualSelection: false)
        let askFailure = await askController.handleStartupFailure(error: "Ask mode source failed")
        guard case .manualPrompt = askFailure else {
            throw TestFailure("Expected .manualPrompt in Ask Every Time mode, got \(askFailure)")
        }

        // 5. Disabled Fallback: honors user's allowsFallback = false preference
        var noFallbackPrefs = autoPrefs
        noFallbackPrefs.allowsFallback = false
        let noFallbackController = await UnifiedPlaybackFallbackController(playable: playable, preferences: noFallbackPrefs, isManualSelection: false)
        _ = await noFallbackController.initialSelection()
        let noFallbackAction = await noFallbackController.handleStartupFailure(error: "Primary failed")
        guard case .exhausted = noFallbackAction else {
            throw TestFailure("Expected .exhausted when allowsFallback is false, got \(noFallbackAction)")
        }

        // 6. Resume position preservation contract across fallback
        let runtime = await UnifiedLibraryRuntime(connectionStore: nil)
        let item1 = await runtime.mediaItem(playable, availability: avail1)
        let item2 = await runtime.mediaItem(playable, availability: candidate2)
        try expect(item1.resumePositionTicks == item2.resumePositionTicks,
                   "Resume position (100s) must be preserved across fallback attempts")

        print("Playback startup fallback tests passed")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw TestFailure(message) }
    }
}

private struct TestFailure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}
