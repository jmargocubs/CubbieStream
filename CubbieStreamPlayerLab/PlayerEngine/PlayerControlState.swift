import Foundation

/// Autoplay preferences shared by Settings and the player. The movie and countdown keys moved to
/// new names when movie autoplay became default-on and the countdown became 15 seconds, so a value
/// stored under an older opt-in build does not silently keep the old behavior.
enum AutoplayPreferences {
    static let nextEpisodeKey = "autoplay.nextEpisode"
    static let recommendedMoviesKey = "autoplay.recommendedMovies.v2"
    static let countdownSecondsKey = "autoplay.countdownSeconds.v2"
    static let defaultCountdownSeconds = 15
}

enum UpNextTriggerPolicy {
    /// A marker is trustworthy for autoplay only when it begins in the final 40% of the
    /// playback clock. When providers send multiple credits entries, use the latest valid one.
    static func latestTrustworthyCredits(in segments: [MediaSegment], duration: Double) -> MediaSegment? {
        guard duration.isFinite, duration > 0 else { return nil }
        return segments.compactMap { segment -> MediaSegment? in
            guard segment.kind == .credits,
                  let valid = segment.validated(duration: duration),
                  valid.startSeconds / duration >= minimumCreditsFraction else { return nil }
            return valid
        }.max {
            if $0.startSeconds != $1.startSeconds { return $0.startSeconds < $1.startSeconds }
            return $0.endSeconds < $1.endSeconds
        }
    }

    static let minimumCreditsFraction = 0.60

    static func mayEvaluate(isPlaying: Bool, isBuffering: Bool, isStalled: Bool) -> Bool {
        isPlaying || isBuffering || isStalled
    }
    /// This is only a near-end prompt fallback, not an estimate that credits begin at an exact
    /// timestamp. A duration-relative threshold avoids assuming every title has three minutes of
    /// credits while still requiring a plausible long-form playback clock.
    static func shouldPresent(position: Double, duration: Double, runtimeMinutes: Int? = nil) -> Bool {
        guard position.isFinite, duration.isFinite, duration >= 600,
              position >= 0, position <= duration else { return false }
        if let runtimeMinutes, runtimeMinutes > 0 {
            let declaredDuration = Double(runtimeMinutes) * 60
            guard declaredDuration.isFinite,
                  duration >= declaredDuration * 0.55,
                  duration <= declaredDuration * 1.8 else { return false }
        }
        return position / duration >= fallbackFraction
    }

    /// A validated item marker takes priority. A missing or invalid marker falls back to the
    /// established conservative final-window check once marker loading has settled.
    static func shouldTrigger(position: Double, duration: Double, runtimeMinutes: Int?,
                              credits: MediaSegment?, markersLoaded: Bool,
                              isMovie: Bool = false) -> Bool {
        guard markersLoaded, position.isFinite, duration.isFinite, duration > 0 else { return false }
        if let credits, let valid = credits.validated(duration: duration),
           valid.startSeconds / duration >= minimumCreditsFraction {
            let trigger = isMovie ? valid.startSeconds + (valid.endSeconds - valid.startSeconds) / 2
                                  : valid.startSeconds
            return position >= trigger
        }
        return shouldPresent(position: position, duration: duration, runtimeMinutes: runtimeMinutes)
    }

    /// Share of the verified duration after which the markerless fallback presents Next Up.
    static let fallbackFraction = 0.96

    /// What will present Next Up for this item, in words for the player's Stats panel. It never
    /// calls the fallback a credits detection.
    static func triggerDescription(duration: Double, runtimeMinutes: Int?, credits: MediaSegment?,
                                   isMovie: Bool) -> String {
        guard duration.isFinite, duration > 0 else { return "Waiting for duration" }
        if let valid = credits?.validated(duration: duration),
           valid.startSeconds / duration >= minimumCreditsFraction {
            let at = isMovie ? valid.startSeconds + (valid.endSeconds - valid.startSeconds) / 2 : valid.startSeconds
            return "\(isMovie ? "Mid-credits" : "Credits marker") at \(PlayerTimeFormatter.formatElapsed(at))"
        }
        if shouldPresent(position: duration * fallbackFraction, duration: duration, runtimeMinutes: runtimeMinutes) {
            return "No credits marker · fallback at \(PlayerTimeFormatter.formatElapsed(duration * fallbackFraction))"
        }
        return "No credits marker · at end of playback"
    }
}

enum UpNextCountdownPolicy {
    /// The countdown bar's fill: the share of the configured countdown still remaining.
    static func remainingFraction(seconds: Int, total: Int) -> Double {
        guard total > 0 else { return 0 }
        return min(1, max(0, Double(seconds) / Double(total)))
    }

    static func mayTick(isPlaying: Bool, isMovieEnded: Bool, isForeground: Bool,
                       isBuffering: Bool) -> Bool {
        isForeground && !isBuffering && (isPlaying || isMovieEnded)
    }
}

enum UpNextTransitionPolicy {
    static func mayBegin(isTransitioning: Bool) -> Bool { !isTransitioning }

    static func mayPresent(itemID: String, dismissedItemIDs: Set<String>, hasCurrentSuggestion: Bool) -> Bool {
        !itemID.isEmpty && !dismissedItemIDs.contains(itemID) && !hasCurrentSuggestion
    }

