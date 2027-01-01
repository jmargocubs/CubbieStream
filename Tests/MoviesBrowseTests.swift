import Foundation

private struct MoviesFixtureSource: UnifiedLibraryProviderSource {
    let providerID: UnifiedProviderID
    let records: [UnifiedLibraryItem]

    func page(kind: UnifiedMediaKind, offset: Int, limit: Int) async throws -> UnifiedLibraryPage {
        let items = records.filter { $0.kind == kind }
        let page = Array(items.dropFirst(offset).prefix(limit))
        let next = offset + page.count
        return UnifiedLibraryPage(items: page, totalCount: items.count, nextOffset: next < items.count ? next : nil)
    }
}

@main struct MoviesBrowseTests {
    static func main() async throws {
        let jellyfin = UnifiedProviderID("media-server:jellyfin-fixture")
        let xtream = UnifiedProviderID("xtream:fixture")
        var space = movie("Á Space Film", "jellyfin/movie/42", jellyfin, "42", year: 2010, genre: "Sci-Fi", rating: 6)
        space.studios = ["A24"]
        space.criticRating = 92
        var alternate = movie("Space Film", "vod|movie|9", xtream, "42", year: 2010, genre: "Sci-Fi", rating: 6)
        alternate.availability[0].progress = UnifiedPlaybackProgress(positionSeconds: 122, isPlayed: false)
        alternate.dateAdded = "2026-11-21"
        var drama = movie("Drama", "drama", xtream, "8", year: 2024, genre: "Drama", rating: 8)
        drama.availability[0].progress = UnifiedPlaybackProgress(positionSeconds: 0, isPlayed: true)
        var collisionOne = movie("Another Film", "collisionA", jellyfin, "17", year: 2018, genre: "Drama", rating: 9)
        var collisionTwo = movie("Another Film", "collisionB", xtream, "17", year: 2018, genre: "Drama", rating: 3)
        collisionOne.externalIDs.imdb = "tt1"; collisionTwo.externalIDs.imdb = "tt2"

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("movies-tests-\(UUID().uuidString)")
        let index = UnifiedLibraryIndex(directory: directory)
        await index.register(MoviesFixtureSource(providerID: jellyfin, records: [space, collisionOne]))
        await index.register(MoviesFixtureSource(providerID: xtream, records: [alternate, drama, collisionTwo]))
        _ = try await index.refresh(providerID: jellyfin, kind: .movie)
        _ = try await index.refresh(providerID: xtream, kind: .movie)

        let all = try await index.movies(MoviesBrowseQuery(), offset: 0, limit: 48)
        precondition(all.items.count == 4 && Set(all.items.map(\.id)).count == 4, "merge only compatible records")
        precondition(all.genres == ["Drama", "Sci-Fi"])
        let scoped = try await index.movies(MoviesBrowseQuery(search: "SPACE FILM"), offset: 0, limit: 48)
        precondition(scoped.items.count == 1, "normalized search across sources")
        let merged = scoped.items[0]
        precondition(Set(merged.availability.map(\.providerItemID)) == ["jellyfin/movie/42", "vod|movie|9"],
                     "unified details must retain exact alternate playback IDs")
        precondition(merged.dateAdded == alternate.dateAdded)
        let resume = merged.availability.first { $0.providerID == xtream }!
        precondition(MoviePlaybackIntent.position(for: resume) == 122)
        precondition(MoviePlaybackIntent.resume.availability(resume).progress?.positionSeconds == 122)
        let restart = MoviePlaybackIntent.startOver.availability(resume)
        precondition(restart.progress?.positionSeconds == 0 && restart.providerItemID == resume.providerItemID)
        precondition(merged.availability.first { $0.providerID == jellyfin }?.progress == nil)

        let ranked = try await index.movies(MoviesBrowseQuery(genre: "Drama", sort: .rating), offset: 0, limit: 1)
        precondition(ranked.items.first?.rating == 9 && ranked.nextOffset == 1)
        let next = try await index.movies(MoviesBrowseQuery(genre: "Drama", sort: .rating), offset: 1, limit: 1)
        precondition(next.items.first?.rating == 8, "sort across the whole catalog before paging")
        let watched = try await index.movies(MoviesBrowseQuery(watch: .watched), offset: 0, limit: 48)
        precondition(watched.items.map(\.title) == ["Drama"])
        let newest = try await index.movies(MoviesBrowseQuery(sort: .dateAdded), offset: 0, limit: 1)
        precondition(newest.items.first?.externalIDs.tmdb == "42")
        let released = try await index.movies(MoviesBrowseQuery(sort: .releaseDate), offset: 0, limit: 1)
        precondition(released.items.first?.title == "Drama")
        let collection = try await index.movies(MoviesBrowseQuery(collectionMembers: [resume.id]), offset: 0, limit: 48)
        precondition(collection.items.map(\.id) == [merged.id])
        // Members supplied by the collection endpoint must still be shown if the
        // provider's initial catalog snapshot has not yet imported them.
        let missing = movie("Only in collection", "collection-only", jellyfin, "9999", year: 2023,
                            genre: "Drama", rating: 8)
        let extended = try await index.movies(MoviesBrowseQuery(
            collectionMembers: [space.availability[0].id, missing.availability[0].id],
            collectionRecords: [space, missing]), offset: 0, limit: 48)
        precondition(extended.items.count == 2, "do not duplicate a catalog item also returned by the collection")
        precondition(extended.items.contains { $0.availability.contains { $0.id == missing.availability[0].id } })
        let isolated = try await index.movies(MoviesBrowseQuery(
            collectionMembers: [missing.availability[0].id], collectionRecords: [alternate, missing]), offset: 0, limit: 48)
        precondition(isolated.items.count == 1 && isolated.items[0].availability[0].providerID == jellyfin)
        let empty = try await index.movies(MoviesBrowseQuery(search: "nonexistent"), offset: 0, limit: 48)
        precondition(empty.items.isEmpty && empty.nextOffset == nil)

        let discovery = try await index.movieDiscovery()
        precondition(MoviesMode.initial == .recommended && MoviesMode.allCases == [.recommended, .browse, .collections])
        precondition(discovery.totalCount == 4)
        precondition(discovery.shelves.map(\.title) == ["Continue Watching", "Recently Added", "Top Rated Movies",
            "Critically Acclaimed", "Latest Releases", "Drama", "Science Fiction", "A24"])
        for shelf in discovery.shelves {
            let expanded = try await index.movies(shelf.query, offset: 0, limit: 48)
            precondition(expanded.items == shelf.items, "each chevron must route to its own real query")
        }
        let refreshed = try await index.updateMovieResume([xtream: [:], jellyfin: [
            merged.availability.first { $0.providerID == jellyfin }!.id:
                UnifiedPlaybackProgress(positionSeconds: 301, isPlayed: false)
        ]])
        let resumed = refreshed.shelves.first!
        precondition(resumed.query.shelf == .resume && resumed.items.count == 1)
        precondition(MoviePlaybackIntent.resumeSource(for: resumed.items[0])?.providerID == jellyfin)
        let continued = try await index.movies(resumed.query, offset: 0, limit: 48)
        precondition(continued.items == resumed.items)
        let cleared = try await index.updateMovieResume([xtream: [:], jellyfin: [:]])
        precondition(!cleared.shelves.contains { $0.query.shelf == .resume })
        let trending = try await index.movies(MoviesBrowseQuery(shelf: .trending(["8", "42", "17", "unmatched"])),
                                              offset: 0, limit: 48)
        precondition(trending.items.compactMap(\.externalIDs.tmdb) == ["8", "42"], "preserve remote order; omit ambiguous IDs")

        var sameNameA = space, sameNameB = alternate
        sameNameA.externalIDs = UnifiedExternalIDs()
        sameNameB.externalIDs = UnifiedExternalIDs()
        sameNameB.id = sameNameA.id
        let unmatched = MoviesBrowseQuery.reconcile([sameNameA, sameNameB])
        precondition(Set(unmatched.map(\.id)).count == 2, "same title and year is not proof of a shared identity")
        let bridge = movie("Another Film", "bridge", UnifiedProviderID("fixture:third"), "17",
                           year: 2018, genre: "Drama", rating: 5)
        precondition(MoviesBrowseQuery.reconcile([collisionOne, bridge, collisionTwo]).count == 3,
                     "an ambiguous external ID must not assign an incomplete record to either version")
        precondition(MovieProviderMetadata.videoRangeLabel("DOVIWithHDR10") == "Dolby Vision")
        precondition(MovieProviderMetadata.videoRangeLabel("unknown") == nil)
        await index.unregister(providerID: jellyfin)
        let remaining = try await index.movies(MoviesBrowseQuery(), offset: 0, limit: 48)
        precondition(remaining.items.count == 3 && remaining.items.allSatisfy { $0.availability.allSatisfy { $0.providerID == xtream } })
        let countAfterDisconnect = try await index.movieCount()
        precondition(countAfterDisconnect == 3)
        largeCatalog()
        try sourceGuards()
        print("Movies browse and playback tests passed")
    }

