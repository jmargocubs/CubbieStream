import Foundation

/// Small in-memory TTL cache for a detail page's single primary playback source.
/// Session scope is part of the key. A cached source is handed out once: PlaybackInfo carries a
/// server play session, and a second playback must not reuse a session a previous one consumed.
struct PlaybackStartupCache<Value> {
    private struct Entry { let value: Value; let expiresAt: Date; let sequence: UInt64 }
    private var entries: [String: Entry] = [:]
    private var sequence: UInt64 = 0
    let lifetime: TimeInterval
    let capacity: Int

    init(lifetime: TimeInterval = 45, capacity: Int = 8) {
        self.lifetime = max(1, lifetime)
        self.capacity = max(1, capacity)
    }

    /// Returns and removes a live entry.
    mutating func take(scope: String, itemID: String, now: Date = Date()) -> Value? {
        let key = Self.key(scope: scope, itemID: itemID)
        guard let entry = entries.removeValue(forKey: key), entry.expiresAt > now else { return nil }
        return entry.value
    }

    func contains(scope: String, itemID: String, now: Date = Date()) -> Bool {
        entries[Self.key(scope: scope, itemID: itemID)].map { $0.expiresAt > now } ?? false
    }

    mutating func store(_ value: Value, scope: String, itemID: String, now: Date = Date()) {
        entries = entries.filter { $0.value.expiresAt > now }
        sequence &+= 1
        entries[Self.key(scope: scope, itemID: itemID)] = Entry(value: value,
            expiresAt: now.addingTimeInterval(lifetime), sequence: sequence)
        while entries.count > capacity,
              let oldest = entries.min(by: { $0.value.sequence < $1.value.sequence })?.key {
            entries[oldest] = nil
        }
    }

    mutating func removeAll() { entries.removeAll() }

    var count: Int { entries.count }

    static func key(scope: String, itemID: String) -> String { "\(scope)|\(itemID)" }
}

/// Coalesces PlaybackInfo requests for one item and keeps a prewarmed answer until a playback
/// claims it. Only a prewarm that no playback joined is cached; a playback's own request is
/// never stored, so a later playback always asks the server for a fresh session.
@MainActor final class PlaybackStartupLoader<Value> {
    enum Origin { case cache, joined, fetched }

    private final class Flight {
        let task: Task<Value, Error>
        var claimed: Bool
        init(task: Task<Value, Error>, claimed: Bool) { self.task = task; self.claimed = claimed }
    }

    private var cache: PlaybackStartupCache<Value>
    private var flights: [String: Flight] = [:]

    init(cache: PlaybackStartupCache<Value> = PlaybackStartupCache()) { self.cache = cache }

    /// For starting playback. Consumes a prewarmed value, joins a running request, or fetches.
    func load(scope: String, itemID: String, now: Date = Date(),
              fetch: @escaping @MainActor () async throws -> Value) async throws -> (value: Value, origin: Origin) {
        if let cached = cache.take(scope: scope, itemID: itemID, now: now) { return (cached, .cache) }
        let key = PlaybackStartupCache<Value>.key(scope: scope, itemID: itemID)
        if let flight = flights[key] {
            flight.claimed = true
            return (try await flight.task.value, .joined)
        }
        let flight = Flight(task: Task { try await fetch() }, claimed: true)
        flights[key] = flight
        defer { if flights[key] === flight { flights[key] = nil } }
        return (try await flight.task.value, .fetched)
    }

    /// For a detail page. Never throws; playback performs the user-visible request and error path.
    /// `isCurrent` is checked before storing so an answer from a previous session is dropped.
    func prewarm(scope: String, itemID: String, now: @escaping () -> Date = Date.init,
                 isCurrent: @escaping @MainActor () -> Bool,
                 fetch: @escaping @MainActor () async throws -> Value) async {
        let key = PlaybackStartupCache<Value>.key(scope: scope, itemID: itemID)
        guard flights[key] == nil, !cache.contains(scope: scope, itemID: itemID, now: now()) else { return }
        let flight = Flight(task: Task { try await fetch() }, claimed: false)
        flights[key] = flight
        let value = try? await flight.task.value
        if flights[key] === flight { flights[key] = nil }
        guard let value, !flight.claimed, isCurrent() else { return }
        cache.store(value, scope: scope, itemID: itemID, now: now())
    }

    func reset() {
        flights.removeAll()
        cache.removeAll()
    }

    var cachedCount: Int { cache.count }
    var inFlightCount: Int { flights.count }
}
