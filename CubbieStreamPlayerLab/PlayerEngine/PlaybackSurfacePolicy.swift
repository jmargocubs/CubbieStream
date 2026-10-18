import CoreGraphics
import Foundation

enum VideoSurfaceMount: Equatable {
    case none
    case inline
    case fullscreen
    case mini
    case pictureInPictureHost
}

enum VideoSurfacePolicy {
    /// Exactly one presentation owns the Aether surface. A second mounted
    /// surface rebinds the same engine and can leave audio playing with no view.
    static func mount(for presentation: PlaybackPresentation) -> VideoSurfaceMount {
        switch presentation {
        case .inactive: .none
        case .inline: .inline
        case .fullscreen: .fullscreen
        case .mini: .mini
        case .pictureInPicture: .pictureInPictureHost
        }
    }

    static func mounts(_ candidate: VideoSurfaceMount, presentation: PlaybackPresentation) -> Bool {
        mount(for: presentation) == candidate
    }
}

enum PlaybackLoadingPolicy {
    static let stalledVideoThreshold: TimeInterval = 8
    /// Longest the splash waits to show its backdrop and logo together.
    static let artworkComposeDeadline: TimeInterval = 2.5

    /// True when the splash can reveal its artwork as one composed picture:
    /// every requested image has finished (or failed), or the deadline passed.
    static func isSplashComposed(hasBackdropRequest: Bool, backdropSettled: Bool,
                                 hasLogoRequest: Bool, logoSettled: Bool,
                                 deadlinePassed: Bool) -> Bool {
        if deadlinePassed { return true }
        return (!hasBackdropRequest || backdropSettled) && (!hasLogoRequest || logoSettled)
    }

    /// A first frame that has not arrived after this long adds a "Still loading" hint.
    static let slowStartThreshold: TimeInterval = 12

    /// How the cinematic loading surface presents itself while playback prepares.
    /// `splash` is the branded full-cover overlay shown from the moment a screen is
    /// requested until the engine leaves its initial load; `compact` is the small
    /// mid-playback rebuffer indicator that must not re-flash the full splash.
    enum LoadingPresentation: Equatable {
        case none
        case splash
        case compact
    }

    /// Aether reports seeks and rebuffers as `.loading`. After the first frame
    /// (`hasPlayed`), those show only the compact indicator over the live video.
    static func presentation(engineState: PlayerEngineState, isBuffering: Bool, elapsed: TimeInterval,
                             currentTime: TimeInterval, audioOnlyBackend: Bool,
                             hasPlayed: Bool = false) -> LoadingPresentation {
        if showVideoRecovery(currentTime: currentTime, audioOnlyBackend: audioOnlyBackend) { return .none }
        switch engineState {
        case .idle, .loading:
            if hasPlayed {
                return showSpinner(isBuffering: true, elapsed: elapsed, currentTime: currentTime,
                                   audioOnlyBackend: audioOnlyBackend) ? .compact : .none
            }
            return .splash
        case .failed, .stopped:
            return .none
        case .ready, .playing, .paused:
            return showSpinner(isBuffering: isBuffering, elapsed: elapsed,
                               currentTime: currentTime, audioOnlyBackend: audioOnlyBackend) ? .compact : .none
        }
    }

    static func showSpinner(isBuffering: Bool, elapsed: TimeInterval, currentTime: TimeInterval,
                            audioOnlyBackend: Bool) -> Bool {
        if showVideoRecovery(currentTime: currentTime, audioOnlyBackend: audioOnlyBackend) { return false }
        if isBuffering && elapsed >= stalledVideoThreshold && currentTime > 1 { return false }
        return isBuffering
    }

    static func showVideoRecovery(currentTime: TimeInterval, audioOnlyBackend: Bool) -> Bool {
        audioOnlyBackend && currentTime > 0.5
    }
}

struct MiniPlayerLayout {
    static let width: CGFloat = 176
    static let tabBarHeight: CGFloat = 49
    static let margin: CGFloat = 12

    static var height: CGFloat { (width * 9 / 16).rounded(.down) }

    /// `bottomSafeArea` is the window inset: the home indicator, or the keyboard
    /// when it is larger. The tab bar is added only while that inset is the home indicator.
    static func bottomClearance(bottomSafeArea: CGFloat) -> CGFloat {
        let tabBar = bottomSafeArea < 120 ? tabBarHeight : 0
        return bottomSafeArea + tabBar + margin
    }

    static func frame(container: CGSize, bottomSafeArea: CGFloat) -> CGRect {
        frame(container: container, topSafeArea: margin, bottomSafeArea: bottomSafeArea,
              leadingSafeArea: 0, trailingSafeArea: 0, center: nil)
    }

    static func frame(container: CGSize, topSafeArea: CGFloat, bottomSafeArea: CGFloat,
                      leadingSafeArea: CGFloat, trailingSafeArea: CGFloat,
                      center: CGPoint?) -> CGRect {
        let minX = leadingSafeArea + margin
        let maxX = max(minX, container.width - trailingSafeArea - margin - width)
        let tabBar = bottomSafeArea < 120 ? tabBarHeight : 0
        let minY = topSafeArea + margin
        let maxY = max(minY, container.height - bottomSafeArea - tabBar - margin - height)
        let defaultOrigin = CGPoint(x: maxX, y: maxY)
        let origin = center.map {
            CGPoint(x: min(max(minX, $0.x - width / 2), maxX),
                    y: min(max(minY, $0.y - height / 2), maxY))
        } ?? defaultOrigin
        return CGRect(origin: origin, size: CGSize(width: width, height: height))
    }

    static func clampedCenter(_ center: CGPoint, container: CGSize, topSafeArea: CGFloat,
                              bottomSafeArea: CGFloat, leadingSafeArea: CGFloat,
                              trailingSafeArea: CGFloat) -> CGPoint {
        let rect = frame(container: container, topSafeArea: topSafeArea,
                          bottomSafeArea: bottomSafeArea, leadingSafeArea: leadingSafeArea,
                          trailingSafeArea: trailingSafeArea, center: center)
        return CGPoint(x: rect.midX, y: rect.midY)
    }
}

enum MiniPlayerInteraction {
    static let dragThreshold: CGFloat = 8

    static func isDrag(translation: CGSize) -> Bool {
        max(abs(translation.width), abs(translation.height)) >= dragThreshold
    }
}