    private static func largeCatalog() {
        let provider = UnifiedProviderID("fixture:big")
        let records = (0..<20_000).map { i in
            movie("Film \(i)", String(i), provider, String(i + 1), year: 2000 + i % 25,
                  genre: i.isMultiple(of: 2) ? "Documentary" : "War", rating: i.isMultiple(of: 3) ? 7 : 0)
        }
        let snapshot = MoviesBrowseQuery.reconcile(records)
        let discovery = MoviesBrowseQuery.discovery(snapshot)
        precondition(discovery.totalCount == 20_000 && discovery.shelves.allSatisfy { !$0.items.isEmpty && $0.items.count <= 16 })
        let rated = discovery.shelves.first { $0.query.shelf == .rated }!
        let (items, genres) = rated.query.results(snapshot)
        precondition(items.count == 6_667 && items.allSatisfy { $0.rating == 7 })
        let page = MoviesBrowseQuery.page(items, genres: genres, offset: 6_650, limit: 48)
        precondition(page.items.count == 17 && page.nextOffset == nil)
    }

    private static func movie(_ title: String, _ id: String, _ provider: UnifiedProviderID, _ tmdb: String,
                              year: Int, genre: String, rating: Double) -> UnifiedLibraryItem {
        UnifiedLibraryItem(id: id, title: title, year: year, kind: .movie, externalIDs: UnifiedExternalIDs(tmdb: tmdb),
                           availability: [UnifiedAvailability(providerID: provider, providerItemID: id, isPlayable: true)],
                           genres: [genre], rating: rating)
    }

