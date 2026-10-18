import Foundation

/// Shared by one download and every cell waiting on it. A visible cell can
/// promote a prefetch that has not taken a download slot yet.
final class ArtworkFetchLane: @unchecked Sendable {
    private let lock = NSLock()
    private var visible: Bool

    init(visible: Bool) { self.visible = visible }

    func promoteToVisible() {
        lock.lock()
        visible = true
        lock.unlock()
    }

    var isVisible: Bool {
        lock.lock()
        defer { lock.unlock() }
        return visible
    }
}

/// Limits artwork downloads independently of how many SwiftUI cells appear.
/// Waiting requests leave the queue when their owning download is cancelled.
/// A visible card is served before a prefetch that is still waiting.
actor ArtworkDownloadGate {
    private struct Waiter {
        let id: UUID
        let lane: ArtworkFetchLane
        let continuation: CheckedContinuation<Bool, Never>
    }

    private let limit: Int
    private var active = 0
    private var waiters: [Waiter] = []
    private var registering = Set<UUID>()
    private var cancelledRegistrations = Set<UUID>()

    init(limit: Int = 4) { self.limit = max(1, limit) }

    func acquire() async -> Bool {
        await acquire(lane: ArtworkFetchLane(visible: true))
    }

    func acquire(lane: ArtworkFetchLane) async -> Bool {
        guard !Task.isCancelled else { return false }
        if active < limit && (lane.isVisible || !hasVisibleWaiter) {
            active += 1
            return true
        }
        let id = UUID()
        registering.insert(id)
        let acquired = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if cancelledRegistrations.remove(id) != nil || Task.isCancelled {
                    continuation.resume(returning: false)
                } else {
                    waiters.append(Waiter(id: id, lane: lane, continuation: continuation))
                }
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
        registering.remove(id)
        cancelledRegistrations.remove(id)
        if acquired && Task.isCancelled {
            release()
            return false
        }
        return acquired
    }

    func release() {
        if let index = waiters.firstIndex(where: { $0.lane.isVisible }) {
            waiters.remove(at: index).continuation.resume(returning: true)
        } else if !waiters.isEmpty {
            waiters.removeFirst().continuation.resume(returning: true)
        } else {
            active -= 1
        }
    }

    private var hasVisibleWaiter: Bool { waiters.contains { $0.lane.isVisible } }

    private func cancel(_ id: UUID) {
        if let index = waiters.firstIndex(where: { $0.id == id }) {
            waiters.remove(at: index).continuation.resume(returning: false)
        } else if registering.contains(id) {
            cancelledRegistrations.insert(id)
        }
    }
}
