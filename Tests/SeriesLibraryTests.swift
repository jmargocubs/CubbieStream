import Foundation

private struct SeriesFixture: UnifiedLibraryProviderSource {
    let providerID: UnifiedProviderID
    let records: [UnifiedLibraryItem]

    func page(kind: UnifiedMediaKind, offset: Int, limit: Int) async throws -> UnifiedLibraryPage {
        let matching = records.filter { $0.kind == kind }
        let items = Array(matching.dropFirst(offset).prefix(limit))
        let next = offset + items.count
        return .init(items: items, totalCount: matching.count, nextOffset: next < matching.count ? next : nil)
    }
}

@main struct SeriesLibraryTests {
    static func main() async throws {
        let a = UnifiedProviderID("xtream:fixture")
        let b = UnifiedProviderID("media-server:jellyfin-fixture")
        let first = show("Example", "exact-a", external: "51", provider: a)
        var other = show("Example", "exact-b", external: "51", provider: b)
        other.dateAdded = "2026-11-23"
        other.criticRating = 91
        other.studios = ["Example Studio"]
        let sameName = show("Example", "different", external: nil, provider: b)
        let corpus = (0..<2_000).map { show("Catalog \($0)", "big-\($0)", external: nil, provider: a) }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("series-tests-\(UUID().uuidString)")
        let index = UnifiedLibraryIndex(directory: directory)
        await index.register(SeriesFixture(providerID: a, records: [first] + corpus))
        await index.register(SeriesFixture(providerID: b, records: [other, sameName]))
        _ = try await index.refresh(providerID: a, kind: .series)
        _ = try await index.refresh(providerID: b, kind: .series)
        let discovery = try await index.seriesDiscovery()
        precondition(discovery.totalCount == 2002)
        precondition(discovery.shelves.map(\.title) == ["Recently Added", "Top Rated Shows", "Critically Acclaimed", "Drama", "Example Studio"])
        for shelf in discovery.shelves {
            let expanded = try await index.series(shelf.query, offset: 0, limit: 16)
            precondition(expanded.items == shelf.items)
        }
        let browse = try await index.series(.init(search: "eXaMpLe", genre: "Drama", sort: .dateAdded),
                                            offset: 0, limit: 1)
        precondition(browse.nextOffset == 1 && browse.items.first?.availability.count == 2)
        let source = other.availability[0]
        let collection = try await index.series(.init(collectionMembers: [source.id]), offset: 0, limit: 48)
        precondition(collection.items.map(\.id) == browse.items.map(\.id))
        let missing = show("Manual collection series", "uncataloged", external: nil, provider: a)
        let manual = try await index.series(.init(collectionMembers: [missing.availability[0].id],
                                                   collectionRecords: [missing]), offset: 0, limit: 48)
        precondition(manual.items.count == 1 && manual.items[0].availability[0].providerItemID == "uncataloged")
        let lookup = try await index.seriesMatching([source.id])
        precondition(lookup[source.id] == browse.items.first)
        await index.unregister(providerID: b)
        let independent = try await index.seriesDiscovery()
        precondition(independent.totalCount == 2001)
        precondition(!independent.shelves.contains { $0.title == "Recently Added" })

        let e1 = episode("ep-a", provider: a, episodeID: "11", season: 1, number: 1, seconds: 80)
        let e2 = episode("ep-b", provider: b, episodeID: "11", season: 1, number: 1)
        let numberOnly = episode("no-id", provider: b, episodeID: nil, season: 1, number: 1)
        let special = episode("special", provider: b, episodeID: "11", season: 0, number: 1)
        let shifted = episode("shifted", provider: b, episodeID: "11", season: 1, number: 2)
        let rows = SeriesLibraryPolicy.episodes([shifted, e1, special, e2, numberOnly, e1])
        precondition(rows.count == 4 && Set(rows.map(\.id)).count == 4)
        let shared = rows.first { $0.availability.count == 2 }!
        precondition(Set(shared.availability.map(\.providerItemID)) == ["ep-a", "ep-b"])
        precondition(MoviePlaybackIntent.resumeSource(for: shared)?.providerItemID == "ep-a")
        precondition(shared.availability.first { $0.providerID == b }?.progress?.positionSeconds == nil)
        var conflicting = e2
        conflicting.externalIDs.imdb = "tt100"
        var otherEdition = e1
        otherEdition.externalIDs.imdb = "tt200"
        precondition(SeriesLibraryPolicy.episodes([conflicting, otherEdition]).count == 2)
        precondition(MoviesMode.initial == .recommended && MoviesMode.allCases == [.recommended, .browse, .collections])
        print("Series catalog, exact episode availability, and resume rules passed")
    }

    private static func show(_ title: String, _ source: String, external: String?, provider: UnifiedProviderID) -> UnifiedLibraryItem {
        .init(id: source, title: title, year: 2020, kind: .series, externalIDs: .init(tmdb: external),
              availability: [.init(providerID: provider, providerItemID: source, isPlayable: false)],
              genres: ["Drama"], rating: 8)
    }

    private static func episode(_ id: String, provider: UnifiedProviderID, episodeID: String?, season: Int,
                                number: Int, seconds: Double? = nil) -> UnifiedLibraryItem {
        .init(id: id, title: "Episode", kind: .episode, externalIDs: .init(tvdb: episodeID),
              episode: .init(parentSeriesID: "series:fixture", seasonNumber: season, episodeNumber: number),
              availability: [.init(providerID: provider, providerItemID: id, isPlayable: true,
                                   progress: .init(positionSeconds: seconds, isPlayed: false))], runtimeMinutes: 24)
    }
}
