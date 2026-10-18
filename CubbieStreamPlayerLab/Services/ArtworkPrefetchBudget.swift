import Foundation

#if DEBUG || ARTWORK_DIAGNOSTICS
/// Lock-protected mirror of the prefetch actor's active count so a paint log
/// can read it synchronously on the main thread.
final class PrefetchActivityProbe: @unchecked Sendable {
    static let shared = PrefetchActivityProbe()
    private let lock = NSLock()
    private var active = 0

    func set(_ value: Int) {
        lock.lock()
        active = value
        lock.unlock()
    }

    func get() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return active
    }
}
#endif

/// One speculative download at a time, with a short queue. Further neighbors
/// are dropped until a later card asks again, so a fling cannot fill the network.
actor ArtworkPrefetchBudget {
    static let shared = ArtworkPrefetchBudget()
    private let limit: Int
    private let queueLimit: Int
    private var active = 0
    private var waiters: [CheckedContinuation<Bool, Never>] = []

    init(limit: Int = 1, queueLimit: Int = 6) {
        self.limit = max(1, limit)
        self.queueLimit = max(0, queueLimit)
    }

    func acquire() async -> Bool {
        if active < limit && waiters.isEmpty {
            active += 1
            publish()
            return true
        }
        guard waiters.count < queueLimit else { return false }
        return await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func release() {
        if waiters.isEmpty {
            active = max(0, active - 1)
        } else {
            waiters.removeFirst().resume(returning: true)
        }
        publish()
    }

    private func publish() {
#if DEBUG || ARTWORK_DIAGNOSTICS
        PrefetchActivityProbe.shared.set(active)
#endif
    }
}
