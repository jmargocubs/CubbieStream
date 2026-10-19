import Foundation

@MainActor
private final class FakeSession: MediaCommandTarget {
    var accepts = true
    var seekable = true
    var playing = true
    private(set) var toggles = 0
    private(set) var skips: [Double] = []
    private(set) var seeks: [Double] = []

    var acceptsRemoteCommands: Bool { accepts }
    var supportsRemoteSeeking: Bool { seekable }
    func play() { if !playing { toggles += 1; playing = true } }
    func pause() { if playing { toggles += 1; playing = false } }
    func togglePlayPause() { toggles += 1; playing.toggle() }
    func skip(by seconds: TimeInterval) async { skips.append(seconds) }
    func seek(to seconds: TimeInterval) async { seeks.append(seconds) }
}

@main
struct MediaCommandRoutingTests {
    @MainActor
    static func main() async {
        let router = MediaCommandRouter()
        var availability: [(Bool, Bool)] = []
        router.onAvailabilityChanged = { availability.append(($0, $1)) }

        // No session: the system is told nothing is actionable.
        precondition(router.handle(.togglePlayPause) == .noActiveSession)
        precondition(!router.isActive)

        // Play/pause route to the attached session and repeats are idempotent.
        let first = FakeSession()
        router.attach(first)
        precondition(router.isActive && availability.last! == (true, true))
        precondition(router.handle(.pause) == .success && !first.playing)
        precondition(router.handle(.pause) == .success && first.toggles == 1, "Repeated pause must not flip state")
        precondition(router.handle(.play) == .success && first.playing && first.toggles == 2)
        precondition(router.handle(.togglePlayPause) == .success && !first.playing)

        // Skip and seek reach the session; invalid or unsupported requests do not.
        precondition(router.handle(.skip(seconds: -15)) == .success)
        precondition(router.handle(.seek(to: 42)) == .success)
        await Task.yield(); await Task.yield()
        precondition(first.skips == [-15] && first.seeks == [42])
        precondition(router.handle(.seek(to: -1)) == .unsupported)
        precondition(router.handle(.skip(seconds: .nan)) == .unsupported)
        first.seekable = false
        precondition(router.handle(.skip(seconds: 15)) == .unsupported, "Live or unknown-length media cannot seek")
        router.refreshAvailability()
        precondition(availability.last! == (true, false), "Seek commands are disabled when seeking is unsupported")

        // A replaced session no longer receives commands, and a stale detach is ignored.
        let second = FakeSession()
        router.attach(second)
        router.detach(first)
        precondition(router.isActive, "Detaching a stale session must not clear the current one")
        precondition(router.handle(.pause) == .success && !second.playing && first.toggles == 3)

        // A terminated session is not commandable even while still attached.
        second.accepts = false
        precondition(router.handle(.play) == .noActiveSession)
        second.accepts = true

        // Closing detaches and disables commands so media keys return to other apps.
        router.detach(second)
        precondition(!router.isActive && availability.last! == (false, false))
        precondition(router.handle(.play) == .noActiveSession)

        // A released session is not kept alive by the router.
        weak var released: FakeSession?
        do {
            let temp = FakeSession()
            released = temp
            router.attach(temp)
        }
        precondition(released == nil && !router.isActive)

        // Now Playing: published at identity or rate changes, not on every tick.
        let base = NowPlayingSnapshot(title: "Movie", duration: 7200, position: 100, rate: 1, isLive: false)
        precondition(NowPlayingInfoBuilder.needsPublish(previous: nil, next: base, now: 0))
        var tick = base; tick.position = 100.25
        precondition(!NowPlayingInfoBuilder.needsPublish(previous: (base, 0), next: tick, now: 0.25))
        var paused = base; paused.rate = 0
        precondition(NowPlayingInfoBuilder.needsPublish(previous: (base, 0), next: paused, now: 1))
        var jumped = base; jumped.position = 400
        precondition(NowPlayingInfoBuilder.needsPublish(previous: (base, 0), next: jumped, now: 1))
        var onTime = base; onTime.position = 110
        precondition(!NowPlayingInfoBuilder.needsPublish(previous: (base, 0), next: onTime, now: 10),
                     "Position that matches the extrapolated clock needs no update")
        var renamed = base; renamed.title = "Next"
        precondition(NowPlayingInfoBuilder.needsPublish(previous: (base, 0), next: renamed, now: 1))

        let info = NowPlayingInfoBuilder.dictionary(base)
        precondition(info["playbackDuration"] as? Double == 7200)
        precondition(info["MPNowPlayingInfoPropertyElapsedPlaybackTime"] as? Double == 100)
        precondition(info["MPNowPlayingInfoPropertyPlaybackRate"] as? Double == 1)
        let live = NowPlayingInfoBuilder.dictionary(
            NowPlayingSnapshot(title: "Channel", duration: 0, position: .nan, rate: 1, isLive: true))
        precondition(live["playbackDuration"] == nil && live["MPNowPlayingInfoPropertyElapsedPlaybackTime"] == nil)
        precondition(live["MPNowPlayingInfoPropertyIsLiveStream"] as? Bool == true)

        print("MediaCommandRoutingTests passed")
    }
}
