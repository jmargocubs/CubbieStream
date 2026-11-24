import Foundation

/// Small, owner-scoped read-through cache. A view cancellation does not cancel a
/// read that another view may be awaiting. Failures are never cached.
actor ScopedReadCache<Key: Hashable & Sendable, Value: Sendable> {
    private var entries: [Key: (value: Value, expires: ContinuousClock.Instant)] = [:]
    private var pending: [Key: Task<Value, Error>] = [:]
    private let limit: Int

    init(limit: Int) { self.limit = max(1, limit) }

    func read(_ key: Key, ttl: Duration, cacheable: @Sendable (Value) -> Bool = { _ in true },
              fetch: @escaping @Sendable () async throws -> Value) async throws -> Value {
        if let entry = entries[key], entry.expires > .now, cacheable(entry.value) { return entry.value }
        if let task = pending[key] { return try await task.value }
        let task = Task { try await fetch() }
        pending[key] = task
        defer { pending[key] = nil }
        let value = try await task.value
        if cacheable(value) {
            entries = entries.filter { $0.value.expires > .now }
            if entries.count >= limit, let oldest = entries.min(by: { $0.value.expires < $1.value.expires }) {
                entries[oldest.key] = nil
            }
            entries[key] = (value, .now.advanced(by: ttl))
        }
        return value
    }
}
