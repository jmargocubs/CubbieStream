import Foundation

@main
struct PlaybackSessionTests {
    static func main() {
        var state = PlaybackSessionState()
        precondition(state.presentation == .inactive)
        precondition(state.begin(mediaID: "movie-1"))
        let firstGeneration = state.generation
        precondition(state.presentation == .fullscreen)
        precondition(AutomaticPiPEligibility.shouldArm(
            presentation: state.presentation, hasSession: true, hasVideoSource: true))
        precondition(!AutomaticPiPEligibility.shouldArm(
            presentation: state.presentation, hasSession: true, hasVideoSource: false))
        state.minimize()
        precondition(state.presentation == .mini)
        precondition(!AutomaticPiPEligibility.shouldArm(
            presentation: state.presentation, hasSession: true, hasVideoSource: true))
        precondition(!state.begin(mediaID: "movie-1"), "Same media must not request a new stream")
        precondition(state.generation == firstGeneration)
        state.minimize()
        state.expand()
        precondition(state.presentation == .fullscreen && state.mediaID == "movie-1")
        state.minimize()
        // Tab navigation does not mutate the app-level session.
        precondition(state.presentation == .mini && state.generation == firstGeneration)
        state.returnInline()
        state.expand()
        state.dismissFullscreen()
        precondition(state.presentation == .inline, "Fullscreen dismissal restores the detail surface")
        state.expand()
        state.minimize()
        state.enterPictureInPicture()
        precondition(state.presentation == .pictureInPicture)
        state.restoreInlineIfMinimized()
        precondition(state.presentation == .pictureInPicture, "Detail refresh must not steal PiP")
        precondition(!AutomaticPiPEligibility.shouldArm(
            presentation: state.presentation, hasSession: true, hasVideoSource: true))
        // Backgrounding must not change the single session or its media identity.
        precondition(state.generation == firstGeneration && state.mediaID == "movie-1")
        state.leavePictureInPicture()
        precondition(state.presentation == .mini)
        state.restoreInlineIfMinimized()
        precondition(state.presentation == .inline, "PiP stop restores the in-app mini-player path")
        state.close()
        precondition(state.presentation == .inactive && state.mediaID == nil)
        precondition(state.begin(mediaID: "movie-1"))
        precondition(state.begin(mediaID: "movie-2"), "Different media replaces the session")
        precondition(state.mediaID == "movie-2")
        // Closing from every presentation is idempotent and leaves nothing mounted.
        for start: PlaybackPresentation in [.fullscreen, .mini, .inline, .pictureInPicture] {
            var closing = PlaybackSessionState()
            _ = closing.begin(mediaID: "m", presentation: start == .pictureInPicture ? .fullscreen : start)
            if start == .pictureInPicture { closing.enterPictureInPicture() }
            closing.close()
            precondition(closing.presentation == .inactive && closing.mediaID == nil)
            closing.close()
            precondition(closing.presentation == .inactive && closing.mediaID == nil, "A second close changes nothing")
            for mount in [VideoSurfaceMount.inline, .fullscreen, .mini, .pictureInPictureHost] {
                precondition(!VideoSurfacePolicy.mounts(mount, presentation: closing.presentation),
                             "No surface stays mounted after close")
            }
        }

        // Fullscreen asks for landscape on entry from anywhere and restores
        // browsing on exit; other changes leave the orientation alone.
        for from: PlaybackPresentation in [.inactive, .inline, .mini, .pictureInPicture] {
            precondition(PlayerOrientationPolicy.request(from: from, to: .fullscreen) == .landscape,
                         "Entering fullscreen requests landscape (including PiP and mini-player restore)")
        }
        for to: PlaybackPresentation in [.inactive, .inline, .mini, .pictureInPicture] {
            precondition(PlayerOrientationPolicy.request(from: .fullscreen, to: to) == .restoreBrowsing,
                         "Leaving fullscreen restores browsing orientation")
        }
        precondition(PlayerOrientationPolicy.request(from: .fullscreen, to: .fullscreen) == .none)
        precondition(PlayerOrientationPolicy.request(from: .mini, to: .inline) == .none)
        precondition(PlayerOrientationPolicy.request(from: .inactive, to: .mini) == .none)

        // Fullscreen enters and leaves without the sheet slide; other changes keep their animation.
        for other: PlaybackPresentation in [.inactive, .inline, .mini, .pictureInPicture] {
            precondition(!PresentationAnimationPolicy.animates(from: other, to: .fullscreen))
            precondition(!PresentationAnimationPolicy.animates(from: .fullscreen, to: other))
        }
        precondition(PresentationAnimationPolicy.animates(from: .mini, to: .inline))
        precondition(PresentationAnimationPolicy.animates(from: .inactive, to: .mini))
        precondition(PresentationAnimationPolicy.animates(from: .mini, to: .pictureInPicture))

        // A native PiP window that stops without a restore closes the session;
        // it never falls back to the mini-player.
        precondition(PictureInPictureStopPolicy.closesSession(presentation: .pictureInPicture))
        for other: PlaybackPresentation in [.fullscreen, .mini, .inline, .inactive] {
            precondition(!PictureInPictureStopPolicy.closesSession(presentation: other),
                         "A late stop callback must not close a session that is already elsewhere")
        }

        print("Playback session tests passed")
    }
}
