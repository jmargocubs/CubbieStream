import Foundation

@main
struct UniversalHomeTests {
    static func main() throws {
        let expected: [UniversalHomeRow] = [
            .continueWatching, .streamingServices, .nextUp, .recentLive, .favoriteLive,
            .sportsToday, .myTeams, .myLeagues, .upcomingSports, .favoriteMovies, .favoriteShows,
            .trendingMovies, .trendingShows, .recentMovies, .recentShows
        ]
        var prefs = UniversalHomePreferences()
        precondition(prefs.orderedRows == expected)
        precondition(UniversalHomeRow.continueWatching.title == "Continue Watching")
        precondition(prefs.visibleRows(populated: []).isEmpty)
        precondition(UniversalHomeSportsSnapshot().rows.values.allSatisfy(\.isEmpty))
        prefs.order = [.favoriteShows, .nextUp, .favoriteShows, .continueWatching]
        prefs.hidden = [.nextUp]
        let suite = "UniversalHomeTests.\(UUID().uuidString)"
        let writer = UserDefaults(suiteName: suite)!
        defer { writer.removePersistentDomain(forName: suite) }
        writer.set(prefs.data, forKey: UniversalHomePreferences.key)
        let reader = UserDefaults(suiteName: suite)!
        let restored = UniversalHomePreferences(data: reader.data(forKey: UniversalHomePreferences.key)!)
        precondition(restored == prefs)
        precondition(restored.visibleRows(populated: [.nextUp, .continueWatching]) == [.continueWatching])
        precondition(restored.visibleRows(populated: [.nextUp, .continueWatching, .favoriteShows]) ==
                     [.favoriteShows, .continueWatching], "A temporarily empty row gets its original position back")
        precondition(restored.orderedRows.count == expected.count)
        writer.set(UniversalHomePreferences().data, forKey: UniversalHomePreferences.key)
        precondition(UniversalHomePreferences(data: reader.data(forKey: UniversalHomePreferences.key)!).orderedRows == expected)

        let a = item("jellyfin", "movie/1", id: "32", seconds: 48)
        let b = item("emby", "00-9", id: "32", seconds: 95)
        let episode = item("native", "E/5", kind: .episode, seconds: 12)
        let ignored = item("plex", "movie/0", id: "23", seconds: 0)
        let show = item("emby", "show/1", kind: .series)
        let first = UniversalHomeSignals(resumes: [a, ignored], upNext: [], favorites: [], failures: 0)
        let second = UniversalHomeSignals(resumes: [b], upNext: [], favorites: [show], failures: 0)
        let third = UniversalHomeSignals(resumes: [episode], upNext: [], favorites: [], failures: 1)
        precondition(first.rows()[.continueWatching]?.count == 1)
        let rows = UniversalHomeSignals.combining([first, second, third]).rows()
        let resume = rows[.continueWatching]!
        precondition(resume.map(\.kind) == [.movie, .episode])
        precondition(resume[0].availability.map(\.providerItemID) == ["movie/1", "00-9"])
        precondition(resume[0].availability.compactMap { $0.progress?.positionSeconds } == [48, 95])
        precondition(rows[.favoriteShows]?.first?.availability.first?.providerItemID == "show/1")
        precondition(rows[.favoriteMovies]?.isEmpty == true)
        precondition(UniversalHomeSignals.shelf([b, a]).first?.id == resume.first?.id,
                     "Changing the preferred copy cannot change the card ID")
        precondition(UniversalHomeSignals(upNext: [episode, ignored]).rows()[.nextUp]?.map(\.kind) == [.episode])
        precondition(UniversalHomeSignals.recentRows([a, show]).values.allSatisfy(\.isEmpty),
                     "An alphabetical index never becomes an Added shelf")
        var dated = show
        dated.dateAdded = "2026-01-01T00:00:00Z"
        precondition(UniversalHomeSignals.recentRows([a, dated])[.recentShows]?.first?.title == show.title)

        for foreign in ["Top Picks", "featured", "Recently Added", "streaming_services", "favorites"] {
            precondition(UniversalHomeSignals.nativeSignal(foreign) == nil,
                         "The server cannot create, name or reorder a Kyro X row")
        }
        precondition(UniversalHomeSignals.nativeSignal("next_up") == .nextUp)
        precondition(UniversalHomeSignals.nativeSignal("next-up") == .nextUp)
        precondition(UniversalHomeSignals.nativeSignal("continue_watching") == .continueWatching)
        precondition(UniversalHomeSignals.nativeRecentKind("recently_added_movies", itemKind: .movie))
        precondition(!UniversalHomeSignals.nativeRecentKind("recently_added_movies", itemKind: .series))
        precondition(!UniversalHomeSignals.nativeRecentKind("featured", itemKind: .movie))
        precondition(UniversalHomeSignals.recentRows([], providerRanked: [show])[.recentShows]?.first?.title == show.title)
        let document = Data(#"{"results":{"US":{"flatrate":[{"provider_id":15,"logo_path":"/h.jpg"}],"rent":[{"provider_id":8,"logo_path":"/n.jpg"}]},"GB":{"flatrate":[{"provider_id":8,"logo_path":"/n.jpg"}]}},"networks":[{"id":337}]}"#.utf8)
        let us = try HomeStreamingService.decode(document, region: "us")
        let gb = try HomeStreamingService.decode(document, region: "GB")
        let ca = try HomeStreamingService.decode(document, region: "CA")
        precondition(us.map(\.name) == ["Hulu"] && gb.map(\.name) == ["Netflix"] && ca.isEmpty,
                     "No region leakage, network affiliations, or rental-only results")
        let cache = FileManager.default.temporaryDirectory
            .appendingPathComponent("KyroHome-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: cache) }
        let alice = cache.appendingPathComponent("profile-a.json")
        let bob = cache.appendingPathComponent("profile-b.json")
        precondition(UniversalHomeSnapshot.read(from: alice, scope: "account-a") == nil)
        let stored = UniversalHomeSnapshot(scope: "account-a", rows: rows,
            streaming: [15: HomeServiceLibrary(service: us[0], items: [a, b])], region: "US", savedAt: .now)
        try stored.write(to: alice)
        let started = ContinuousClock.now
        let warm = UniversalHomeSnapshot.read(from: alice, scope: "account-a")
        print("Warm bounded-snapshot restore (host only): \(started.duration(to: .now))")
        precondition(warm?.rows == rows && warm?.streaming[15]?.items == [a, b] && warm?.region == "US")
        precondition(UniversalHomeSnapshot.read(from: alice, scope: "account-b") == nil)
        precondition(UniversalHomeSnapshot.read(from: bob, scope: "account-a") == nil)

        // A large mixed catalog remains bounded while preserving both media kinds and newest dates.
        let large = (0..<20_000).map { index -> UnifiedLibraryItem in
            let kind: UnifiedMediaKind = index.isMultiple(of: 2) ? .movie : .series
            var record = item(index.isMultiple(of: 3) ? "native" : "jellyfin", "recent-\(index)",
                              id: String(30_000 + index), kind: kind)
            record.dateAdded = index < 19_000 ? "2026-01-01T00:00:00Z" : "2026-11-24T00:00:00Z"
            return record
        }
        let recent = UniversalHomeSignals.recentRows(large)
        precondition([UniversalHomeRow.recentMovies, .recentShows].allSatisfy { row in
            recent[row]?.count == 40 && recent[row]?.allSatisfy { $0.dateAdded == "2026-11-24T00:00:00Z" } == true
        })
        print("UniversalHomeTests passed")
    }

    private static func item(_ provider: String, _ key: String, id: String? = nil,
                             kind: UnifiedMediaKind = .movie, seconds: Double? = nil) -> UnifiedLibraryItem {
        UnifiedLibraryItem(id: id ?? key, title: key, year: 2000, kind: kind,
            externalIDs: .init(tmdb: id), episode: nil,
            availability: [.init(providerID: .init(provider), providerItemID: key, isPlayable: kind != .series,
                progress: .init(positionSeconds: seconds, isPlayed: false))])
    }
}
