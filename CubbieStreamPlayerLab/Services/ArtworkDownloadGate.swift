import Foundation

/// Limits artwork downloads independently of how many SwiftUI cells appear.
/// Waiting requests leave the queue when their owning download is cancelled.
actor ArtworkDownloadGate {
    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Bool, Never>
    }

    private let limit: Int
    private var active = 0
    private var waiters: [Waiter] = []
    private var registering = Set<UUID>()
    private var cancelledRegistrations = Set<UUID>()

    init(limit: Int = 4) { self.limit = max(1, limit) }

    func acquire() async -> Bool {
        guard !Task.isCancelled else { return false }
        if active < limit {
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
                    waiters.append(Waiter(id: id, continuation: continuation))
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
        if waiters.isEmpty {
            active -= 1
        } else {
            let next = waiters.removeFirst()
            next.continuation.resume(returning: true)
        }
    }

    private func cancel(_ id: UUID) {
        if let index = waiters.firstIndex(where: { $0.id == id }) {
            waiters.remove(at: index).continuation.resume(returning: false)
        } else if registering.contains(id) {
            cancelledRegistrations.insert(id)
        }
    }
}
