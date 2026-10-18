import Foundation

enum PlaybackPresentation: Equatable {
    case inactive
    case inline
    case fullscreen
    case mini
    case pictureInPicture
}

enum AutomaticPiPEligibility {
    // AVKit decides whether currently playing content actually enters PiP.
    // This only marks a supported, fullscreen video as the primary focus.
    static func shouldArm(presentation: PlaybackPresentation, hasSession: Bool,
                          hasVideoSource: Bool) -> Bool {
        presentation == .fullscreen && hasSession && hasVideoSource
    }
}

/// What a presentation change asks of the interface orientation. Fullscreen
/// video is landscape; leaving it returns to the app's normal browsing policy.
enum PlayerOrientationPolicy {
    enum Request: Equatable {
        case none
        case landscape
        case restoreBrowsing
    }

    static func request(from old: PlaybackPresentation, to new: PlaybackPresentation) -> Request {
        if new == .fullscreen && old != .fullscreen { return .landscape }
        if old == .fullscreen && new != .fullscreen { return .restoreBrowsing }
        return .none
    }
}

/// Fullscreen is a rotation, not a sheet. Sliding the cover in or out while the
/// scene rotates shows a portrait sheet turning, and on exit an empty black
/// player (its video surface unmounts in the same change). Those changes
/// switch the slide off and let the rotation carry the motion.
enum PresentationAnimationPolicy {
    static func animates(from old: PlaybackPresentation, to new: PlaybackPresentation) -> Bool {
        old != .fullscreen && new != .fullscreen
    }
}

enum PictureInPictureStopPolicy {
    /// A native PiP window that stops without a restore request was closed by the
    /// user (its X) or by the system. Neither should leave a second player
    /// behind, so the session closes. A restore never reaches this path.
    static func closesSession(presentation: PlaybackPresentation) -> Bool {
        presentation == .pictureInPicture
    }
}

struct PlaybackSessionState {
    private(set) var presentation: PlaybackPresentation = .inactive
    private(set) var mediaID: String?
    private(set) var generation = 0
    private var fullscreenReturnPresentation: PlaybackPresentation = .mini

    // Returns true only when a fresh stream is needed.
    mutating func begin(mediaID: String, presentation requestedPresentation: PlaybackPresentation = .fullscreen) -> Bool {
        guard self.mediaID != mediaID || presentation == .inactive else {
            presentation = requestedPresentation
            return false
        }
        generation += 1
        self.mediaID = mediaID
        presentation = requestedPresentation
        return true
    }

    mutating func minimize() {
        guard presentation == .fullscreen || presentation == .inline else { return }
        presentation = .mini
    }

    mutating func expand() {
        guard presentation == .mini || presentation == .pictureInPicture || presentation == .inline else { return }
        if presentation == .inline || presentation == .mini {
            fullscreenReturnPresentation = presentation
        }
        presentation = .fullscreen
    }

    mutating func dismissFullscreen() {
        guard presentation == .fullscreen else { return }
        presentation = fullscreenReturnPresentation == .inline ? .inline : .mini
    }

    mutating func returnInline() {
        guard presentation == .fullscreen || presentation == .mini else { return }
        presentation = .inline
    }

    // Reappearing detail views may ask for the same channel again. Do not
    // steal an active fullscreen or PiP presentation during that refresh.
    mutating func restoreInlineIfMinimized() {
        guard presentation == .mini else { return }
        presentation = .inline
    }

    mutating func enterPictureInPicture() {
        guard presentation == .fullscreen || presentation == .mini else { return }
        presentation = .pictureInPicture
    }

    mutating func leavePictureInPicture() {
        guard presentation == .pictureInPicture else { return }
        presentation = .mini
    }

    mutating func close() {
        generation += 1
        mediaID = nil
        presentation = .inactive
    }

    func accepts(generation: Int) -> Bool {
        generation == self.generation && presentation != .inactive
    }
}
