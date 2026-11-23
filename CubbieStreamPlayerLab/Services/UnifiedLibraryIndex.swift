import Foundation

protocol UnifiedLibraryProviderSource: Sendable {
    var providerID: UnifiedProviderID { get }
    /// Page requests are independent of UI tab lifecycle. Offsets and limits are provider-native.
    func page(kind: UnifiedMediaKind, offset: Int, limit: Int) async throws -> UnifiedLibraryPage
}

struct UnifiedLibraryRefreshResult: Sendable {
    var importedRecords: Int
    var providerID: UnifiedProviderID
    var kind: UnifiedMediaKind
}

/// Per-provider JSONL snapshots avoid a tens-of-thousands-item in-memory catalog. Import is an
/// explicit operation (or can be requested once after connect); querying never re-imports.
actor UnifiedLibraryIndex {
    private let directory: URL
    private var sources: [UnifiedProviderID: any UnifiedLibraryProviderSource] = [:]
    private var importsInFlight = Set<String>()
    private let pageSize = 250

    init(directory: URL) { self.directory = directory }

    func register(_ source: any UnifiedLibraryProviderSource) { sources[source.providerID] = source }

    func hasIndex(providerID: UnifiedProviderID, kind: UnifiedMediaKind) -> Bool {
        FileManager.default.fileExists(atPath: fileURL(providerID: providerID, kind: kind).path)
    }

    /// Refresh only on explicit invalidation/connect or provider sync. A valid existing index is
    /// reused by default, preventing full imports on tab switches.
    func refresh(providerID: UnifiedProviderID, kind: UnifiedMediaKind, force: Bool = false) async throws -> UnifiedLibraryRefreshResult? {
        guard let source = sources[providerID] else { return nil }
        let destination = fileURL(providerID: providerID, kind: kind)
        if !force && FileManager.default.fileExists(atPath: destination.path) {
            return UnifiedLibraryRefreshResult(importedRecords: 0, providerID: providerID, kind: kind)
        }
        let key = "\(providerID.rawValue)|\(kind.rawValue)"
        guard importsInFlight.insert(key).inserted else { return nil }
        defer { importsInFlight.remove(key) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let temporary = destination.appendingPathExtension("partial")
        try? FileManager.default.removeItem(at: temporary)
        FileManager.default.createFile(atPath: temporary.path, contents: nil)
        let handle = try FileHandle(forWritingTo: temporary)
        defer { try? handle.close() }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var offset = 0, count = 0
        while true {
            try Task.checkCancellation()
            let page = try await source.page(kind: kind, offset: offset, limit: pageSize)
            for var item in page.items {
                guard item.kind == kind else { continue }
                if item.kind == .episode && item.episode == nil { continue }
                item.id = UnifiedLibraryIdentity.stableID(kind: item.kind, externalIDs: item.externalIDs, title: item.title, year: item.year, episode: item.episode, fallback: "\(providerID.rawValue):\(item.availability.first?.providerItemID ?? item.id)")
                guard let data = try? encoder.encode(item) else { continue }
                try handle.write(contentsOf: data); try handle.write(contentsOf: Data([0x0a])); count += 1
            }
            offset += page.items.count
            if page.items.isEmpty || page.nextOffset == nil { break }
        }
        try handle.synchronize(); try handle.close()
        if FileManager.default.fileExists(atPath: destination.path) { _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary) }
        else { try FileManager.default.moveItem(at: temporary, to: destination) }
        return UnifiedLibraryRefreshResult(importedRecords: count, providerID: providerID, kind: kind)
    }

    /// Reads only bounded provider windows. Results merge provider availability without exposing
    /// whole-catalog arrays; callers can apply provider filters without triggering import work.
    func query(_ query: UnifiedLibraryQuery) throws -> UnifiedLibraryPage {
        let selectedSources = sources.keys.sorted { $0.rawValue < $1.rawValue }.filter { query.providerID == nil || query.providerID == $0 }
        let kind = query.kind
        let search = query.searchText.map(UnifiedLibraryIdentity.normalize).flatMap { $0.isEmpty ? nil : $0 }
        let window = query.offset > Int.max - query.limit - 50 ? Int.max : query.offset + query.limit + 50
        var candidates: [UnifiedLibraryItem] = []
        for providerID in selectedSources {
            let kinds = kind.map { [$0] } ?? [.movie, .series, .episode]
            for mediaKind in kinds {
                let url = fileURL(providerID: providerID, kind: mediaKind)
                guard FileManager.default.fileExists(atPath: url.path) else { continue }
                let records = try readWindow(url, count: window, search: search)
                candidates.append(contentsOf: records)
            }
        }
        let merged = UnifiedLibraryIdentity.reconcile(candidates)
        let items = Array(merged.dropFirst(query.offset).prefix(query.limit))
        let hasMore = query.offset < merged.count && merged.count - query.offset > items.count
        let next = hasMore ? query.offset + items.count : nil
        return UnifiedLibraryPage(items: items, totalCount: nil, nextOffset: next)
    }

    private func readWindow(_ url: URL, count: Int, search: String?) throws -> [UnifiedLibraryItem] {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var results: [UnifiedLibraryItem] = []
        var line = Data()
        let decoder = JSONDecoder()
        // Stream records so even a large provider catalog does not become a second in-memory array.
        while results.count < count, let chunk = try handle.read(upToCount: 64 * 1024), !chunk.isEmpty {
            for byte in chunk {
                if byte == 0x0a {
                    if let item = try? decoder.decode(UnifiedLibraryItem.self, from: line),
                       search == nil || item.normalizedTitle.contains(search!) { results.append(item) }
                    line.removeAll(keepingCapacity: true)
                    if results.count >= count { break }
                } else { line.append(byte) }
            }
        }
        if results.count < count, !line.isEmpty,
           let item = try? decoder.decode(UnifiedLibraryItem.self, from: line),
           search == nil || item.normalizedTitle.contains(search!) { results.append(item) }
        return results
    }

    private func fileURL(providerID: UnifiedProviderID, kind: UnifiedMediaKind) -> URL {
        let safe = Data(providerID.rawValue.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "+", with: "-")
        return directory.appendingPathComponent("unified-\(safe)-\(kind.rawValue).jsonl")
    }
}
