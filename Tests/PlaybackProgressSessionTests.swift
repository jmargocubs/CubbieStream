import Foundation

private actor RecordingPlaybackTransport: PlaybackReportTransport {
    private(set) var events: [PlaybackReportEvent] = []
    private let delayStart: Bool
    private let failProgress: Bool
    private let order: RecordingOrder?
    private let label: String

    init(delayStart: Bool = false, failProgress: Bool = false,
         order: RecordingOrder? = nil, label: String = "") {
        self.delayStart = delayStart
        self.failProgress = failProgress
        self.order = order
        self.label = label
    }

    func send(_ event: PlaybackReportEvent) async throws {
        if delayStart, case .start = event { try? await Task.sleep(for: .milliseconds(40)) }
        events.append(event)
        await order?.append(label)
        if failProgress, case .progress = event { throw URLError(.timedOut) }
    }

    func snapshot() -> [PlaybackReportEvent] { events }
}

private actor RecordingOrder {
    private var labels: [String] = []
    func append(_ label: String) { labels.append(label) }
    func snapshot() -> [String] { labels }
}

@main
struct PlaybackProgressSessionTests {
    @MainActor static func main() async {
        precondition(PlaybackResumePolicy.seconds(ticks: 0, runtimeMinutes: 120, isPlayed: false) == nil)
        precondition(PlaybackResumePolicy.seconds(ticks: -1, runtimeMinutes: 120, isPlayed: false) == nil)
        precondition(PlaybackResumePolicy.seconds(ticks: 600_000_000, runtimeMinutes: nil, isPlayed: false) == 60)
        precondition(PlaybackResumePolicy.seconds(ticks: 600_000_000, runtimeMinutes: 120, isPlayed: true) == nil)
        precondition(PlaybackResumePolicy.seconds(ticks: 71_500_000_000, runtimeMinutes: 120, isPlayed: false) == nil)
        precondition(PlaybackResumePolicy.seconds(ticks: 3_600_000_000, runtimeMinutes: 120, isPlayed: false) == 360)
        precondition(PlaybackResumePolicy.ticks(seconds: .nan) == nil)
        precondition(PlaybackResumePolicy.ticks(seconds: .infinity) == nil)
        precondition(PlaybackResumePolicy.ticks(seconds: 1.25) == 12_500_000)

        let queue = PlaybackReportQueue()
        let order = RecordingOrder()
        let first = RecordingPlaybackTransport(delayStart: true, failProgress: true,
                                               order: order, label: "movie")
        let movie = PlaybackProgressSession(transport: first, queue: queue)
        movie.start(resumeSeconds: 120, now: 0)
        movie.observe(positionSeconds: 0, isPaused: false, now: 0)
        movie.observe(positionSeconds: 125, isPaused: false, now: 1)
        movie.observe(positionSeconds: 130, isPaused: false, now: 14)
        movie.observe(positionSeconds: 135, isPaused: true, now: 15)
        movie.observe(positionSeconds: 136, isPaused: false, now: 16)
        movie.seek(to: 42)
        movie.stop(positionSeconds: 0)
        movie.observe(positionSeconds: 999, isPaused: false, now: 40) // stale callback
        movie.stop(positionSeconds: 999) // duplicate stop

        let second = RecordingPlaybackTransport(order: order, label: "episode")
        let episode = PlaybackProgressSession(transport: second, queue: queue)
        episode.start(resumeSeconds: nil)
        episode.observe(positionSeconds: 0, isPaused: false, now: 0)
        episode.observe(positionSeconds: 8, isPaused: false, now: 1)
        episode.observe(positionSeconds: 30, isPaused: false, now: 10)
        episode.observe(positionSeconds: 35, isPaused: false, now: 17)
        episode.stop(positionSeconds: 0, completed: true, durationSeconds: 60)
        await queue.flush()

        let firstEvents = await first.snapshot()
        precondition(firstEvents == [
            .start(positionTicks: 1_200_000_000, isPaused: false),
            .progress(positionTicks: 1_350_000_000, isPaused: true),
            .progress(positionTicks: 1_360_000_000, isPaused: false),
            .progress(positionTicks: 420_000_000, isPaused: false),
            .stop(positionTicks: 420_000_000)
        ])
        let secondEvents = await second.snapshot()
        precondition(secondEvents == [
            .start(positionTicks: nil, isPaused: false),
            .progress(positionTicks: 80_000_000, isPaused: false),
            .progress(positionTicks: 350_000_000, isPaused: false),
            .stop(positionTicks: 600_000_000)
        ])
        let sendOrder = await order.snapshot()
        precondition(sendOrder == ["movie", "movie", "movie", "movie", "movie",
                                   "episode", "episode", "episode", "episode"],
                     "The previous item's stop must precede the next episode's start")

        let early = RecordingPlaybackTransport()
        let earlySession = PlaybackProgressSession(transport: early, queue: queue)
        earlySession.start(resumeSeconds: 500)
        earlySession.stop(positionSeconds: 0)
        await queue.flush()
        let earlyEvents = await early.snapshot()
        precondition(earlyEvents == [.start(positionTicks: 5_000_000_000, isPaused: false),
                                      .stop(positionTicks: 5_000_000_000)],
                     "An interrupted startup must retain the server's saved position")

        let seeking = RecordingPlaybackTransport()
        let seekSession = PlaybackProgressSession(transport: seeking, queue: queue)
        seekSession.start(resumeSeconds: 100, isPaused: true)
        seekSession.seek(to: 0)
        seekSession.checkpoint(positionSeconds: 0, isPaused: true)
        seekSession.stop(positionSeconds: 0)
        await queue.flush()
        let seekEvents = await seeking.snapshot()
        precondition(seekEvents == [.start(positionTicks: 1_000_000_000, isPaused: true),
                                    .progress(positionTicks: 0, isPaused: true),
                                    .progress(positionTicks: 0, isPaused: true),
                                    .stop(positionTicks: 0)],
                     "An explicit seek to the start can clear a saved position")

        print("Playback progress session tests passed")
    }
}