    /// A movie may hand off before EOF only after a validated credits marker triggered the card.
    static func mayAutoTransitionMovie(hasValidatedCreditsMarker: Bool, movieHasEnded: Bool) -> Bool {
        hasValidatedCreditsMarker || movieHasEnded
    }
}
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

enum MediaSegmentPlaybackPolicy {
    static let emptyResponseRetryDelays: [Duration] = [.seconds(2), .seconds(8)]

    static func shouldRetryEmptyResponse(attempt: Int, hasSegments: Bool, isCancelled: Bool) -> Bool {
        !isCancelled && !hasSegments && emptyResponseRetryDelays.indices.contains(attempt)
    }

    static func acceptsResponse(requestedScope: String, activeScope: String,
                                requestedItemID: String, activeItemID: String,
                                isCancelled: Bool = false) -> Bool {
        !isCancelled && requestedScope == activeScope && requestedItemID == activeItemID
    }

    static func visibleSkipSegment(segments: [MediaSegment], position: TimeInterval, duration: TimeInterval,
                                   isPlaying: Bool, isScrubbing: Bool, isActive: Bool,
                                   dismissedIDs: Set<String>) -> MediaSegment? {
        guard isPlaying, !isScrubbing, isActive, position.isFinite else { return nil }
        return segments.first { segment in
            (segment.kind == .intro || segment.kind == .recap)
                && !dismissedIDs.contains(segment.id)
                && segment.validated(duration: duration) != nil
                && position >= segment.startSeconds && position <= segment.endSeconds
        }
    }

    struct SkipAction {
        let segments: [MediaSegment]
        let label: String
        let target: TimeInterval
    }

    /// Show a combined recap/intro action only when the intervals touch (within two seconds).
    /// Otherwise the active interval remains its own action, so meaningful content is never skipped.
    static func visibleSkipAction(segments: [MediaSegment], position: TimeInterval, duration: TimeInterval,
                                  isPlaying: Bool, isScrubbing: Bool, isActive: Bool,
                                  dismissedIDs: Set<String>) -> SkipAction? {
        guard isPlaying, !isScrubbing, isActive, position.isFinite, duration.isFinite, duration > 0 else { return nil }
        let valid = segments.compactMap { segment -> (MediaSegment, MediaSegment)? in
            guard (segment.kind == .intro || segment.kind == .recap),
                  !dismissedIDs.contains(segment.id), let checked = segment.validated(duration: duration) else { return nil }
            return (segment, checked)
        }.sorted { $0.1.startSeconds < $1.1.startSeconds }
        guard let active = valid.first(where: { position >= $0.1.startSeconds && position <= $0.1.endSeconds }) else { return nil }
        if let other = valid.first(where: { $0.0.id != active.0.id && $0.0.kind != active.0.kind }),
           abs(active.1.endSeconds - other.1.startSeconds) <= 2 || abs(other.1.endSeconds - active.1.startSeconds) <= 2 {
            let pair = [active, other].sorted { $0.1.startSeconds < $1.1.startSeconds }
            return SkipAction(segments: pair.map(\.0), label: "Skip Recap & Intro",
                              target: min(duration, pair[1].1.endSeconds + 0.25))
        }
        return SkipAction(segments: [active.0], label: active.0.kind == .intro ? "Skip Intro" : "Skip Recap",
                          target: min(duration, active.1.endSeconds + 0.25))
    }

    /// The player's Stats readout. It separates "server sent no markers" from a failed request and
    /// from markers that do not fit this file's duration.
    static func summary(load: MediaSegmentLoad?, duration: TimeInterval) -> String {
        guard let load else { return "Loading" }
        if let failure = load.failure { return "Request failed (\(failure))" }
        if load.segments.isEmpty { return "None provided by server" }
        let valid = load.segments.filter { $0.validated(duration: duration) != nil }
        let names = valid.sorted { $0.startSeconds < $1.startSeconds }.map {
            "\($0.kind.rawValue.capitalized) \(PlayerTimeFormatter.formatElapsed($0.startSeconds))–\(PlayerTimeFormatter.formatElapsed($0.endSeconds))"
        }
        let rejected = load.segments.count - valid.count
        let rejectedText = rejected > 0 ? "\(rejected) outside duration" : nil
        return (names + [rejectedText].compactMap { $0 }).joined(separator: ", ")
    }

    static func skipTarget(for segment: MediaSegment, duration: TimeInterval) -> TimeInterval? {
        guard let valid = segment.validated(duration: duration), duration.isFinite, duration > 0 else { return nil }
        return min(duration, valid.endSeconds + 0.25)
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

/// Strings the settings panel may show. Missing engine facts stay nil so the
/// panel does not invent a buffer grade, a dropped-frame count, or a decoder.
enum PlaybackReadout {
    static func droppedFramesText(_ count: Int?) -> String? {
        count.map(String.init)
    }

    static func bufferingText(isBuffering: Bool) -> String? {
        isBuffering ? "Buffering" : nil
    }

    static func decoderText(_ info: String?) -> String? {
        guard let info else { return nil }
        let trimmed = info.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
