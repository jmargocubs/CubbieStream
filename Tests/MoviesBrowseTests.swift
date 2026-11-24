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
        let space = movie("Á Space Film", "jellyfin/movie/42", jellyfin, "42", year: 2010, genre: "Sci-Fi", rating: 6)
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
        let scoped = try await index.movies(MoviesBrowseQuery(providerID: jellyfin, search: "SPACE FILM"), offset: 0, limit: 48)
        precondition(scoped.items.count == 1, "provider + normalized search")
        let merged = scoped.items[0]
        precondition(Set(merged.availability.map(\.providerItemID)) == ["jellyfin/movie/42", "vod|movie|9"],
                     "provider scoping must not drop alternate playback IDs")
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
        let empty = try await index.movies(MoviesBrowseQuery(search: "nonexistent"), offset: 0, limit: 48)
        precondition(empty.items.isEmpty && empty.nextOffset == nil)
        await index.unregister(providerID: jellyfin)
        let remaining = try await index.movies(MoviesBrowseQuery(), offset: 0, limit: 48)
        precondition(remaining.items.count == 3 && remaining.items.allSatisfy { $0.availability.allSatisfy { $0.providerID == xtream } })
        try sourceGuards()
        print("Movies browse and playback tests passed")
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
        precondition(card.components(separatedBy: "SiloGridPosterCard(").count == 2 && !card.contains("Text(item.title)"))
        precondition(movies.contains(".navigationDestination(for: MovieDetailRoute.self)") && movies.contains("SiloPosterSkeletonCard()"))
        precondition(movies.contains("No matching movies") && movies.contains("No movies available"))
        precondition(detail.contains("SiloDetailHero(") && detail.contains("playback.prepareSource(for: item)"))
        precondition(detail.contains("UnifiedPlaybackFallbackController(") && detail.contains("Choose a playback source"))
    }
}
