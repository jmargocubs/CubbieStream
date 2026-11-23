import Foundation

/// Concurrency gate for TMDB metadata lookups (artwork paths, credits, people, season stills).
/// Lookups for what is on screen are served before speculative prefetch, prefetch can never hold
/// every slot, and a queued prefetch that a visible view starts waiting on is promoted to the
/// visible lane, so a shared lookup never keeps an on-screen image behind background work.
@MainActor
final class TMDBLookupGate {
    enum Priority: Equatable { case visible, prefetch }

    private struct Waiter {
        let key: String
        let continuation: CheckedContinuation<Priority, Never>
    }

    let limit: Int
    let prefetchLimit: Int
    private(set) var active = 0
    private(set) var activePrefetch = 0
    private var visibleWaiters: [Waiter] = []
    private var prefetchWaiters: [Waiter] = []

    nonisolated init(limit: Int = 4, prefetchLimit: Int = 2) {
        self.limit = max(1, limit)
        self.prefetchLimit = min(max(0, prefetchLimit), max(0, self.limit - 1))
    }

    var queuedVisible: Int { visibleWaiters.count }
    var queuedPrefetch: Int { prefetchWaiters.count }

    /// Waits for a slot. Returns the lane the slot was granted in; pass it back to `release`.
    func acquire(_ priority: Priority, key: String) async -> Priority {
        switch priority {
        case .visible:
            if active < limit {
                active += 1
                return .visible
            }
            return await withCheckedContinuation { visibleWaiters.append(Waiter(key: key, continuation: $0)) }
        case .prefetch:
            if active < limit, activePrefetch < prefetchLimit, visibleWaiters.isEmpty {
                active += 1
                activePrefetch += 1
                return .prefetch
            }
            return await withCheckedContinuation { prefetchWaiters.append(Waiter(key: key, continuation: $0)) }
        }
    }

    func release(_ lane: Priority) {
        active = max(0, active - 1)
        if lane == .prefetch { activePrefetch = max(0, activePrefetch - 1) }
        pump()
    }

    /// A visible caller now needs `key`: any queued prefetch for it moves to the visible lane.
    func promote(key: String) {
        guard let index = prefetchWaiters.firstIndex(where: { $0.key == key }) else { return }
        visibleWaiters.append(prefetchWaiters.remove(at: index))
        pump()
    }

    private func pump() {
        while active < limit {
            if !visibleWaiters.isEmpty {
                active += 1
                visibleWaiters.removeFirst().continuation.resume(returning: .visible)
            } else if !prefetchWaiters.isEmpty, activePrefetch < prefetchLimit {
                active += 1
                activePrefetch += 1
                prefetchWaiters.removeFirst().continuation.resume(returning: .prefetch)
            } else {
                return
            }
        }
    }
}
