import Foundation

/// Which in-flight artwork downloads may finish after their cells scroll away.
/// A request that has not reached the network is cancelled. Started requests
/// are kept oldest-first, and only up to `limit`, so a fast scroll cannot
/// leave every download slot on off-screen work.
struct ArtworkOrphanRetention<Key: Hashable> {
    private(set) var retained: [Key] = []
    let limit: Int

    init(limit: Int = 2) { self.limit = max(0, limit) }

    /// Returns the keys whose tasks must be cancelled.
    mutating func detach(key: Key, started: Bool) -> [Key] {
        retained.removeAll { $0 == key }
        guard started else { return [key] }
        retained.append(key)
        var cancelled: [Key] = []
        while retained.count > limit {
            cancelled.append(retained.removeLast())
        }
        return cancelled
    }

    mutating func join(_ key: Key) { retained.removeAll { $0 == key } }

    mutating func finish(_ key: Key) { retained.removeAll { $0 == key } }
}
