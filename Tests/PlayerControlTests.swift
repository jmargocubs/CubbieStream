import Foundation

@main
struct PlayerControlTests {
    @MainActor static func main() async {
        precondition(UpNextCountdownPolicy.remainingFraction(seconds: 15, total: 15) == 1,
                     "The countdown bar starts full for the configured duration")
        precondition(UpNextCountdownPolicy.remainingFraction(seconds: 5, total: 20) == 0.25)
        precondition(UpNextCountdownPolicy.remainingFraction(seconds: 40, total: 30) == 1
                     && UpNextCountdownPolicy.remainingFraction(seconds: 3, total: 0) == 0)

        // Drive expiry explicitly so these checks never depend on wall-clock timing.
        let controls = PlayerControlState(delay: .seconds(3600))
        controls.activity()
        let initial = controls.timerGeneration
        controls.activity()
        controls.expireTimer(generation: initial)
        precondition(controls.isVisible, "A cancelled timer must not hide controls")
        controls.expireTimer(generation: controls.timerGeneration)
        precondition(!controls.isVisible, "Active timer hides controls")
        controls.toggle()
        precondition(controls.isVisible, "Single tap shows controls")
        controls.toggle()
        precondition(!controls.isVisible, "Single tap hides controls")

        controls.setPaused(true)
        let pausedGeneration = controls.timerGeneration
        controls.expireTimer(generation: pausedGeneration)
        precondition(controls.isVisible, "Paused controls remain visible")
        controls.setPaused(false)
        controls.setScrubbing(true)
        controls.expireTimer(generation: controls.timerGeneration)
        precondition(controls.isVisible, "Scrubbing keeps controls visible")
        controls.setScrubbing(false)
        controls.setVerticalDragging(true)
        controls.expireTimer(generation: controls.timerGeneration)
        precondition(controls.isVisible, "Volume drag keeps controls visible")
        controls.setVerticalDragging(false)

        // Mission 13: Settings open keeps controls visible and pauses auto-hide
        controls.setSettingsOpen(true)
        precondition(controls.isSettingsOpen, "Settings state is marked open")
        precondition(controls.isVisible, "Controls are visible when settings open")
        controls.expireTimer(generation: controls.timerGeneration)
        precondition(controls.isVisible, "Controls remain visible while settings are open")
        controls.toggle()
        precondition(!controls.isSettingsOpen, "Toggle dismisses settings first")
        controls.setSettingsOpen(true)
        controls.setSettingsOpen(false)
        precondition(!controls.isSettingsOpen, "Settings closed successfully")

        controls.cancelTimer()
        let cancelled = controls.timerGeneration
        controls.expireTimer(generation: cancelled - 1)
        precondition(controls.isVisible, "Dismissal cancels timer")

        precondition(PlayerGestureMath.seekTarget(from: 5, by: -10, duration: 100) == 0)
        precondition(PlayerGestureMath.seekTarget(from: 95, by: 10, duration: 100) == 100)
        let repeated = PlayerGestureMath.seekTarget(from: PlayerGestureMath.seekTarget(from: 25, by: 10, duration: 100), by: 10, duration: 100)
        precondition(repeated == 45, "Repeated seek targets accumulate")
        precondition(PlayerGestureMath.volume(from: 0.5, translation: -1000, height: 300) == 1)
        precondition(PlayerGestureMath.volume(from: 0.5, translation: 1000, height: 300) == 0)
        precondition(PlayerGestureMath.volume(from: 0.5, translation: -97.5, height: 300) == 1)
        precondition(PlayerGestureMath.acceptsVolumeDrag(startX: 300, width: 500, height: 250, horizontal: 3, vertical: 20))
        precondition(!PlayerGestureMath.acceptsVolumeDrag(startX: 100, width: 500, height: 250, horizontal: 3, vertical: 20))
        precondition(!PlayerGestureMath.acceptsVolumeDrag(startX: 300, width: 250, height: 500, horizontal: 3, vertical: 20))
        precondition(!PlayerGestureMath.acceptsVolumeDrag(startX: 300, width: 500, height: 250, horizontal: 20, vertical: 12))
        precondition(PlayerGestureMath.acceptsBrightnessDrag(startX: 100, width: 500, height: 250, horizontal: 3, vertical: 20))
        precondition(!PlayerGestureMath.acceptsBrightnessDrag(startX: 300, width: 500, height: 250, horizontal: 3, vertical: 20))
        precondition(PlayerGestureMath.brightness(from: 0.5, translation: 1000, height: 300) == 0)
        precondition(PlayerGestureMath.brightness(from: 0.5, translation: -1000, height: 300) == 1)
        let intro = MediaSegment(kind: .intro, startSeconds: 10, endSeconds: 30)
        precondition(MediaSegmentPlaybackPolicy.visibleSkipSegment(segments: [intro], position: 10,
            duration: 100, isPlaying: true, isScrubbing: false, isActive: true, dismissedIDs: []) == intro)
        precondition(MediaSegmentPlaybackPolicy.visibleSkipSegment(segments: [intro], position: 10,
            duration: 100, isPlaying: false, isScrubbing: false, isActive: true, dismissedIDs: []) == nil)
        precondition(MediaSegmentPlaybackPolicy.visibleSkipSegment(segments: [intro], position: 10,
            duration: 100, isPlaying: true, isScrubbing: true, isActive: true, dismissedIDs: []) == nil)
        precondition(MediaSegmentPlaybackPolicy.visibleSkipSegment(segments: [intro], position: 10,
            duration: 100, isPlaying: true, isScrubbing: false, isActive: true, dismissedIDs: [intro.id]) == nil)
        precondition(MediaSegmentPlaybackPolicy.skipTarget(for: intro, duration: 100) == 30.25)
        let recap = MediaSegment(kind: .recap, startSeconds: 2, endSeconds: 10)
        let touchingIntro = MediaSegment(kind: .intro, startSeconds: 11, endSeconds: 30)
        let mergedSkip = MediaSegmentPlaybackPolicy.visibleSkipAction(segments: [recap, touchingIntro], position: 5,
            duration: 100, isPlaying: true, isScrubbing: false, isActive: true, dismissedIDs: [])
        precondition(mergedSkip?.label == "Skip Recap & Intro" && mergedSkip?.target == 30.25)
        let separatedIntro = MediaSegment(kind: .intro, startSeconds: 20, endSeconds: 30)
        let separateSkip = MediaSegmentPlaybackPolicy.visibleSkipAction(segments: [recap, separatedIntro], position: 5,
            duration: 100, isPlaying: true, isScrubbing: false, isActive: true, dismissedIDs: [])
        precondition(separateSkip?.label == "Skip Recap" && separateSkip?.target == 10.25,
                     "A meaningful gap never gets skipped automatically")
        precondition(MediaSegmentPlaybackPolicy.skipTarget(for: MediaSegment(kind: .recap, startSeconds: 90, endSeconds: 102), duration: 100) == 100)
        precondition(intro.validated(duration: 12) == nil, "Markers beyond duration plus tolerance are ignored")
        var brightness = BrightnessSession()
        brightness.begin(current: 0.42)
        brightness.begin(current: 0.6)
        precondition(brightness.end() == 0.42)
        precondition(brightness.end() == nil)

        // Mission 13: Timeline formatting tests
        precondition(PlayerTimeFormatter.formatElapsed(0) == "0:00")
        precondition(PlayerTimeFormatter.formatElapsed(65) == "1:05")
        precondition(PlayerTimeFormatter.formatElapsed(3665) == "1:01:05")
        precondition(PlayerTimeFormatter.formatRemaining(current: 65, duration: 3665) == "-1:00:00")
        precondition(PlayerTimeFormatter.formatRemaining(current: 0, duration: 100) == "-1:40")
        precondition(PlayerTimeFormatter.formatRemaining(current: 100, duration: 100) == "-0:00")

        precondition(PlaybackReadout.droppedFramesText(nil) == nil, "Missing dropped frames stay hidden")
        precondition(PlaybackReadout.droppedFramesText(3) == "3")
        precondition(PlaybackReadout.bufferingText(isBuffering: false) == nil, "A quiet player has no invented buffer grade")
        precondition(PlaybackReadout.bufferingText(isBuffering: true) == "Buffering")
        precondition(PlaybackReadout.decoderText(nil) == nil)
        precondition(PlaybackReadout.decoderText("") == nil)
        precondition(PlaybackReadout.decoderText("  ") == nil)
        precondition(PlaybackReadout.decoderText("Native (AVPlayer)") == "Native (AVPlayer)")
        precondition(PlaybackReadout.decoderText("Software (FFmpeg / dav1d)") == "Software (FFmpeg / dav1d)")
// Unified Up Next timing uses a duration-relative near-end fallback, never an exact credits claim.
        precondition(UpNextTriggerPolicy.shouldPresent(position: 5_300, duration: 5_400,
                                                       runtimeMinutes: 90))
        precondition(!UpNextTriggerPolicy.shouldPresent(position: 1_000, duration: 5_400,
                                                        runtimeMinutes: 90), "No early prompt")
        precondition(!UpNextTriggerPolicy.shouldPresent(position: 5_200, duration: 5_400,
                                                        runtimeMinutes: 180), "Reject mismatched duration")
        precondition(!UpNextTriggerPolicy.shouldPresent(position: 5_350, duration: 5_400,
                                                        runtimeMinutes: 5), "Reject implausible short runtime")
        precondition(UpNextCountdownPolicy.mayTick(isPlaying: true, isMovieEnded: false,
                                                  isForeground: true, isBuffering: false))
        precondition(!UpNextCountdownPolicy.mayTick(isPlaying: false, isMovieEnded: false,
                                                   isForeground: true, isBuffering: false),
                     "A paused TV countdown holds its remaining time")
        precondition(UpNextCountdownPolicy.mayTick(isPlaying: true, isMovieEnded: false,
                                                  isForeground: true, isBuffering: false),
                     "A resumed TV countdown continues")
        precondition(!UpNextCountdownPolicy.mayTick(isPlaying: true, isMovieEnded: false,
                                                   isForeground: false, isBuffering: false))
        precondition(!UpNextCountdownPolicy.mayTick(isPlaying: true, isMovieEnded: false,
                                                   isForeground: true, isBuffering: true))
        precondition(UpNextTriggerPolicy.mayEvaluate(isPlaying: false, isBuffering: true, isStalled: false),
                     "A near-end prompt may be evaluated while buffering")
        precondition(UpNextTriggerPolicy.mayEvaluate(isPlaying: false, isBuffering: true, isStalled: true),
                     "A near-end prompt may be evaluated while stalled")
        precondition(!UpNextTriggerPolicy.mayEvaluate(isPlaying: false, isBuffering: false, isStalled: false),
                     "A paused player does not newly evaluate Next Up")
        precondition(UpNextCountdownPolicy.mayTick(isPlaying: false, isMovieEnded: true,
                                                  isForeground: true, isBuffering: false),
                     "Movie countdown may finish after EOF")
        let credits = MediaSegment(kind: .credits, startSeconds: 5_200, endSeconds: 5_350)
        precondition(UpNextTriggerPolicy.shouldTrigger(position: 5_200, duration: 5_400,
            runtimeMinutes: nil, credits: credits, markersLoaded: true), "TV credits marker triggers at its start")
        let earlyCredits = MediaSegment(kind: .credits, startSeconds: 2_000, endSeconds: 2_100)
        precondition(!UpNextTriggerPolicy.shouldTrigger(position: 2_000, duration: 5_400,
            runtimeMinutes: nil, credits: earlyCredits, markersLoaded: true),
            "Implausibly early credits cannot trigger autoplay")
        precondition(UpNextTriggerPolicy.shouldTrigger(position: 5_184, duration: 5_400,
            runtimeMinutes: nil, credits: earlyCredits, markersLoaded: true),
            "Untrusted early markers retain the established 96% fallback")
        let latestCredits = MediaSegment(kind: .credits, startSeconds: 5_250, endSeconds: 5_350)
        precondition(UpNextTriggerPolicy.latestTrustworthyCredits(in: [credits, earlyCredits, latestCredits],
            duration: 5_400) == latestCredits, "Use the latest valid trustworthy credits segment")
        precondition(UpNextTriggerPolicy.latestTrustworthyCredits(in: [earlyCredits], duration: 5_400) == nil,
            "An early-only credits response has no trustworthy marker")
        precondition(UpNextTriggerPolicy.latestTrustworthyCredits(in: [], duration: 5_400) == nil,
            "Missing credits markers remain a fallback case")
        precondition(!UpNextTriggerPolicy.shouldTrigger(position: 5_200, duration: 5_400,
            runtimeMinutes: nil, credits: credits, markersLoaded: true, isMovie: true),
            "Movie marker waits for halfway through credits")
        precondition(UpNextTriggerPolicy.shouldTrigger(position: 5_275, duration: 5_400,
            runtimeMinutes: nil, credits: credits, markersLoaded: true, isMovie: true),
            "Movie credits trigger halfway through the validated marker")
        precondition(!UpNextTriggerPolicy.shouldTrigger(position: 5_100, duration: 5_400,
            runtimeMinutes: 90, credits: credits, markersLoaded: true), "Valid credits marker takes priority over fallback")
        precondition(!UpNextTriggerPolicy.shouldTrigger(position: 5_200, duration: 5_400,
            runtimeMinutes: 90, credits: credits, markersLoaded: false), "Wait for marker lookup before fallback")
        precondition(!UpNextTriggerPolicy.shouldTrigger(position: 5_100, duration: 5_400,
            runtimeMinutes: 90, credits: nil, markersLoaded: true), "Fallback stays near the end")
        precondition(UpNextTriggerPolicy.shouldTrigger(position: 5_200, duration: 5_400,
            runtimeMinutes: 90, credits: nil, markersLoaded: true), "Missing marker uses duration-relative fallback")
        precondition(!UpNextTransitionPolicy.mayAutoTransitionMovie(
            hasValidatedCreditsMarker: false, movieHasEnded: false),
            "No marker never interrupts a movie before EOF")
        precondition(UpNextTransitionPolicy.mayAutoTransitionMovie(
            hasValidatedCreditsMarker: true, movieHasEnded: false),
            "Validated credits allow a mid-credits handoff")
        precondition(UpNextTransitionPolicy.mayAutoTransitionMovie(
            hasValidatedCreditsMarker: false, movieHasEnded: true),
            "Without markers, natural EOF permits handoff")
        let badCredits = MediaSegment(kind: .credits, startSeconds: 5_500, endSeconds: 5_600)
        precondition(UpNextTriggerPolicy.shouldTrigger(position: 5_300, duration: 5_400,
            runtimeMinutes: 90, credits: badCredits, markersLoaded: true), "Invalid marker falls back safely")
        precondition(!UpNextTriggerPolicy.shouldTrigger(position: .nan, duration: 5_400,
            runtimeMinutes: 90, credits: nil, markersLoaded: true))
        precondition(UpNextTransitionPolicy.mayBegin(isTransitioning: false))
        precondition(!UpNextTransitionPolicy.mayBegin(isTransitioning: true), "All handoff paths share one transition guard")
        precondition(UpNextTransitionPolicy.mayPresent(itemID: "movie-1", dismissedItemIDs: [], hasCurrentSuggestion: false))
        precondition(!UpNextTransitionPolicy.mayPresent(itemID: "movie-1", dismissedItemIDs: ["movie-1"], hasCurrentSuggestion: false),
                     "Keep Watching dismisses the suggestion for this playback session")
        precondition(!UpNextTransitionPolicy.mayPresent(itemID: "movie-1", dismissedItemIDs: [], hasCurrentSuggestion: true),
                     "Repeated trigger evaluation cannot present a duplicate card/countdown")
        precondition(AutoplayPreferences.defaultCountdownSeconds == 15, "Next Up counts down from 15 seconds")
        precondition(AutoplayPreferences.recommendedMoviesKey != "autoplay.recommendedMovies",
                     "Movie autoplay is default-on even where an older opt-in value was stored")
        let outro = MediaSegment(kind: .credits, startSeconds: 2_520, endSeconds: 2_640)
        precondition(UpNextTriggerPolicy.shouldTrigger(position: 2_520, duration: 2_700, runtimeMinutes: 45,
                     credits: outro, markersLoaded: true), "TV Next Up appears at the start of the credits")
        precondition(!UpNextTriggerPolicy.shouldTrigger(position: 2_519, duration: 2_700, runtimeMinutes: 45,
                     credits: outro, markersLoaded: true))
        precondition(!UpNextTriggerPolicy.shouldTrigger(position: 2_570, duration: 2_700, runtimeMinutes: 45,
                     credits: outro, markersLoaded: true, isMovie: true))
        precondition(UpNextTriggerPolicy.shouldTrigger(position: 2_580, duration: 2_700, runtimeMinutes: 45,
                     credits: outro, markersLoaded: true, isMovie: true), "Movie Next Up appears halfway through credits")
        precondition(UpNextTriggerPolicy.triggerDescription(duration: 2_700, runtimeMinutes: 45, credits: outro,
                     isMovie: false) == "Credits marker at 42:00")
        precondition(UpNextTriggerPolicy.triggerDescription(duration: 2_700, runtimeMinutes: 45, credits: nil,
                     isMovie: false) == "No credits marker · fallback at 43:12",
                     "The markerless fallback is labelled as a fallback, not credits detection")
        precondition(UpNextTriggerPolicy.triggerDescription(duration: 300, runtimeMinutes: nil, credits: nil,
                     isMovie: false) == "No credits marker · at end of playback")
        print("Player control tests passed")
    }
}