    private static func sourceGuards() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        func source(_ name: String) throws -> String {
            try String(contentsOf: root.appendingPathComponent("CubbieStreamPlayerLab/App/\(name).swift"), encoding: .utf8)
        }
        let movies = try source("MoviesTabView")
        let detail = try source("MovieCinematicDetailView")
        let card = movies.components(separatedBy: "struct MoviePosterLink:").last!
            .components(separatedBy: "private struct MovieResumeCard:").first!
        precondition(card.components(separatedBy: "HayReelGridPosterCard(").count == 2 && !card.contains("Text(item.title)"))
        precondition(movies.contains(".navigationDestination(for: MovieDetailRoute.self)") && movies.contains("HayReelPosterSkeletonCard()"))
        precondition(!movies.contains("All Libraries") && !movies.contains("HayReelSourcePickerSheet"))
        precondition(movies.contains("case .recommended:") && movies.contains("case .browse:") && movies.contains("case .collections:"))
        precondition(movies.contains("MovieShelfRoute") && movies.contains("runtime.movieCount()"))
        precondition(movies.contains("No matching movies") && movies.contains("No movies available"))
        precondition(detail.contains("HayReelDetailHero(") && detail.contains("playback.prepareSource(for: item, artwork: display, loader: loader)"))
        precondition(detail.contains("UnifiedPlaybackFallbackController(") && detail.contains(".navigationTitle(\"Sources\")"))
        precondition(detail.contains("begin(intent, selected: source)") && detail.contains("runtime.playbackSource(for: source)"))
    }
}
