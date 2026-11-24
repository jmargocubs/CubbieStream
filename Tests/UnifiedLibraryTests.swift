import Foundation
// host-test-extra: CubbieStreamPlayerLab/App/UnifiedSourceSettingsView.swift

private struct FixtureUnifiedSource: UnifiedLibraryProviderSource {
    let providerID: UnifiedProviderID
    let records: [UnifiedLibraryItem]
    var catalogScope: String? = nil
    var catalogRevision = 0
    var fails = false
    func page(kind: UnifiedMediaKind, offset: Int, limit: Int) async throws -> UnifiedLibraryPage {
        if fails { throw URLError(.notConnectedToInternet) }
        let matching = records.filter { $0.kind == kind }
        let items = Array(matching.dropFirst(offset).prefix(limit))
        let next = offset + items.count < matching.count ? offset + items.count : nil
        return UnifiedLibraryPage(items: items, totalCount: matching.count, nextOffset: next)
    }
}

@main struct UnifiedLibraryTests {
    static func main() async throws {
        // The catalog and source chooser must function before any Silo account exists.
        let emptyRoot = FileManager.default.temporaryDirectory.appendingPathComponent("unified-empty-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: emptyRoot) }
        let emptyIndex = UnifiedLibraryIndex(directory: emptyRoot)
        let noServer = try await emptyIndex.query(UnifiedLibraryQuery(kind: .movie, limit: 10))
        try expect(noServer.items.isEmpty, "launch with no Silo or other provider must have an empty catalog")
        let onlyIPTV = UnifiedProviderID("xtream:fixture-only")
        let iptvMovie = item("IPTV Only", provider: onlyIPTV, key: "vod/movie/1", tmdb: nil, year: 2024)
        await emptyIndex.register(FixtureUnifiedSource(providerID: onlyIPTV, records: [iptvMovie]))
        _ = try await emptyIndex.refresh(providerID: onlyIPTV, kind: .movie)
        let iptvPage = try await emptyIndex.query(UnifiedLibraryQuery(kind: .movie, limit: 10))
        try expect(iptvPage.items.count == 1 && iptvPage.items[0].availability[0].providerID == onlyIPTV,
                   "IPTV-only browsing must not depend on Silo registration")
        await emptyIndex.register(FixtureUnifiedSource(providerID: onlyIPTV, records: [], catalogRevision: 1, fails: true))
        do {
            _ = try await emptyIndex.refresh(providerID: onlyIPTV, kind: .movie)
            preconditionFailure("failed migration should report the request error")
        } catch is URLError {}
        let retained = try await emptyIndex.query(UnifiedLibraryQuery(kind: .movie, limit: 10))
        try expect(retained.items.count == 1, "failed migration must preserve old rows")
        let corrected = item("IPTV Only", provider: onlyIPTV, key: "vod/movie/1", tmdb: "741", year: 2024)
        await emptyIndex.register(FixtureUnifiedSource(providerID: onlyIPTV, records: [corrected], catalogRevision: 1))
        let migrated = try await emptyIndex.refresh(providerID: onlyIPTV, kind: .movie)
        let indexAfterMigration = try await emptyIndex.homeMetadataIndex()
        let migrationReuse = try await emptyIndex.refresh(providerID: onlyIPTV, kind: .movie)
        try expect(migrated?.replacedSnapshot == true && indexAfterMigration.uniqueIDCount == 1 && migrationReuse?.replacedSnapshot == false,
                   "schema migration populates eligibility and only imports once")
        let one = UnifiedProviderID("silo-account-1")
        let two = UnifiedProviderID("iptv-account-1")
        let a = item("Café Noir", provider: one, key: "server/movie/42", tmdb: "42", year: 2020)
        let b = item("Cafe Noir", provider: two, key: "vod/movie/9", tmdb: "42", year: 2020)
        let collisionA = item("The Thing", provider: one, key: "movie/a", tmdb: "x", year: 1982)
        let collisionB = item("The Thing", provider: two, key: "movie/b", tmdb: "y", year: 1982)
        let collisionC = item("The Thing", provider: UnifiedProviderID("third"), key: "movie/c", tmdb: "z", year: 1982)
        let merged = UnifiedLibraryIdentity.reconcile([a, b])
        try expect(merged.count == 1, "exact cross-provider ID should merge")
        try expect(merged[0].availability.count == 2, "both exact provider keys must survive")
        try expect(Set(merged[0].availability.map(\.providerItemID)) == ["server/movie/42", "vod/movie/9"], "provider item IDs must remain exact")
        try expect(Set(merged[0].availability.compactMap { $0.progress?.positionSeconds }) == [12], "provider progress must stay attached to availability")
        try expect(UnifiedLibraryIdentity.reconcile([collisionA, collisionB, collisionC]).count == 3, "ambiguous title collision must remain distinct")
        let sameTVDBA = item("Conflict", provider: one, key: "conflict-a", tmdb: "tmdb-a", year: 2022)
        let sameTVDBB = item("Conflict", provider: two, key: "conflict-b", tmdb: "tmdb-b", year: 2022)
        var recordA = sameTVDBA
        var recordB = sameTVDBB
        recordA.externalIDs.tvdb = "shared-tvdb"
        recordB.externalIDs.tvdb = "shared-tvdb"
        try expect(UnifiedLibraryIdentity.reconcile([recordA, recordB]).count == 2,
                   "a shared ID must not override conflicting IDs from the same namespace")
        let titleOnlyA = item("No ID Title", provider: one, key: "title-a", tmdb: nil, year: 2021)
        let titleOnlyB = item("No ID Title", provider: two, key: "title-b", tmdb: nil, year: 2021)
        let titleOnlyC = item("No ID Title", provider: UnifiedProviderID("third"), key: "title-c", tmdb: nil, year: 2021)
        try expect(UnifiedLibraryIdentity.reconcile([titleOnlyA, titleOnlyB, titleOnlyC]).count == 1,
                   "unambiguous title/year matches should merge across all distinct providers")

        let mappedSource = UnifiedProviderMapping.mediaServerID(connectionID: "saved-connection")
        try expect(mappedSource == UnifiedProviderID("media-server:saved-connection"),
                   "saved media-server identity must not depend on its display name")
        let xtreamUUID = UUID(uuidString: "00000000-0000-0000-0000-000000000123")!
        let xtreamSource = UnifiedProviderMapping.iptvID(providerID: xtreamUUID)
        let xtreamItemID = IPTVVODItemID.make(providerID: xtreamUUID, part: .movie, key: "42")
        let xtreamItem = MediaItem(id: xtreamItemID, title: "VOD Film", subtitle: "", kind: .movie,
                                   imageURL: nil, accent: "orange", year: 2021,
                                   resumePositionTicks: 25_000_000)
        let mapped = UnifiedProviderMapping.item(xtreamItem, providerID: xtreamSource)
        try expect(mapped?.availability.first?.providerItemID == xtreamItemID,
                   "unified mapping must retain the exact Xtream provider item ID")
        try expect(mapped?.availability.first?.progress?.positionSeconds == 2.5,
                   "reported provider progress should be mapped without changing its ownership")
        try expect(mapped?.availability.first?.isPlayable == true,
                   "movies should remain playable through their original provider")

        let epMissing = item("Pilot", provider: one, key: "e1", tmdb: nil, year: nil, kind: .episode)
        let epComplete = item("Pilot", provider: one, key: "e2", tmdb: nil, year: nil, kind: .episode,
                              episode: UnifiedEpisodeIdentity(parentSeriesID: "series:tvdb:7", seasonNumber: 1, episodeNumber: 1))
        let epAlternate = item("Pilot", provider: two, key: "episode-99", tmdb: nil, year: nil, kind: .episode,
                               episode: UnifiedEpisodeIdentity(parentSeriesID: "series:tvdb:7", seasonNumber: 1, episodeNumber: 1))
        let mergedEpisodes = UnifiedLibraryIdentity.reconcile([epComplete, epAlternate])
        try expect(mergedEpisodes.count == 1 && mergedEpisodes[0].availability.count == 2, "episodes should merge only by matched parent and season/episode tuple")
        try expect(mergedEpisodes[0].id == epComplete.id, "episode canonical identity should remain stable")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("unified-library-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let index = UnifiedLibraryIndex(directory: root)
        await index.register(FixtureUnifiedSource(providerID: one, records: [a, collisionA, epMissing, epComplete]))
        await index.register(FixtureUnifiedSource(providerID: two, records: [b, collisionB]))
        _ = try await index.refresh(providerID: one, kind: .movie)
        _ = try await index.refresh(providerID: two, kind: .movie)
        _ = try await index.refresh(providerID: one, kind: .episode)
        let firstPage = try await index.query(UnifiedLibraryQuery(kind: .movie, offset: 0, limit: 1))
        try expect(firstPage.items.count == 1 && firstPage.nextOffset != nil, "bounded paging should return a continuation")
        let secondPage = try await index.query(UnifiedLibraryQuery(kind: .movie, offset: 1, limit: 1))
        try expect(secondPage.items.count == 1, "second bounded page should be available")
        let episodePage = try await index.query(UnifiedLibraryQuery(kind: .episode, limit: 10))
        try expect(episodePage.items.count == 1 && episodePage.items[0].episode != nil, "episodes without parent+season+number must be omitted")
        let filtered = try await index.query(UnifiedLibraryQuery(kind: .movie, providerID: two, limit: 10))
        try expect(filtered.items.allSatisfy { $0.availability.contains(where: { $0.providerID == two }) }, "provider filter should limit availability")
        let reused = try await index.refresh(providerID: one, kind: .movie)
        try expect(reused?.importedRecords == 0, "tab/query reuse must not repeat provider imports")
        // A new app process must see its existing disk snapshot as soon as the restored
        // provider is registered, without waiting for a network import.
        let restoredIndex = UnifiedLibraryIndex(directory: root)
        await restoredIndex.register(FixtureUnifiedSource(providerID: one, records: []))
        let hydrated = try await restoredIndex.query(UnifiedLibraryQuery(kind: .movie, limit: 10))
        try expect(hydrated.items.count == 2, "restored provider should hydrate its saved movie catalog")
        let search = try await restoredIndex.query(UnifiedLibraryQuery(kind: .movie, searchText: "café", limit: 10))
        try expect(search.items.count == 1, "search should read the same hydrated catalog as browsing")
        await restoredIndex.register(FixtureUnifiedSource(providerID: one, records: [], catalogScope: "new-account"))
        let changedAccount = try await restoredIndex.universalHomeCatalog()
        try expect(changedAccount.isEmpty, "a reused connection ID cannot hydrate a different account's catalog")
        let coldHome = await restoredIndex.homeSnapshot(profile: "alpha", scope: "sources")
        try expect(coldHome == nil, "first launch has no Home snapshot")
        try await restoredIndex.saveHomeSnapshot(.init(scope: "sources", rows: [.recentMovies: [a]],
            streaming: [:], region: nil, savedAt: .now), profile: "alpha")
        let warmIndex = UnifiedLibraryIndex(directory: root)
        let warmHome = await warmIndex.homeSnapshot(profile: "alpha", scope: "sources")
        let otherHome = await warmIndex.homeSnapshot(profile: "beta", scope: "sources")
        try expect(warmHome?.rows[.recentMovies] == [a] && otherHome == nil,
            "Home can restore without registered sources and cannot cross profiles")
        await warmIndex.invalidateHomeSnapshot(profile: "alpha", unlessScope: "sources-after-disconnect")
        let invalidated = await warmIndex.homeSnapshot(profile: "alpha", scope: "sources")
        try expect(invalidated == nil, "a changed provider scope invalidates the old snapshot")
        await index.unregister(providerID: two)
        let afterDisconnect = try await index.query(UnifiedLibraryQuery(kind: .movie, limit: 10))
        try expect(afterDisconnect.items
            .allSatisfy { !$0.availability.contains(where: { $0.providerID == two }) },
                   "disconnected providers must be excluded from live unified queries")

        let defaults = UserDefaults(suiteName: "UnifiedLibraryTests-\(UUID().uuidString)")!
        let storage = UserDefaultsUnifiedSourcePreferenceStorage(defaults: defaults)
        var preferences = storage.load()
        try expect(preferences.mode == .smartAuto, "new installs should default to Smart Auto")
        preferences.mode = .preferred; preferences.preferredProviderID = one; preferences.fallbackProviderID = two
        storage.save(preferences)
        let loaded = storage.load()
        try expect(loaded == preferences, "mode, preferred, fallback and priority should persist")

        let playableA = availability(provider: one, key: "a", height: nil, directPlay: nil, bytes: nil)
        let playableB = availability(provider: two, key: "b", height: 1080, directPlay: true, bytes: 500_000_000)
        let smart = UnifiedSourcePreferences()
        guard case let .selected(selected, _) = UnifiedSourceSelectionPolicy.decide(among: [playableA, playableB], preferences: smart) else { throw TestFailure("Smart Auto must choose a playable candidate") }
        try expect(selected.providerID == two, "known quality/capability evidence should score; missing data remains neutral")
        var ask = smart; ask.mode = .ask
        guard case let .ask(options)? = UnifiedSourceSelectionPolicy.decide(among: [playableA, playableB], preferences: ask) else { throw TestFailure("Ask mode should return choices") }
        try expect(options.count == 2, "Ask mode should expose all playable sources")
        try expect(UnifiedSourceSelectionPolicy.manualOverride(providerID: one, among: [playableA, playableB])?.providerID == one, "manual override should resolve only the requested attempt")
        try expect(UnifiedSourceSelectionPolicy.fallback(afterFailedProvider: one, among: [playableA, playableB], preferences: preferences)?.providerID == two, "persisted fallback choice should be honored after a failed attempt")
        var noFallback = preferences
        noFallback.mode = .preferred
        noFallback.preferredProviderID = UnifiedProviderID("missing-provider")
        noFallback.allowsFallback = false
        if case let .preferredUnavailable(providerID, manualChoices)? = UnifiedSourceSelectionPolicy.decide(among: [playableA, playableB], preferences: noFallback) {
            try expect(providerID == noFallback.preferredProviderID && manualChoices.count == 2,
                       "disabled fallback must explain unavailability and preserve manual choices")
        } else { throw TestFailure("disabled preferred fallback should not silently select another source") }
        try expect(UnifiedSourceSelectionPolicy.fallback(afterFailedProvider: one, among: [playableA, playableB], preferences: noFallback) == nil,
                   "disabled fallback must not retry another provider")
        try expect(UnifiedSourceSelectionPolicy.decide(among: [UnifiedAvailability(providerID: one, providerItemID: "x", isPlayable: false, progress: nil)], preferences: smart) == nil, "unplayable source must never be selected")
        print("Unified library identity, paging, persistence and source selection passed")
    }

    private static func item(_ title: String, provider: UnifiedProviderID, key: String, tmdb: String?, year: Int?, kind: UnifiedMediaKind = .movie, episode: UnifiedEpisodeIdentity? = nil) -> UnifiedLibraryItem {
        UnifiedLibraryItem(id: UnifiedLibraryIdentity.stableID(kind: kind, externalIDs: UnifiedExternalIDs(tmdb: tmdb), title: title, year: year, episode: episode, fallback: "\(provider):\(key)"), title: title, year: year, kind: kind, externalIDs: UnifiedExternalIDs(tmdb: tmdb), episode: episode, availability: [UnifiedAvailability(providerID: provider, providerItemID: key, isPlayable: true, progress: UnifiedPlaybackProgress(positionSeconds: 12, isPlayed: false), quality: nil, compatibility: nil, dataCost: nil)])
    }
    private static func availability(provider: UnifiedProviderID, key: String, height: Int?, directPlay: Bool?, bytes: Int64?) -> UnifiedAvailability {
        UnifiedAvailability(providerID: provider, providerItemID: key, isPlayable: true, progress: nil, quality: UnifiedQuality(height: height, bitrate: nil), compatibility: UnifiedCompatibility(directPlay: directPlay), dataCost: UnifiedDataCost(estimatedBytes: bytes))
    }
    private static func expect(_ value: @autoclosure () -> Bool, _ message: String) throws { if !value() { throw TestFailure(message) } }
}

private struct TestFailure: Error, CustomStringConvertible { let description: String; init(_ description: String) { self.description = description } }
