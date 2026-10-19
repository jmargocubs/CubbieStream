import Foundation
import MediaPlayer
import UIKit

/// Registers Kyro's transport commands with the system once and keeps Now Playing
/// current. Commands are enabled only while a session can accept them, so media
/// keys go back to other apps when Kyro has nothing playing.
@MainActor
final class SystemMediaControls {
    private static let skipInterval: Double = 15

    private let router: MediaCommandRouter
    private let center = MPRemoteCommandCenter.shared()
    private var registrations: [(command: MPRemoteCommand, token: Any)] = []
    private var lastPublished: (snapshot: NowPlayingSnapshot, at: TimeInterval)?

    init(router: MediaCommandRouter) {
        self.router = router
        register()
        apply(active: false, seekable: false)
        router.onAvailabilityChanged = { [weak self] active, seekable in
            self?.apply(active: active, seekable: seekable)
        }
    }

    /// Removes every handler this object added. The coordinator lives for the app's lifetime;
    /// this exists so a replacement can never leave duplicate handlers behind.
    func invalidate() {
        for registration in registrations { registration.command.removeTarget(registration.token) }
        registrations = []
        router.onAvailabilityChanged = nil
        clear()
    }

    func publish(_ snapshot: NowPlayingSnapshot) {
        let now = ProcessInfo.processInfo.systemUptime
        guard NowPlayingInfoBuilder.needsPublish(previous: lastPublished, next: snapshot, now: now) else { return }
        lastPublished = (snapshot, now)
        let infoCenter = MPNowPlayingInfoCenter.default()
        infoCenter.nowPlayingInfo = NowPlayingInfoBuilder.dictionary(snapshot)
        infoCenter.playbackState = snapshot.rate > 0 ? .playing : .paused
    }

    func clear() {
        lastPublished = nil
        let infoCenter = MPNowPlayingInfoCenter.default()
        infoCenter.nowPlayingInfo = nil
        infoCenter.playbackState = .stopped
    }

    private func register() {
        add(center.playCommand) { .play }
        add(center.pauseCommand) { .pause }
        add(center.togglePlayPauseCommand) { .togglePlayPause }
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: Self.skipInterval)]
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: Self.skipInterval)]
        add(center.skipForwardCommand) { event in
            let seconds = (event as? MPSkipIntervalCommandEvent)?.interval ?? Self.skipInterval
            return .skip(seconds: seconds)
        }
        add(center.skipBackwardCommand) { event in
            let seconds = (event as? MPSkipIntervalCommandEvent)?.interval ?? Self.skipInterval
            return .skip(seconds: -seconds)
        }
        add(center.changePlaybackPositionCommand) { event in
            guard let position = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return nil }
            return .seek(to: position)
        }
    }

    private func add(_ command: MPRemoteCommand, _ make: @escaping (MPRemoteCommandEvent) -> MediaCommand?) {
        let router = router
        let token = command.addTarget { event in
            Self.onMain {
                guard let mapped = make(event) else { return .commandFailed }
                switch router.handle(mapped) {
                case .success: return .success
                case .noActiveSession: return .noActionableNowPlayingItem
                case .unsupported: return .commandFailed
                }
            }
        }
        registrations.append((command, token))
    }

    private func add(_ command: MPRemoteCommand, _ make: @escaping () -> MediaCommand) {
        add(command) { _ in make() }
    }

    private func apply(active: Bool, seekable: Bool) {
        center.playCommand.isEnabled = active
        center.pauseCommand.isEnabled = active
        center.togglePlayPauseCommand.isEnabled = active
        center.skipForwardCommand.isEnabled = seekable
        center.skipBackwardCommand.isEnabled = seekable
        center.changePlaybackPositionCommand.isEnabled = seekable
        // Next/previous track and rating commands stay disabled; Kyro does not handle them here.
        center.nextTrackCommand.isEnabled = false
        center.previousTrackCommand.isEnabled = false
    }

    /// The system may call handlers off the main thread.
    private nonisolated static func onMain(_ work: @MainActor () -> MPRemoteCommandHandlerStatus) -> MPRemoteCommandHandlerStatus {
        if Thread.isMainThread { return MainActor.assumeIsolated(work) }
        return DispatchQueue.main.sync { MainActor.assumeIsolated(work) }
    }
}
