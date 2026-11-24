import Foundation

protocol UnifiedLibraryProviderSource: Sendable {
    var providerID: UnifiedProviderID { get }
    var catalogScope: String? { get }
    var catalogRevision: Int { get }
    /// Pages are returned in stable `(normalized title, year, kind, provider item ID)` order.
    /// Queries can then merge bounded prefixes from multiple disk snapshots without a whole-
    /// catalog in-memory sort. Page requests are provider-native and independent of tab lifecycle.
    func page(kind: UnifiedMediaKind, offset: Int, limit: Int) async throws -> UnifiedLibraryPage
}

extension UnifiedLibraryProviderSource {
    var catalogScope: String? { nil }
    var catalogRevision: Int { 0 }
}

struct UnifiedLibraryRefreshResult: Sendable {
    var importedRecords: Int
    var providerID: UnifiedProviderID
    var kind: UnifiedMediaKind
    var replacedSnapshot: Bool = false
}

enum UnifiedLibraryIndexError: Error, Equatable {
    case providerPageDidNotAdvance
    case providerDisconnected
}

/// Per-provider JSONL snapshots avoid a tens-of-thousands-item in-memory catalog. Import is an
/// explicit operation (or can be requested once after connect); querying never re-imports.
actor UnifiedLibraryIndex {
    private let directory: URL
    private var sources: [UnifiedProviderID: any UnifiedLibraryProviderSource] = [:]
    private var sourceGeneration: [UnifiedProviderID: UInt64] = [:]
    private var importsInFlight = Set<String>()
    private let pageSize = 250
    private var movieSnapshot: [UnifiedLibraryItem]?
    private var metadataSnapshot: HomeMetadataIndex?
    private var seriesSnapshot: [UnifiedLibraryItem]?
    private var seriesDiscoverySnapshot: MoviesDiscovery?
    private var seriesResults: (query: MoviesBrowseQuery, items: [UnifiedLibraryItem], genres: [String])?
    private var movieDiscoverySnapshot: MoviesDiscovery?
    private var movieResumeRecords: [UnifiedLibraryItem]?
    private var movieResults: (query: MoviesBrowseQuery, items: [UnifiedLibraryItem], genres: [String])?

    init(directory: URL) { self.directory = directory }

    func homeSnapshot(profile: String, scope: String) -> UniversalHomeSnapshot? {
        UniversalHomeSnapshot.read(from: homeSnapshotURL(profile), scope: scope)
    }

    func saveHomeSnapshot(_ value: UniversalHomeSnapshot, profile: String) throws {
        try Task.checkCancellation()
        try value.write(to: homeSnapshotURL(profile))
    }

    func invalidateHomeSnapshot(profile: String, unlessScope scope: String) {
        let url = homeSnapshotURL(profile)
        if UniversalHomeSnapshot.read(from: url, scope: scope) == nil {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func homeSnapshotURL(_ profile: String) -> URL {
        let safe = Data(profile.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_")
        return directory.appendingPathComponent("home-v1-\(safe).json")
    }

    func register(_ source: any UnifiedLibraryProviderSource) {
        invalidateMovies()
        invalidateSeries()
        sources[source.providerID] = source
        sourceGeneration[source.providerID, default: 0] &+= 1
    }

    /// Removes a disconnected provider from live queries while retaining its disk snapshot for a
    /// later reconnect. Callers must re-register the provider before its snapshot is visible again.
    func unregister(providerID: UnifiedProviderID) {
        invalidateMovies()
        invalidateSeries()
        sources[providerID] = nil
        sourceGeneration[providerID, default: 0] &+= 1
    }

    func hasIndex(providerID: UnifiedProviderID, kind: UnifiedMediaKind) -> Bool {
        FileManager.default.fileExists(atPath: fileURL(providerID: providerID, kind: kind).path)
    }

    /// Refresh only on explicit invalidation/connect or provider sync. A valid existing index is
    /// reused by default, preventing full imports on tab switches.
    func refresh(providerID: UnifiedProviderID, kind: UnifiedMediaKind, force: Bool = false) async throws -> UnifiedLibraryRefreshResult? {
        guard let source = sources[providerID] else { return nil }
        let generation = sourceGeneration[providerID, default: 0]
        let destination = fileURL(providerID: providerID, kind: kind)
        let revisionMarker = destination.appendingPathExtension("schema-\(source.catalogRevision)")
        if !force && FileManager.default.fileExists(atPath: destination.path) &&
            (source.catalogRevision == 0 || FileManager.default.fileExists(atPath: revisionMarker.path)) {
            return UnifiedLibraryRefreshResult(importedRecords: 0, providerID: providerID, kind: kind)
        }
        let key = "\(providerID.rawValue)|\(kind.rawValue)"
        guard importsInFlight.insert(key).inserted else { return nil }
        defer { importsInFlight.remove(key) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let temporary = destination.appendingPathExtension("partial")
        try? FileManager.default.removeItem(at: temporary)
        defer { try? FileManager.default.removeItem(at: temporary) }
        FileManager.default.createFile(atPath: temporary.path, contents: nil)
        let handle = try FileHandle(forWritingTo: temporary)
        defer { try? handle.close() }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var offset = 0, count = 0, tmdb = 0, imdb = 0
        while true {
            try Task.checkCancellation()
            let page = try await source.page(kind: kind, offset: offset, limit: pageSize)
            for var item in page.items {
                guard item.kind == kind else { continue }
                if item.kind == .episode && item.episode == nil { continue }
                item.id = UnifiedLibraryIdentity.stableID(kind: item.kind, externalIDs: item.externalIDs, title: item.title, year: item.year, episode: item.episode, fallback: "\(providerID.rawValue):\(item.availability.first?.providerItemID ?? item.id)")
                guard let data = try? encoder.encode(item) else { continue }
                try handle.write(contentsOf: data); try handle.write(contentsOf: Data([0x0a])); count += 1
                if item.externalIDs.tmdb.flatMap(Int.init).map({ $0 > 0 }) == true { tmdb += 1 }
                if item.externalIDs.imdb != nil { imdb += 1 }
            }
            guard let nextOffset = page.nextOffset else { break }
            guard nextOffset > offset, !page.items.isEmpty else { throw UnifiedLibraryIndexError.providerPageDidNotAdvance }
            offset = nextOffset
        }
        try handle.synchronize(); try handle.close()
        guard sourceGeneration[providerID, default: 0] == generation,
              sources[providerID] != nil else { throw UnifiedLibraryIndexError.providerDisconnected }
        if FileManager.default.fileExists(atPath: destination.path) { _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary) }
        else { try FileManager.default.moveItem(at: temporary, to: destination) }
        if source.catalogRevision > 0 { try? Data().write(to: revisionMarker, options: .atomic) }
        if kind == .movie { invalidateMovies() }
        if kind == .series { invalidateSeries() }
        let provider = providerID.rawValue.hasPrefix("silo-native:") ? "native-silo" :
            providerID.rawValue.hasPrefix("xtream:") ? "xtream" : "media-server"
        ArtworkDiagnostics.record(.providers, "catalog-import provider=\(provider) medium=\(kind.rawValue) schema=\(source.catalogRevision) total=\(count) tmdb=\(tmdb) imdb=\(imdb)")
        return UnifiedLibraryRefreshResult(importedRecords: count, providerID: providerID, kind: kind, replacedSnapshot: true)
    }

    /// Movies needs catalog-wide sort/facets and identity reconciliation before paging. Cache
    /// just the current browse scope, never artwork or credentials, until an index changes.
    func movies(_ query: MoviesBrowseQuery, offset: Int, limit: Int) throws -> MoviesBrowsePage {
        try Task.checkCancellation()
        if let movieResults, movieResults.query == query {
            return MoviesBrowseQuery.page(movieResults.items, genres: movieResults.genres, offset: offset, limit: limit)
        }
        let records = try query.shelf == .resume ? (movieResumeRecords ?? movieRecords()) : movieRecords()
        let (items, genres) = query.results(records)
        try Task.checkCancellation()
        movieResults = (query, items, genres)
        return MoviesBrowseQuery.page(items, genres: genres, offset: offset, limit: limit)
    }

    func movieCount() throws -> Int { try movieRecords().count }

    func universalHomeCatalog() throws -> [UnifiedLibraryItem] {
        try movieRecords() + seriesRecords()
    }

    func homeMetadataIndex() throws -> HomeMetadataIndex {
        if let metadataSnapshot { return metadataSnapshot }
        let built = try HomeMetadataIndex(universalHomeCatalog())
        metadataSnapshot = built
        return built
    }

    func series(_ query: MoviesBrowseQuery, offset: Int, limit: Int) throws -> MoviesBrowsePage {
        try Task.checkCancellation()
        if let seriesResults, seriesResults.query == query {
            return MoviesBrowseQuery.page(seriesResults.items, genres: seriesResults.genres, offset: offset, limit: limit)
        }
        let result = try query.results(seriesRecords())
        try Task.checkCancellation()
        seriesResults = (query, result.items, result.genres)
        return MoviesBrowseQuery.page(result.items, genres: result.genres, offset: offset, limit: limit)
    }

    func seriesDiscovery() throws -> MoviesDiscovery {
        if let seriesDiscoverySnapshot { return seriesDiscoverySnapshot }
        let result = try SeriesLibraryPolicy.discovery(seriesRecords())
        try Task.checkCancellation()
        seriesDiscoverySnapshot = result
        return result
    }

    func seriesMatching(_ sourceIDs: Set<String>) throws -> [String: UnifiedLibraryItem] {
        guard !sourceIDs.isEmpty else { return [:] }
        var matches: [String: UnifiedLibraryItem] = [:]
        for item in try seriesRecords() {
            for source in item.availability where sourceIDs.contains(source.id) { matches[source.id] = item }
        }
        return matches
    }

    func cachedSeriesMatching(_ sourceIDs: Set<String>) -> [String: UnifiedLibraryItem] {
        guard !sourceIDs.isEmpty, let seriesSnapshot else { return [:] }
        var matches: [String: UnifiedLibraryItem] = [:]
        for item in seriesSnapshot {
            for source in item.availability where sourceIDs.contains(source.id) { matches[source.id] = item }
        }
        return matches
    }

    private func invalidateSeries() {
        metadataSnapshot = nil
        seriesSnapshot = nil
        seriesDiscoverySnapshot = nil
        seriesResults = nil
    }

    private func seriesRecords() throws -> [UnifiedLibraryItem] {
        try Task.checkCancellation()
        if let seriesSnapshot { return seriesSnapshot }
        var records: [UnifiedLibraryItem] = []
        for provider in sources.keys.sorted(by: { $0.rawValue < $1.rawValue }) {
            let url = fileURL(providerID: provider, kind: .series)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            records += try readWindow(url, count: .max, search: nil, cancellable: true).items
        }
        let reconciled = MoviesBrowseQuery.reconcile(records)
        try Task.checkCancellation()
        seriesSnapshot = reconciled
        return reconciled
    }

    func movieDiscovery() throws -> MoviesDiscovery {
        if let movieDiscoverySnapshot { return movieDiscoverySnapshot }
        let result = try MoviesBrowseQuery.discovery(movieRecords(), resumeRecords: movieResumeRecords)
        try Task.checkCancellation()
        movieDiscoverySnapshot = result
        return result
    }

    func updateMovieResume(_ live: [UnifiedProviderID: [String: UnifiedPlaybackProgress]]) throws -> MoviesDiscovery {
        let records = try movieRecords()
        let active = live.filter { sources[$0.key] != nil }
        movieResumeRecords = MoviesBrowseQuery.resumed(records, live: active)
        if movieResults?.query.shelf == .resume { movieResults = nil }
        let cached = try movieDiscovery()
        let query = MoviesBrowseQuery(shelf: .resume)
        let nonResume = cached.shelves.filter { $0.query.shelf != .resume }
        let preview = Array((movieResumeRecords ?? []).prefix(16))
        let shelves = preview.isEmpty ? nonResume : [MoviesShelf(title: "Continue Watching", query: query, items: preview)] + nonResume
        let updated = MoviesDiscovery(totalCount: cached.totalCount, shelves: shelves)
        movieDiscoverySnapshot = updated
        return updated
    }

    private func invalidateMovies() {
        metadataSnapshot = nil
        movieSnapshot = nil
        movieDiscoverySnapshot = nil
        movieResumeRecords = nil
        movieResults = nil
    }

    private func movieRecords() throws -> [UnifiedLibraryItem] {
        try Task.checkCancellation()
        if let movieSnapshot { return movieSnapshot }
        var raw: [UnifiedLibraryItem] = []
        for provider in sources.keys.sorted(by: { $0.rawValue < $1.rawValue }) {
            try Task.checkCancellation()
            let url = fileURL(providerID: provider, kind: .movie)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            raw += try readWindow(url, count: .max, search: nil, cancellable: true).items
        }
        let records = MoviesBrowseQuery.reconcile(raw.filter { $0.availability.contains(where: \.isPlayable) })
        movieSnapshot = records
        return records
    }

    /// Reads only bounded provider windows. Results merge provider availability without exposing
    /// whole-catalog arrays; callers can apply provider filters without triggering import work.
    func query(_ query: UnifiedLibraryQuery) throws -> UnifiedLibraryPage {
        let selectedSources = sources.keys.sorted { $0.rawValue < $1.rawValue }.filter { query.providerID == nil || query.providerID == $0 }
        let kind = query.kind
        let search = query.searchText.map(UnifiedLibraryIdentity.normalize).flatMap { $0.isEmpty ? nil : $0 }
        let target = query.offset > Int.max - query.limit ? Int.max : query.offset + query.limit
        var window = max(1, target)
        var merged: [UnifiedLibraryItem] = []
        while true {
            var candidates: [UnifiedLibraryItem] = []
            var anySourceHasMore = false
            for providerID in selectedSources {
                let kinds = kind.map { [$0] } ?? [.movie, .series, .episode]
                for mediaKind in kinds {
                    let url = fileURL(providerID: providerID, kind: mediaKind)
                    guard FileManager.default.fileExists(atPath: url.path) else { continue }
                    let page = try readWindow(url, count: window, search: search)
                    candidates.append(contentsOf: page.items)
                    anySourceHasMore = anySourceHasMore || page.hasMore
                }
            }
            merged = UnifiedLibraryIdentity.reconcile(candidates)
            // Multiple providers may have identical leading catalog windows. Expand only until
            // the requested canonical page has a look-ahead item or every source is exhausted.
            guard merged.count <= target, anySourceHasMore, window < Int.max / 2 else { break }
            window *= 2
        }
        let items = Array(merged.dropFirst(query.offset).prefix(query.limit))
        let hasMore = query.offset < merged.count && merged.count - query.offset > items.count
        let next = hasMore ? query.offset + items.count : nil
        return UnifiedLibraryPage(items: items, totalCount: nil, nextOffset: next)
    }

    private func readWindow(_ url: URL, count: Int, search: String?, cancellable: Bool = false) throws -> (items: [UnifiedLibraryItem], hasMore: Bool) {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var results: [UnifiedLibraryItem] = []
        var hasMore = false
        var line = Data()
        let decoder = JSONDecoder()
        // Stream records so even a large provider catalog does not become a second in-memory array.
        func accept(_ line: Data) -> Bool {
            guard let item = try? decoder.decode(UnifiedLibraryItem.self, from: line),
                  search == nil || item.normalizedTitle.contains(search!) else { return false }
            if results.count < count { results.append(item) }
            else { hasMore = true; return true }
            return false
        }
        while let chunk = try handle.read(upToCount: 64 * 1024), !chunk.isEmpty {
            if cancellable { try Task.checkCancellation() }
            for byte in chunk {
                if byte == 0x0a {
                    let reachedLookahead = accept(line)
                    line.removeAll(keepingCapacity: true)
                    if reachedLookahead { return (results, hasMore) }
                } else { line.append(byte) }
            }
        }
        if !line.isEmpty { _ = accept(line) }
        return (results, hasMore)
    }

    private func fileURL(providerID: UnifiedProviderID, kind: UnifiedMediaKind) -> URL {
        let safe = Data(providerID.rawValue.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "+", with: "-")
        let scope = sources[providerID]?.catalogScope.map { "-\($0)" } ?? ""
        return directory.appendingPathComponent("unified-\(safe)\(scope)-\(kind.rawValue).jsonl")
    }
}
