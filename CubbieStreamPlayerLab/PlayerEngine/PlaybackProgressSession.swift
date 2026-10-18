import Foundation

enum PlaybackResumePolicy {
    static let ticksPerSecond: Double = 10_000_000

    static func seconds(ticks: Int64, runtimeMinutes: Int?, isPlayed: Bool) -> Double? {
        guard !isPlayed, ticks > 0 else { return nil }
        let seconds = Double(ticks) / ticksPerSecond
        guard seconds.isFinite, seconds <= 24 * 60 * 60 else { return nil }
        if let runtimeMinutes {
            guard runtimeMinutes > 0 else { return nil }
            let duration = Double(runtimeMinutes) * 60
            let nearEnd = duration > 60 ? min(duration * 0.95, duration - 60) : duration * 0.95
            guard seconds < duration, seconds < nearEnd else { return nil }
        }
        return seconds
    }

    static func ticks(seconds: Double) -> Int64? {
        guard seconds.isFinite, seconds >= 0, seconds <= 24 * 60 * 60 else { return nil }
        return Int64((seconds * ticksPerSecond).rounded())
    }
}

/// Serializes reports across item transitions on the same client session.
/// Network errors are isolated from playback and a delayed stop precedes the
/// next item's start.
@MainActor
final class PlaybackReportQueue {
    private var tail: Task<Void, Never>?

    func enqueue(_ event: PlaybackReportEvent, through transport: any PlaybackReportTransport) {
        let previous = tail
        tail = Task {
            await previous?.value
            try? await transport.send(event)
        }
    }

    func flush() async { await tail?.value }
}

@MainActor
final class PlaybackProgressSession {
    static let updateInterval: TimeInterval = 15

    private let transport: any PlaybackReportTransport
    private let queue: PlaybackReportQueue
    private var started = false
    private var finished = false
    private var lastTicks: Int64?
    private var lastReportAt: TimeInterval?
    private var lastPaused = false

    init(transport: any PlaybackReportTransport, queue: PlaybackReportQueue) {
        self.transport = transport
        self.queue = queue
    }

    func start(resumeSeconds: Double?, isPaused: Bool = false,
               now: TimeInterval = Date().timeIntervalSinceReferenceDate) {
        guard !started, !finished else { return }
        started = true
        lastTicks = resumeSeconds.flatMap(PlaybackResumePolicy.ticks(seconds:))
        lastPaused = isPaused
        lastReportAt = lastTicks == nil ? nil : now
        queue.enqueue(.start(positionTicks: lastTicks, isPaused: isPaused), through: transport)
    }

    func observe(positionSeconds: Double, isPaused: Bool, now: TimeInterval) {
        guard started, !finished else { return }
        if let ticks = PlaybackResumePolicy.ticks(seconds: positionSeconds), ticks > 0 {
            lastTicks = ticks
        }
        guard let ticks = lastTicks else { return }
        let pauseChanged = isPaused != lastPaused
        let intervalElapsed = lastReportAt.map { now - $0 >= Self.updateInterval } ?? true
        guard pauseChanged || (!isPaused && intervalElapsed) else { return }
        lastPaused = isPaused
        lastReportAt = now
        queue.enqueue(.progress(positionTicks: ticks, isPaused: isPaused), through: transport)
    }

    func seek(to seconds: Double, now: TimeInterval = Date().timeIntervalSinceReferenceDate) {
        guard started, !finished, let ticks = PlaybackResumePolicy.ticks(seconds: seconds) else { return }
        lastTicks = ticks
        lastReportAt = now
        queue.enqueue(.progress(positionTicks: ticks, isPaused: lastPaused), through: transport)
    }

    func checkpoint(positionSeconds: Double, isPaused: Bool,
                    now: TimeInterval = Date().timeIntervalSinceReferenceDate) {
        guard started, !finished else { return }
        if let ticks = PlaybackResumePolicy.ticks(seconds: positionSeconds), ticks > 0 {
            lastTicks = ticks
        }
        guard let lastTicks else { return }
        lastPaused = isPaused
        lastReportAt = now
        queue.enqueue(.progress(positionTicks: lastTicks, isPaused: isPaused), through: transport)
    }

    func stop(positionSeconds: Double, completed: Bool = false, durationSeconds: Double = 0) {
        guard started, !finished else { return }
        finished = true
        if completed, let end = PlaybackResumePolicy.ticks(seconds: durationSeconds), end > 0 {
            lastTicks = end
        } else if let ticks = PlaybackResumePolicy.ticks(seconds: positionSeconds), ticks > 0 {
            lastTicks = ticks
        }
        queue.enqueue(.stop(positionTicks: lastTicks), through: transport)
    }
}
