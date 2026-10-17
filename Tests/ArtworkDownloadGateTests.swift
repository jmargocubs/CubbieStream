import Foundation

private actor DownloadProbe {
    private var active = 0
    private var maximum = 0
    func enter() { active += 1; maximum = max(maximum, active) }
    func leave() { active -= 1 }
    func peak() -> Int { maximum }
}

@main
struct ArtworkDownloadGateTests {
    static func main() async {
        let gate = ArtworkDownloadGate(limit: 4)
        let probe = DownloadProbe()
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<20 {
                group.addTask {
                    guard await gate.acquire() else { return }
                    await probe.enter()
                    try? await Task.sleep(for: .milliseconds(10))
                    await probe.leave()
                    await gate.release()
                }
            }
        }
        let peak = await probe.peak()
        precondition(peak <= 4, "Artwork work must respect the four-request cap")

        for _ in 0..<4 {
            let acquired = await gate.acquire()
            precondition(acquired)
        }
        let cancelled = Task { await gate.acquire() }
        try? await Task.sleep(for: .milliseconds(10))
        cancelled.cancel()
        let cancelledAcquired = await cancelled.value
        precondition(!cancelledAcquired, "A cancelled queued request must leave the queue")
        for _ in 0..<100 {
            let racingCancellation = Task { await gate.acquire() }
            racingCancellation.cancel()
            let acquired = await racingCancellation.value
            precondition(!acquired, "Immediate cancellation must not strand a waiter")
        }
        for _ in 0..<4 { await gate.release() }
        for _ in 0..<4 {
            let acquired = await gate.acquire()
            precondition(acquired, "Cancellation must not consume a permit")
        }
        for _ in 0..<4 { await gate.release() }
        print("Artwork download gate tests passed")
    }
}
