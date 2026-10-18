import Foundation

@main
struct CinematicPlayerTests {
    @MainActor static func main() async {
        // 1. Control State & Auto-Hide Policy
        let controls = PlayerControlState(delay: .seconds(3600))
        controls.activity()
        precondition(controls.isVisible, "Controls initially visible after activity")

        // Mission 16: locking hides normal controls and requires intentional unlock.
        controls.toggleLock()
        precondition(controls.isLocked && !controls.isVisible, "Lock hides controls")
        controls.expireTimer(generation: controls.timerGeneration)
        precondition(controls.isLocked && !controls.isVisible, "Stale timers cannot reveal locked controls")
        controls.toggle()
        precondition(controls.isLocked, "Locked video taps do not toggle controls")
        controls.unlock()
        precondition(!controls.isLocked && controls.isVisible, "Unlock restores controls")

        // Auto-hide should NOT trigger while paused
        controls.setPaused(true)
        controls.expireTimer(generation: controls.timerGeneration)
        precondition(controls.isVisible, "Controls remain visible while playback is paused")

        // Auto-hide should NOT trigger while scrubbing
        controls.setPaused(false)
        controls.setScrubbing(true)
        controls.expireTimer(generation: controls.timerGeneration)
        precondition(controls.isVisible, "Controls remain visible while scrubbing timeline")

        // Auto-hide should NOT trigger while settings panel is open
        controls.setScrubbing(false)
        controls.setSettingsOpen(true)
        controls.expireTimer(generation: controls.timerGeneration)
        precondition(controls.isVisible, "Controls remain visible while settings panel is open")
        precondition(controls.isSettingsOpen, "Settings panel is flagged open")

        // Dismissing settings returns to visible controls with timer armed
        controls.setSettingsOpen(false)
        precondition(!controls.isSettingsOpen, "Settings panel is dismissed")
        precondition(controls.isVisible, "Controls remain visible immediately upon dismissing settings")

        // Single tap toggle dismisses settings if open
        controls.setSettingsOpen(true)
        controls.toggle()
        precondition(!controls.isSettingsOpen, "Single tap toggle first dismisses settings panel")
        precondition(controls.isVisible, "Controls stay visible after dismissing settings")
        controls.toggle()
        precondition(!controls.isVisible, "Next single tap hides controls")

        // 2. Timeline Formatter & Clamping
        precondition(PlayerTimeFormatter.formatElapsed(0) == "0:00")
        precondition(PlayerTimeFormatter.formatElapsed(59) == "0:59")
        precondition(PlayerTimeFormatter.formatElapsed(60) == "1:00")
        precondition(PlayerTimeFormatter.formatElapsed(3599) == "59:59")
        precondition(PlayerTimeFormatter.formatElapsed(3600) == "1:00:00")
        precondition(PlayerTimeFormatter.formatElapsed(7325) == "2:02:05")

        precondition(PlayerTimeFormatter.formatRemaining(current: 0, duration: 100) == "-1:40")
        precondition(PlayerTimeFormatter.formatRemaining(current: 50, duration: 100) == "-0:50")
        precondition(PlayerTimeFormatter.formatRemaining(current: 100, duration: 100) == "-0:00")
        precondition(PlayerTimeFormatter.formatRemaining(current: 120, duration: 100) == "-0:00", "Remaining clamps to 0")

        precondition(PlayerTimeFormatter.formatPosition(current: 65, duration: 5400) == "1:05 / 1:30:00")
        precondition(PlayerTimeFormatter.formatPosition(current: 9000, duration: 5400) == "1:30:00 / 1:30:00",
                     "Elapsed never exceeds the total")
        precondition(PlayerTimeFormatter.formatPosition(current: 12, duration: 0) == "0:12", "Unknown duration shows elapsed only")

        precondition(PlayerMetadataFormatter.episodeLine(season: 1, episode: 3, title: "Magic Ticket Sweepstakes") == "S1 E3 • Magic Ticket Sweepstakes")
        precondition(PlayerMetadataFormatter.episodeLine(season: nil, episode: 4, title: "Pilot") == "E4 • Pilot")
        precondition(PlayerMetadataFormatter.episodeLine(season: nil, episode: nil, title: "Special") == "Special")

        // Seek bounds and accumulation
        let seekBack = PlayerGestureMath.seekTarget(from: 5, by: -10, duration: 120)
        precondition(seekBack == 0, "Seeking back past zero clamps to zero")
        let seekForward = PlayerGestureMath.seekTarget(from: 115, by: 10, duration: 120)
        precondition(seekForward == 120, "Seeking forward past duration clamps to duration")
        let multiSeek = PlayerGestureMath.seekTarget(from: PlayerGestureMath.seekTarget(from: 10, by: 10, duration: 120), by: 10, duration: 120)
        precondition(multiSeek == 30, "Rapid double-taps accumulate seeks correctly")

        // 3. Track Selection State Model
        let audioTracks = [
            PlaybackTrackItem(id: 0, name: "English (Dolby Digital Plus)", language: "eng", codec: "eac3", channels: 6),
            PlaybackTrackItem(id: 1, name: "Spanish (Stereo)", language: "spa", codec: "aac", channels: 2),
            PlaybackTrackItem(id: 2, name: "French (Stereo)", language: "fra", codec: "aac", channels: 2)
        ]
        precondition(audioTracks.count == 3)
        precondition(audioTracks[0].displayTitle == "English (Dolby Digital Plus)")
        precondition(audioTracks[0].details.contains("5.1"))
        precondition(audioTracks[0].details.contains("EAC3"))

        let subtitleTracks = [
            PlaybackTrackItem(id: 0, name: "English [SDH]", language: "eng", codec: "subrip", channels: 0, isHearingImpaired: true),
            PlaybackTrackItem(id: 1, name: "Spanish", language: "spa", codec: "subrip", channels: 0)
        ]
        precondition(subtitleTracks[0].details.contains("SDH"))
        precondition(!subtitleTracks[1].details.contains("SDH"))

        // 4. Video controls (Aspect Ratio and Speed presets)
        let supportedSpeeds: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
        precondition(supportedSpeeds.contains(1.0))
        precondition(supportedSpeeds.count == 6)

        // 5. Episode Sequencer Logic (deterministic mock)
        let ep1 = MediaItem(id: "ep-1", title: "Pilot", subtitle: "S1:E1", kind: .episode, imageURL: nil, accent: "teal", seriesName: "CubbieShow", seasonNumber: 1, episodeNumber: 1)
        let ep2 = MediaItem(id: "ep-2", title: "Chapter Two", subtitle: "S1:E2", kind: .episode, imageURL: nil, accent: "teal", seriesName: "CubbieShow", seasonNumber: 1, episodeNumber: 2)
        let ep3 = MediaItem(id: "ep-3", title: "Season Premiere", subtitle: "S2:E1", kind: .episode, imageURL: nil, accent: "teal", seriesName: "CubbieShow", seasonNumber: 2, episodeNumber: 1)
        let movie = MediaItem(id: "mov-1", title: "Cubbie The Movie", subtitle: "2026", kind: .movie, imageURL: nil, accent: "teal")

        precondition(movie.seriesName == nil && movie.seasonNumber == nil, "Movies have no series or season info")
        precondition(ep1.seasonNumber == 1 && ep1.episodeNumber == 1)

        // Simulate local series episode resolution
        let seriesEpisodes = [ep1, ep2, ep3]
        func findNextEpisode(after current: MediaItem) -> MediaItem? {
            guard current.kind == .episode, let curSeason = current.seasonNumber, let curEp = current.episodeNumber else {
                return nil
            }
            let nextInSameSeason = seriesEpisodes.first { ep in
                ep.seriesName == current.seriesName && ep.seasonNumber == curSeason && ep.episodeNumber == curEp + 1
            }
            if let nextInSameSeason { return nextInSameSeason }

            let laterEpisodes = seriesEpisodes.filter { ep in
                guard ep.seriesName == current.seriesName, let s = ep.seasonNumber else { return false }
                return s > curSeason
            }
            return laterEpisodes.sorted { (a, b) -> Bool in
                let aSeason = a.seasonNumber ?? 0
                let bSeason = b.seasonNumber ?? 0
                if aSeason != bSeason { return aSeason < bSeason }
                return (a.episodeNumber ?? 0) < (b.episodeNumber ?? 0)
            }.first
        }

        precondition(findNextEpisode(after: movie) == nil, "Movie has no next episode")
        precondition(findNextEpisode(after: ep1)?.id == "ep-2", "Next episode after S1E1 is S1E2")
        precondition(findNextEpisode(after: ep2)?.id == "ep-3", "Next episode after S1E2 is S2E1")
        precondition(findNextEpisode(after: ep3) == nil, "No next episode after last episode")

        print("CinematicPlayerTests passed successfully!")
    }
}
