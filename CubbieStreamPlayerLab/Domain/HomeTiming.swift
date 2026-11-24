import Foundation

struct HomeTiming {
    enum Metric: String { case usable, media }
    private let startup: ContinuousClock.Instant
    private var seen: Set<Metric> = []

    init(startup: ContinuousClock.Instant = .now) { self.startup = startup }

    mutating func record(_ metric: Metric, visit: ContinuousClock.Instant, now: ContinuousClock.Instant = .now)
        -> (label: String, milliseconds: Int64) {
        let first = seen.insert(metric).inserted
        let elapsed = (first ? startup : visit).duration(to: now).components
        return (first ? "first-\(metric.rawValue)-home" : "home-visit-\(metric.rawValue)",
                elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000)
    }
}
