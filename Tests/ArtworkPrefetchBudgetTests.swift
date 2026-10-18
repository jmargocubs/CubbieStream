import Foundation

@main
struct ArtworkPrefetchBudgetTests {
    static func main() async {
        let budget = ArtworkPrefetchBudget(limit: 1, queueLimit: 1)
        let first = await budget.acquire()
        precondition(first)
        let queued = Task { await budget.acquire() }
        try? await Task.sleep(for: .milliseconds(20))
        let dropped = await budget.acquire()
        precondition(!dropped, "Prefetch beyond the short queue is not started")
        await budget.release()
        let second = await queued.value
        precondition(second, "A queued neighbor starts when the active prefetch finishes")
        await budget.release()
        let third = await budget.acquire()
        precondition(third)
        await budget.release()
        print("Artwork prefetch budget tests passed")
    }
}
