import Foundation
import Observation

enum PlayerGestureMath {
    static func seekTarget(from current: Double, by delta: Double, duration: Double) -> Double {
        guard current.isFinite, delta.isFinite, duration.isFinite, duration > 0 else { return 0 }
        return min(duration, max(0, current + delta))
    }

    static func volume(from starting: Double, translation: Double, height: Double) -> Double {
        guard starting.isFinite, translation.isFinite, height.isFinite, height > 0 else { return min(1, max(0, starting)) }
        return min(1, max(0, starting - translation / (height * 0.65)))
    }

    static func brightness(from starting: Double, translation: Double, height: Double) -> Double {
        volume(from: starting, translation: translation, height: height)
    }

    static func acceptsVolumeDrag(startX: Double, width: Double, height: Double,
                                  horizontal: Double, vertical: Double) -> Bool {
        width > height && startX >= width / 2 && abs(vertical) >= 12 && abs(vertical) > abs(horizontal) * 1.2
    }

    static func acceptsBrightnessDrag(startX: Double, width: Double, height: Double,
                                      horizontal: Double, vertical: Double) -> Bool {
        width > height && startX < width / 2 && abs(vertical) >= 12 && abs(vertical) > abs(horizontal) * 1.2
    }
}

enum SystemVolumeSwipePolicy {
    /// The hidden system-volume surface must stay live whenever the player is in landscape,
    /// independent of the controls' visibility. The brightness swipe works in the idle
    /// state too, so the volume swipe must not wait for the controls to appear: gating it on
    /// `isVisible` is what made the right-side gesture do nothing after mission 2.
    static func isAvailable(isLandscape: Bool, isLocked: Bool) -> Bool {
        isLandscape && !isLocked
    }

    /// A tall surface gives the invisible slider the same full-height reach as the
    /// brightness gesture. The floor keeps it usable on short landscape windows.
    static func surfaceLength(screenHeight: Double) -> Double {
        guard screenHeight.isFinite, screenHeight > 0 else { return 160 }
        return max(160, screenHeight - 24)
    }
}

struct BrightnessSession {
    private(set) var original: Double?

    mutating func begin(current: Double) {
        guard original == nil else { return }
        original = min(1, max(0, current))
    }

    mutating func end() -> Double? {
        defer { original = nil }
        return original
    }
}

enum PlayerTimeFormatter {
    static func formatElapsed(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        let s = total % 60
        let m = (total / 60) % 60
        let h = total / 3600
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        } else {
            return String(format: "%d:%02d", m, s)
        }
    }

    /// "elapsed / total" for the bottom-right readout. An unknown duration shows only the elapsed time.
    static func formatPosition(current: TimeInterval, duration: TimeInterval) -> String {
        guard duration.isFinite, duration > 0 else { return formatElapsed(current) }
        return "\(formatElapsed(min(max(0, current), duration))) / \(formatElapsed(duration))"
    }

    static func formatRemaining(current: TimeInterval, duration: TimeInterval) -> String {
        guard current.isFinite, duration.isFinite, duration > 0 else { return "-0:00" }
        let remaining = max(0, duration - current)
        return "-" + formatElapsed(remaining)
    }
}

enum PlayerMetadataFormatter {
    /// "S1 E3 • Episode title"; missing numbers are skipped.
    static func episodeLine(season: Int?, episode: Int?, title: String) -> String {
        let code = [season.map { "S\($0)" }, episode.map { "E\($0)" }].compactMap { $0 }.joined(separator: " ")
        if code.isEmpty { return title }
        return title.isEmpty ? code : "\(code) • \(title)"
    }
}

@MainActor @Observable
final class PlayerControlState {
    private(set) var isVisible = true
    private(set) var isPaused = false
    private(set) var isScrubbing = false
    private(set) var isVerticalDragging = false
    private(set) var isSettingsOpen = false
    private(set) var isLocked = false
    private(set) var timerGeneration = 0
    @ObservationIgnored private var hideTask: Task<Void, Never>?
    private let delay: Duration

    init(delay: Duration = .seconds(3)) { self.delay = delay }

    func activity() {
        guard !isLocked else { return }
        isVisible = true
        scheduleHide()
    }

    func toggle() {
        guard !isLocked else { return }
        if isSettingsOpen {
            setSettingsOpen(false)
            return
        }
        if isVisible && !isPaused && !isScrubbing && !isVerticalDragging {
            isVisible = false
            cancelTimer()
        } else {
            activity()
        }
    }

    func setPaused(_ paused: Bool) {
        isPaused = paused
        if paused { isVisible = true }
        scheduleHide()
    }

    func setScrubbing(_ scrubbing: Bool) {
        isScrubbing = scrubbing
        if scrubbing { isVisible = true }
        scheduleHide()
    }

    func setVerticalDragging(_ dragging: Bool) {
        isVerticalDragging = dragging
        if dragging { isVisible = true }
        scheduleHide()
    }

    func setSettingsOpen(_ open: Bool) {
        guard !isLocked else { return }
        isSettingsOpen = open
        if open {
            isVisible = true
            cancelTimer()
        } else {
            activity()
        }
    }

    func toggleLock() {
        isLocked.toggle()
        isSettingsOpen = false
        cancelTimer()
        isVisible = !isLocked
        if !isLocked { scheduleHide() }
    }

    func unlock() {
        guard isLocked else { return }
        isLocked = false
        activity()
    }

    func expireTimer(generation: Int) {
        guard generation == timerGeneration, !isPaused, !isScrubbing, !isVerticalDragging, !isSettingsOpen else { return }
        isVisible = false
        hideTask = nil
    }

    func cancelTimer() {
        hideTask?.cancel()
        hideTask = nil
        timerGeneration += 1
    }

    private func scheduleHide() {
        cancelTimer()
        guard !isPaused, !isScrubbing, !isVerticalDragging, !isSettingsOpen, isVisible else { return }
        let generation = timerGeneration
        hideTask = Task { [weak self, delay] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.expireTimer(generation: generation)
        }
    }
}
