import Foundation

/// Region-scoped memoization. Failed lookups are never cached as empty results.
@MainActor
final class HomeAvailabilityCache {
    private struct Feed: Codable {
        let expires: Date
        let titles: [TrendingTitle]
    }
    private var feeds: [String: Feed]?
    private var pendingFeeds: [String: Task<[TrendingTitle], Error>] = [:]
    private let feedURL: URL?
    private let browseReads = ScopedReadCache<HomeServicePageQuery, HomeServicePage>(limit: 48)
    private var servicesURL: URL? { feedURL?.appendingPathExtension("services") }

    init(feedURL: URL? = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
        .appendingPathComponent("kyrox-home-metadata-v1.json")) {
        self.feedURL = feedURL
    }

    func browsePage(client: TMDBTrendingClient, query: HomeServicePageQuery) async throws -> HomeServicePage {
        let directory = feedURL?.deletingPathExtension().appendingPathExtension("browse-v1")
        return try await browseReads.read(query, ttl: .seconds(90)) {
            let url = directory?.appendingPathComponent(query.cacheName)
            if let url,
               let stamp = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
               stamp.timeIntervalSinceNow > -6 * 3600, let data = try? Data(contentsOf: url),
               let page = try? JSONDecoder().decode(HomeServicePage.self, from: data) { return page }
            let page = try await client.serviceLibraryPage(query)
            if let directory, let url, let data = try? JSONEncoder().encode(page) {
                try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try? data.write(to: url, options: .atomic)
            }
            return page
        }
    }

    /// Persist public candidate identities only. Local matches are rechecked against the
    /// active catalog so a stale inference cannot resurrect a removed/replaced source.
    func candidates(client: TMDBTrendingClient, kind: TrendingKind, region: String? = nil) async throws -> [TrendingTitle] {
        let key = "\(kind.rawValue)|\(region ?? "trending")"
        if feeds == nil {
            feeds = feedURL.flatMap { try? Data(contentsOf: $0) }
                .flatMap { try? JSONDecoder().decode([String: Feed].self, from: $0) } ?? [:]
        }
        if let entry = feeds?[key], entry.expires > .now { return entry.titles }
        if let pending = pendingFeeds[key] { return try await pending.value }
        let task = Task {
            if let region { return try await client.homeStreamingCandidates(kind, region: region) }
            return try await client.weeklyTrending(kind, limit: 100, pageCount: 5, requiresPoster: false)
        }
        pendingFeeds[key] = task
        defer { pendingFeeds[key] = nil }
        let titles = try await task.value
        feeds?[key] = Feed(expires: .now.addingTimeInterval(6 * 3600), titles: titles)
        if let current = feeds {
            feeds = Dictionary(uniqueKeysWithValues: current.filter { $0.value.expires > .now }
                .sorted { $0.value.expires > $1.value.expires }.prefix(16).map { ($0.key, $0.value) })
        }
        if let feedURL, let data = try? JSONEncoder().encode(feeds) { try? data.write(to: feedURL, options: .atomic) }
        return titles
    }
    private struct Entry: Codable {
        let expires: Date
        let services: [HomeStreamingService]
    }
    private var entries: [String: Entry]?
    private var pendingServices: [String: Task<[HomeStreamingService], Error>] = [:]

    func services(client: TMDBTrendingClient, kind: TrendingKind, id: Int, region: String) async throws -> [HomeStreamingService] {
        let key = "\(region)|\(kind.rawValue)|\(id)"
        if entries == nil {
            entries = servicesURL.flatMap { try? Data(contentsOf: $0) }
                .flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
        }
        if let entry = entries?[key], entry.expires > .now {
            ArtworkDiagnostics.recordHomeRequest("watch-providers-cache hit=true kind=\(kind.rawValue) matches=\(entry.services.count)")
            return entry.services
        }
        if let pending = pendingServices[key] { return try await pending.value }
        // The view checks candidates sequentially; keep identical in-flight reads shared
        // across a generation change. Verification failures remain retryable.
        let task = Task {
            try await Task.sleep(for: .milliseconds(125))
            return try await client.subscriptionServices(kind: kind, id: id, region: region)
        }
        pendingServices[key] = task
        defer { pendingServices[key] = nil }
        let matches = try await task.value
        entries?[key] = Entry(expires: .now.addingTimeInterval(6 * 3600), services: matches)
        if let current = entries, current.count > 512 {
            entries = Dictionary(uniqueKeysWithValues: current.filter { $0.value.expires > .now }
                .sorted { $0.value.expires > $1.value.expires }.prefix(512).map { ($0.key, $0.value) })
        }
        return matches
    }

    func persistServiceResults() {
        if let servicesURL, let entries, let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: servicesURL, options: .atomic)
        }
    }
}
