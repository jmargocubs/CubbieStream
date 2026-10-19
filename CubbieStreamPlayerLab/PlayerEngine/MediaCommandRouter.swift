import Foundation

/// A transport request from AirPods, the lock screen, or Control Center.
enum MediaCommand: Equatable {
    case play
    case pause
    case togglePlayPause
    case skip(seconds: Double)
    case seek(to: Double)
}

enum MediaCommandResult: Equatable {
    case success
    /// No live session owns the command, so the system may route it elsewhere.
    case noActiveSession
    case unsupported
}

/// The playback session as the remote commands see it. Engine-agnostic by design.
@MainActor
protocol MediaCommandTarget: AnyObject {
    var acceptsRemoteCommands: Bool { get }
    var supportsRemoteSeeking: Bool { get }
    func play()
    func pause()
    func togglePlayPause()
    func skip(by seconds: TimeInterval) async
    func seek(to seconds: TimeInterval) async
}

/// Routes remote commands to the one current session. It holds the target weakly
/// and detaches by identity, so a stale session can never be commanded after the
/// coordinator has moved on.
@MainActor
final class MediaCommandRouter {
    private weak var target: (any MediaCommandTarget)?
    /// Fires when a session becomes commandable or stops being so, so the system
    /// registration can enable or disable its commands.
    var onAvailabilityChanged: ((_ active: Bool, _ seekable: Bool) -> Void)?

    var isActive: Bool { target?.acceptsRemoteCommands == true }

    func attach(_ newTarget: any MediaCommandTarget) {
        target = newTarget
        notify()
    }

    /// Detaches only if `candidate` is still the current target.
    func detach(_ candidate: (any MediaCommandTarget)?) {
        guard let candidate, let target, target === candidate else { return }
        self.target = nil
        notify()
    }

    func refreshAvailability() { notify() }

    func handle(_ command: MediaCommand) -> MediaCommandResult {
        guard let target, target.acceptsRemoteCommands else { return .noActiveSession }
        switch command {
        case .play: target.play()
        case .pause: target.pause()
        case .togglePlayPause: target.togglePlayPause()
        case .skip(let seconds):
            guard target.supportsRemoteSeeking, seconds.isFinite else { return .unsupported }
            Task { [weak target] in await target?.skip(by: seconds) }
        case .seek(let seconds):
            guard target.supportsRemoteSeeking, seconds.isFinite, seconds >= 0 else { return .unsupported }
            Task { [weak target] in await target?.seek(to: seconds) }
        }
        return .success
    }

    private func notify() {
        onAvailabilityChanged?(isActive, isActive && target?.supportsRemoteSeeking == true)
    }
}
