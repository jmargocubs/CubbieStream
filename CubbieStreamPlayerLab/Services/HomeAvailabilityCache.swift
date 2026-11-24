import Foundation

/// App-lifetime, region-scoped memoization. Failed lookups are never cached as empty results.
@MainActor
final class HomeAvailabilityCache {
    private struct Entry {
        let expires: Date
        let services: [HomeStreamingService]
    }
    private var entries: [String: Entry] = [:]

    func services(client: TMDBTrendingClient, kind: TrendingKind, id: Int, region: String) async throws -> [HomeStreamingService] {
        let key = "\(region)|\(kind.rawValue)|\(id)"
        if let entry = entries[key], entry.expires > .now {
            ArtworkDiagnostics.recordHomeRequest("watch-providers-cache hit=true kind=\(kind.rawValue) matches=\(entry.services.count)")
            return entry.services
        }
        // Check sequentially and pace uncached requests. Verified matches appear as they arrive.
        try await Task.sleep(for: .milliseconds(125))
        let matches = try await client.subscriptionServices(kind: kind, id: id, region: region)
        if entries.count >= 20_000 {
            entries = entries.filter { $0.value.expires > .now }
            if entries.count >= 20_000 { return matches }
        }
        entries[key] = Entry(expires: .now.addingTimeInterval(6 * 3600), services: matches)
        return matches
    }
}
