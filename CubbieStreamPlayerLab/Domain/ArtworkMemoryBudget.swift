import Foundation

/// Cost-bounded memory index. It evicts the least recently used entries when an
/// insert would pass the limit, and it never drops entries because the app
/// backgrounded. Callers clear it themselves on a memory warning.
struct ArtworkMemoryBudget<Key: Hashable> {
    struct Eviction: Equatable {
        let key: Key
        let cost: Int
    }

    private struct Entry {
        var cost: Int
        var stamp: UInt64
    }

    private var entries: [Key: Entry] = [:]
    private var stamp: UInt64 = 0
    private(set) var residentCost = 0
    private(set) var limit: Int
    var protectedKeys: Set<Key> = []
    let countLimit: Int

    init(limit: Int, countLimit: Int = .max) {
        self.limit = max(1, limit)
        self.countLimit = max(1, countLimit)
    }

    var residentCount: Int { entries.count }

    mutating func resize(limit: Int) -> [Eviction] {
        self.limit = max(1, limit)
        return evictOverflow()
    }

    func contains(_ key: Key) -> Bool { entries[key] != nil }

    mutating func remove(_ key: Key) {
        if let entry = entries.removeValue(forKey: key) { residentCost -= entry.cost }
    }

    /// Remembers a use so a later insert evicts an older entry first.
    mutating func touch(_ key: Key) {
        guard entries[key] != nil else { return }
        stamp += 1
        entries[key]?.stamp = stamp
    }

    /// Inserts or replaces `key`. An entry larger than the whole budget is
    /// refused. Returns the other entries removed to stay within the limit.
    mutating func store(key: Key, cost: Int) -> [Eviction] {
        let stored = max(1, cost)
        if let existing = entries.removeValue(forKey: key) {
            residentCost -= existing.cost
        }
        guard stored <= limit else { return [] }
        stamp += 1
        entries[key] = Entry(cost: stored, stamp: stamp)
        residentCost += stored
        return evictOverflow()
    }

    mutating func removeAll() -> [Eviction] {
        let evicted = entries.map { Eviction(key: $0.key, cost: $0.value.cost) }
        entries.removeAll()
        residentCost = 0
        return evicted
    }

    private mutating func evictOverflow() -> [Eviction] {
        var evicted: [Eviction] = []
        while residentCost > limit || entries.count > countLimit,
              let oldest = entries.min(by: {
                  if protectedKeys.contains($0.key) != protectedKeys.contains($1.key) { return !protectedKeys.contains($0.key) }
                  return $0.value.stamp < $1.value.stamp
              }) {
            entries[oldest.key] = nil
            residentCost -= oldest.value.cost
            evicted.append(Eviction(key: oldest.key, cost: oldest.value.cost))
        }
        if residentCost < 0 { residentCost = 0 }
        return evicted
    }
}
