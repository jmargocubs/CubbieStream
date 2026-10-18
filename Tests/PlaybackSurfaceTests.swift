import CoreGraphics
import Foundation

@main
struct PlaybackSurfaceTests {
    static func main() {
        var state = PlaybackSessionState()
        precondition(VideoSurfacePolicy.mount(for: state.presentation) == .none)

        precondition(state.begin(mediaID: "channel-a", presentation: .inline))
        let firstGeneration = state.generation
        precondition(VideoSurfacePolicy.mounts(.inline, presentation: state.presentation))
        precondition(!VideoSurfacePolicy.mounts(.fullscreen, presentation: state.presentation))
        precondition(!VideoSurfacePolicy.mounts(.mini, presentation: state.presentation))

        state.expand()
        precondition(VideoSurfacePolicy.mount(for: state.presentation) == .fullscreen)
        precondition(!VideoSurfacePolicy.mounts(.inline, presentation: state.presentation))
        precondition(state.generation == firstGeneration, "Presentation changes keep the same session")

        state.minimize()
        precondition(VideoSurfacePolicy.mount(for: state.presentation) == .mini)
        state.expand()
        precondition(state.presentation == .fullscreen && state.generation == firstGeneration,
                     "Expanding the mini player restores fullscreen without restarting playback")
        state.dismissFullscreen()
        precondition(state.presentation == .mini && state.generation == firstGeneration,
                     "Dismissing fullscreen returns to the same mini session")
        state.expand()
        state.enterPictureInPicture()
        precondition(VideoSurfacePolicy.mount(for: state.presentation) == .pictureInPictureHost)
        precondition(!VideoSurfacePolicy.mounts(.fullscreen, presentation: state.presentation))
        precondition(!VideoSurfacePolicy.mounts(.mini, presentation: state.presentation))
        precondition(state.mediaID == "channel-a" && state.generation == firstGeneration)

        state.leavePictureInPicture()
        precondition(VideoSurfacePolicy.mount(for: state.presentation) == .mini)
        precondition(state.begin(mediaID: "channel-b", presentation: .inline))
        precondition(!state.accepts(generation: firstGeneration), "A channel switch invalidates the previous load")
        precondition(state.accepts(generation: state.generation))
        precondition(state.mediaID == "channel-b")
        state.close()
        precondition(!state.accepts(generation: state.generation))

        let screen = CGSize(width: 430, height: 932)
        let resting = MiniPlayerLayout.frame(container: screen, bottomSafeArea: 34)
        precondition(resting.width == MiniPlayerLayout.width)
        precondition(abs(resting.width / resting.height - 16.0 / 9.0) < 0.05)
        precondition(resting.maxX <= screen.width)
        precondition(resting.minX >= MiniPlayerLayout.margin)
        let tabBarTop = screen.height - 34 - MiniPlayerLayout.tabBarHeight
        precondition(resting.maxY <= tabBarTop, "Mini player must sit above the tab bar")
        let lifted = MiniPlayerLayout.frame(container: screen, bottomSafeArea: 336)
        precondition(lifted.maxY <= screen.height - 336, "Mini player must sit above the keyboard")
        precondition(lifted.minY >= MiniPlayerLayout.margin)

        let moved = MiniPlayerLayout.frame(container: screen, topSafeArea: 59,
                                           bottomSafeArea: 34, leadingSafeArea: 0,
                                           trailingSafeArea: 0,
                                           center: CGPoint(x: 214, y: 350))
        precondition(moved.midX == 214 && moved.midY == 350)
        let clamped = MiniPlayerLayout.frame(container: screen, topSafeArea: 59,
                                             bottomSafeArea: 34, leadingSafeArea: 0,
                                             trailingSafeArea: 0,
                                             center: CGPoint(x: -100, y: 9999))
        precondition(clamped.minX >= MiniPlayerLayout.margin)
        precondition(clamped.minY >= 59 + MiniPlayerLayout.margin)
        precondition(clamped.maxY <= screen.height - 34 - MiniPlayerLayout.tabBarHeight - MiniPlayerLayout.margin)
        precondition(!MiniPlayerInteraction.isDrag(translation: CGSize(width: 7, height: 7)))
        precondition(MiniPlayerInteraction.isDrag(translation: CGSize(width: 8, height: 0)),
                     "The video drag starts at the deliberate movement threshold")
        precondition(MiniPlayerInteraction.isDrag(translation: CGSize(width: 0, height: 9)))
        let landscape = CGSize(width: 932, height: 430)
        let landscapeResting = MiniPlayerLayout.frame(container: landscape, topSafeArea: 0,
                                                      bottomSafeArea: 21, leadingSafeArea: 59,
                                                      trailingSafeArea: 59, center: nil)
        let landscapeDrag = MiniPlayerLayout.clampedCenter(
            CGPoint(x: landscapeResting.midX - 2_000, y: landscapeResting.midY + 2_000),
            container: landscape, topSafeArea: 0, bottomSafeArea: 21,
            leadingSafeArea: 59, trailingSafeArea: 59)
        let landscapeMoved = MiniPlayerLayout.frame(container: landscape, topSafeArea: 0,
                                                    bottomSafeArea: 21, leadingSafeArea: 59,
                                                    trailingSafeArea: 59, center: landscapeDrag)
        precondition(landscapeMoved.minX >= 59 + MiniPlayerLayout.margin)
        precondition(landscapeMoved.maxY <= landscape.height - 21 - MiniPlayerLayout.tabBarHeight - MiniPlayerLayout.margin)

        precondition(PlaybackLoadingPolicy.showSpinner(
            isBuffering: true, elapsed: 1, currentTime: 0, audioOnlyBackend: false))
        precondition(!PlaybackLoadingPolicy.showSpinner(
            isBuffering: false, elapsed: 0, currentTime: 20, audioOnlyBackend: false))
        precondition(!PlaybackLoadingPolicy.showSpinner(
            isBuffering: true, elapsed: 8, currentTime: 4, audioOnlyBackend: false),
                     "A spinner must not remain after playback time is advancing")
        precondition(PlaybackLoadingPolicy.showVideoRecovery(currentTime: 2, audioOnlyBackend: true))
        precondition(!PlaybackLoadingPolicy.showVideoRecovery(currentTime: 2, audioOnlyBackend: false))
        precondition(!PlaybackLoadingPolicy.showSpinner(
            isBuffering: true, elapsed: 1, currentTime: 2, audioOnlyBackend: true))

        // The cinematic loading surface: a branded splash only while the engine is
        // still loading its first frame, a compact indicator only while rebuffering.
        precondition(PlaybackLoadingPolicy.presentation(
            engineState: .loading, isBuffering: false, elapsed: 0, currentTime: 0, audioOnlyBackend: false) == .splash)
        precondition(PlaybackLoadingPolicy.presentation(
            engineState: .idle, isBuffering: false, elapsed: 0, currentTime: 0, audioOnlyBackend: false) == .splash,
                     "The splash shows from the instant a screen is requested")
        precondition(PlaybackLoadingPolicy.presentation(
            engineState: .playing, isBuffering: true, elapsed: 1, currentTime: 12, audioOnlyBackend: false) == .compact)
        precondition(PlaybackLoadingPolicy.presentation(
            engineState: .playing, isBuffering: false, elapsed: 0, currentTime: 12, audioOnlyBackend: false) == .none)
        precondition(PlaybackLoadingPolicy.presentation(
            engineState: .paused, isBuffering: true, elapsed: 1, currentTime: 0, audioOnlyBackend: false) == .compact)
        precondition(PlaybackLoadingPolicy.presentation(
            engineState: .playing, isBuffering: true, elapsed: 9, currentTime: 30, audioOnlyBackend: false) == .none,
                     "A stalled rebuffer must not re-flash the splash or keep the compact indicator")
        precondition(PlaybackLoadingPolicy.presentation(
            engineState: .loading, isBuffering: true, elapsed: 9, currentTime: 0, audioOnlyBackend: false) == .splash,
                     "The initial splash persists while the first frame is still loading")
        precondition(PlaybackLoadingPolicy.presentation(
            engineState: .failed("x"), isBuffering: false, elapsed: 0, currentTime: 0, audioOnlyBackend: false) == .none)
        precondition(PlaybackLoadingPolicy.presentation(
            engineState: .playing, isBuffering: true, elapsed: 1, currentTime: 5, audioOnlyBackend: true) == .none,
                     "Video recovery owns the surface when only audio plays")

        // Aether maps seeking and rebuffering to `.loading`. After the first frame
        // that must never bring back the poster splash.
        precondition(PlaybackLoadingPolicy.presentation(
            engineState: .loading, isBuffering: true, elapsed: 0.2, currentTime: 600, audioOnlyBackend: false,
            hasPlayed: true) == .compact, "A seek shows the compact indicator, not the poster splash")
        precondition(PlaybackLoadingPolicy.presentation(
            engineState: .loading, isBuffering: true, elapsed: 9, currentTime: 600, audioOnlyBackend: false,
            hasPlayed: true) == .none, "A long stall after playback started keeps the video uncovered")
        precondition(PlaybackLoadingPolicy.presentation(
            engineState: .loading, isBuffering: true, elapsed: 0, currentTime: 0, audioOnlyBackend: false,
            hasPlayed: false) == .splash, "A new session still gets the splash until its first frame")

        // The initial loader hints at a slow start well before the stalled-video cutoff
        // and never before a normal start could finish.
        precondition(PlaybackLoadingPolicy.slowStartThreshold >= 8)
        precondition(PlaybackLoadingPolicy.slowStartThreshold <= 20)
        // A failed stream drops the loader so the error surface is visible, not black.
        precondition(PlaybackLoadingPolicy.presentation(
            engineState: .failed("x"), isBuffering: true, elapsed: 3, currentTime: 0, audioOnlyBackend: false,
            hasPlayed: false) == .none)

        // The cinematic splash belongs to a session's first frame only.
        precondition(PlaybackLoadingPolicy.presentation(
            engineState: .idle, isBuffering: true, elapsed: 0.1, currentTime: 300, audioOnlyBackend: false,
            hasPlayed: true) != .splash, "No splash for any loading phase after the first frame")
        precondition(PlaybackLoadingPolicy.presentation(
            engineState: .loading, isBuffering: true, elapsed: 0.1, currentTime: 300, audioOnlyBackend: false,
            hasPlayed: true) != .splash)

        // Backdrop and logo reveal together, never backdrop alone.
        precondition(!PlaybackLoadingPolicy.isSplashComposed(
            hasBackdropRequest: true, backdropSettled: true, hasLogoRequest: true, logoSettled: false, deadlinePassed: false),
                     "Backdrop waits for the logo")
        precondition(PlaybackLoadingPolicy.isSplashComposed(
            hasBackdropRequest: true, backdropSettled: true, hasLogoRequest: true, logoSettled: true, deadlinePassed: false))
        precondition(PlaybackLoadingPolicy.isSplashComposed(
            hasBackdropRequest: true, backdropSettled: true, hasLogoRequest: false, logoSettled: false, deadlinePassed: false),
                     "No logo request means nothing to wait for")
        precondition(PlaybackLoadingPolicy.isSplashComposed(
            hasBackdropRequest: false, backdropSettled: false, hasLogoRequest: false, logoSettled: false, deadlinePassed: false),
                     "No artwork requests is composed (the black fallback)")
        precondition(PlaybackLoadingPolicy.isSplashComposed(
            hasBackdropRequest: true, backdropSettled: false, hasLogoRequest: true, logoSettled: false, deadlinePassed: true),
                     "The deadline reveals whatever is ready so artwork never gates the loader")

        print("Playback surface tests passed")
    }
}
