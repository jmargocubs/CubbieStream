import Foundation
import Observation

/// The two weekly trending lists. Trending is global, not tied to a server, so it is shared
/// across server switches; whether a title is on the active server is a separate question
/// (`LibraryService.trendingAvailability`). The last good lists are kept on disk so Home has
/// rows immediately and survives being offline.
@MainActor @Observable
final class TrendingModel {
    enum Phase: Equatable {
        case idle
        case loading
        case loaded
        /// No TMDB credential in this build; no request is ever made.
        case notConfigured
        /// Nothing to show and the last refresh failed.
        case failed
    }

    static let refreshInterval: TimeInterval = 6 * 60 * 60
    /// Far below TMDB's six-month caching limit, so stale data is never kept anywhere near it.
    static let maximumDiskAge: TimeInterval = 7 * 24 * 60 * 60

    private(set) var movies: [TrendingTitle] = []
    private(set) var shows: [TrendingTitle] = []
    private(set) var phase: Phase = .idle

    typealias Fetch = (TrendingKind) async throws -> [TrendingTitle]

    @ObservationIgnored private let isConfigured: Bool
    @ObservationIgnored private let fetch: Fetch
    @ObservationIgnored private let cacheURL: URL?
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let retryPause: (UInt64) async -> Void
    @ObservationIgnored private var refreshedAt: Date?

    init(client: TMDBTrendingClient = TMDBTrendingClient(),
         cacheURL: URL? = TrendingModel.defaultCacheURL,
         now: @escaping () -> Date = Date.init,
         retryPause: @escaping (UInt64) async -> Void = { try? await Task.sleep(nanoseconds: $0) }) {
        self.isConfigured = client.isConfigured
        self.fetch = { try await client.weeklyTrending($0) }
        self.cacheURL = cacheURL
        self.now = now
        self.retryPause = retryPause
    }

    /// Test seam: an arbitrary fetcher.
    init(isConfigured: Bool, fetch: @escaping Fetch, cacheURL: URL?, now: @escaping () -> Date = Date.init,
         retryPause: @escaping (UInt64) async -> Void = { _ in }) {
        self.isConfigured = isConfigured
        self.fetch = fetch
        self.cacheURL = cacheURL
        self.now = now
        self.retryPause = retryPause
    }

    nonisolated static var defaultCacheURL: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("TMDBTrending.json")
    }

    /// Shows cached rows at once, then refreshes when they are older than `refreshInterval`.
    /// A failed refresh keeps whatever is already on screen.
    func load() async {
        guard isConfigured else { phase = .notConfigured; return }
        if movies.isEmpty && shows.isEmpty, let cached = readDisk() {
            movies = cached.movies
            shows = cached.shows
            refreshedAt = cached.savedAt
            phase = .loaded
        }
        if let refreshedAt, now().timeIntervalSince(refreshedAt) < Self.refreshInterval, now() >= refreshedAt { return }
        if movies.isEmpty && shows.isEmpty { phase = .loading }

        let retryDelays: [UInt64] = [5_000_000_000, 30_000_000_000]
        var attempt = 0
        while !Task.isCancelled {
            if await refresh() { return }
            guard attempt < retryDelays.count, movies.isEmpty || shows.isEmpty else { break }
            await retryPause(retryDelays[attempt])
            attempt += 1
        }
        if !Task.isCancelled { phase = movies.isEmpty && shows.isEmpty ? .failed : .loaded }
    }

    /// Fetches both lists; either one failing keeps that kind's existing rows.
    private func refresh() async -> Bool {
        var movieResult: [TrendingTitle]?, showResult: [TrendingTitle]?
        async let m = try? fetch(.movie)
        async let s = try? fetch(.tv)
        (movieResult, showResult) = await (m, s)
        guard !Task.isCancelled else { return false }
        var changed = false
        if let movieResult, !movieResult.isEmpty { movies = movieResult; changed = true }
        if let showResult, !showResult.isEmpty { shows = showResult; changed = true }
        guard changed else { return false }
        let both = movieResult?.isEmpty == false && showResult?.isEmpty == false
        if both {
            refreshedAt = now()
            writeDisk(Snapshot(savedAt: now(), movies: movies, shows: shows))
        }
        phase = .loaded
        return both
    }

    // MARK: Disk cache

    private struct Snapshot: Codable {
        let savedAt: Date
        let movies: [TrendingTitle]
        let shows: [TrendingTitle]
    }

    private func readDisk() -> Snapshot? {
        guard let cacheURL, let data = try? Data(contentsOf: cacheURL),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else { return nil }
        let age = now().timeIntervalSince(snapshot.savedAt)
        guard age >= 0, age < Self.maximumDiskAge else {
            try? FileManager.default.removeItem(at: cacheURL)
            return nil
        }
        return snapshot
    }

    private func writeDisk(_ snapshot: Snapshot) {
        guard let cacheURL, let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: cacheURL, options: .atomic)
    }
}
