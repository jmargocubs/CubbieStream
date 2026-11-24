import Foundation
import CoreFoundation

// Kyro X Xtream VOD catalog (Workstream A, Build 3). Original Kyro X code.
// Before Build 3 the Movies/Series stages only downloaded `get_vod_streams` / `get_series` and
// counted entries; nothing was browsable. This keeps a slim, bounded on-disk index per provider and
// kind and exposes it as provider-neutral `MediaItem` pages (`MediaServerPage`). It is separate from
// the 40,000-entry live-channel catalog and never touches `IPTVChannel`.

enum IPTVVODKind: String, Sendable, CaseIterable {
    case movie, series
    var action: String { self == .movie ? "get_vod_streams" : "get_series" }
    var categoryAction: String { self == .movie ? "get_vod_categories" : "get_series_categories" }
    var mediaKind: MediaKind { self == .movie ? .movie : .series }
}

struct IPTVVODRecord: Codable, Hashable, Sendable {
    let id: Int
    let name: String
    let categoryID: String?
    let artwork: String?
    let rating: Double?
    let year: Int?
    let added: Int?
    let ext: String?
    let plot: String?
    let genre: String?
    var tmdbID: Int?
    var imdbID: String?
    var runtimeMinutes: Int? = nil
}

enum IPTVVODItemID {
    enum Part: String { case movie, series, episode }
    static let prefix = "iptv-vod:"

    static func make(providerID: UUID, part: Part, key: String) -> String {
        "\(prefix)\(providerID.uuidString):\(part.rawValue):\(key)"
    }

    static func parse(_ value: String) -> (providerID: UUID, part: Part, key: String)? {
        guard value.hasPrefix(prefix) else { return nil }
        let pieces = value.dropFirst(prefix.count).split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard pieces.count == 3, let provider = UUID(uuidString: String(pieces[0])),
              let part = Part(rawValue: String(pieces[1])), !pieces[2].isEmpty else { return nil }
        return (provider, part, String(pieces[2]))
    }
}

enum IPTVVODRecordParser {
    static func externalIDs(_ object: [String: Any]) -> (tmdb: Int?, imdb: String?) {
        let tmdb = ["tmdb_id", "tmdb", "tmdbId", "tmdbID"].compactMap { key -> Int? in
            if let number = object[key] as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
            guard let raw = string(object[key]), let value = Int(raw), value > 0 else { return nil }
            return value
        }.first
        let imdb = ["imdb_id", "imdb", "imdbId", "imdbID"].compactMap { key -> String? in
            guard let value = string(object[key])?.lowercased(),
                  value.range(of: "^tt[0-9]+$", options: .regularExpression) != nil else { return nil }
            return value
        }.first
        return (tmdb, imdb)
    }

    static func record(from data: Data, kind: IPTVVODKind) -> IPTVVODRecord? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let idKey = kind == .movie ? "stream_id" : "series_id"
        guard let id = int(object[idKey]), id > 0,
              let name = string(object["name"]) ?? string(object["title"]), !name.isEmpty else { return nil }
        let artwork = string(object[kind == .movie ? "stream_icon" : "cover"])
        var rating = double(object["rating"])
        if let value = rating, value <= 0 || value > 10 { rating = nil }
        let released = string(object["releaseDate"]) ?? string(object["releasedate"]) ?? string(object["year"])
        return IPTVVODRecord(
            id: id, name: name, categoryID: string(object["category_id"]),
            artwork: artwork.flatMap(IPTVXtream.webURL)?.absoluteString, rating: rating,
            year: released.flatMap(yearPrefix) ?? yearInTitle(name), added: int(object["added"]) ?? int(object["last_modified"]),
            ext: kind == .movie ? string(object["container_extension"]) : nil,
            plot: string(object["plot"]).map { String($0.prefix(400)) },
            genre: string(object["genre"]),
            tmdbID: externalIDs(object).tmdb, imdbID: externalIDs(object).imdb)
    }

    private static func yearPrefix(_ value: String) -> Int? {
        guard value.count >= 4, let year = Int(value.prefix(4)), (1888...2100).contains(year) else { return nil }
        return year
    }

    private static func yearInTitle(_ name: String) -> Int? {
        guard let open = name.lastIndex(of: "("), let close = name.lastIndex(of: ")"), open < close else { return nil }
        return yearPrefix(String(name[name.index(after: open)..<close]))
    }

    static func string(_ value: Any?) -> String? {
        switch value {
        case let text as String:
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        case let number as NSNumber: return number.stringValue
        default: return nil
        }
    }

    static func int(_ value: Any?) -> Int? {
        switch value {
        case let number as NSNumber: return number.intValue
        case let text as String: return Int(text.trimmingCharacters(in: .whitespaces))
        default: return nil
        }
    }

    static func double(_ value: Any?) -> Double? {
        switch value {
        case let number as NSNumber: return number.doubleValue
        case let text as String: return Double(text.trimmingCharacters(in: .whitespaces))
        default: return nil
        }
    }
}

struct IPTVVODBuildSummary: Codable, Equatable, Sendable {
    var metadataRevision: Int? = nil
    var tmdbCount: Int? = nil
    var imdbCount: Int? = nil
    var entries = 0
    var skippedInvalid = 0
    var duplicatesDropped = 0
    var oversizedSkipped = 0
    var hitEntryLimit = false
    /// False when the response was cut off; entries read before the cut were kept.
    var sourceComplete = true
}

/// One JSON-lines file per provider and kind. Offsets are built once per file revision, so a page
/// is a seek and a read of `limit` lines; filtered pages scan the file off the main actor.
final class IPTVVODStore: @unchecked Sendable {
    let fileURL: URL
    let categoriesURL: URL
    let summaryURL: URL
    private let lock = NSLock()
    private var offsets: [UInt64]?
    private var categoryCache: [String: String]?
    private struct IDs: Codable { var tmdb: Int?; var imdb: String?; var runtime: Int? = nil }
    private var metadataURL: URL { fileURL.appendingPathExtension("metadata.json") }

    var needsMetadataMigration: Bool { !exists || summary()?.metadataRevision != 1 }

    /// Small on-demand overlay, independent of the immutable catalog snapshot.
    @discardableResult
    func saveMetadata(id: Int, data: Data) throws -> Bool {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        let info = root["info"] as? [String: Any] ?? root
        let ids = IPTVVODRecordParser.externalIDs(info)
        let runtime = IPTVVODRecordParser.int(info["duration_secs"]).flatMap { (60...86400).contains($0) ? $0 / 60 : nil }
        guard ids.tmdb != nil || ids.imdb != nil || runtime != nil else { return false }
        lock.lock(); defer { lock.unlock() }
        var values = metadata()
        let old = values[String(id)]
        values[String(id)] = IDs(tmdb: ids.tmdb ?? old?.tmdb, imdb: ids.imdb ?? old?.imdb, runtime: runtime ?? old?.runtime)
        try JSONEncoder().encode(values).write(to: metadataURL, options: .atomic)
        return true
    }

    private func metadata() -> [String: IDs] {
        (try? Data(contentsOf: metadataURL)).flatMap { try? JSONDecoder().decode([String: IDs].self, from: $0) } ?? [:]
    }

    private func enriched(_ record: IPTVVODRecord, with values: [String: IDs]) -> IPTVVODRecord {
        var result = record
        result.tmdbID = result.tmdbID ?? values[String(record.id)]?.tmdb
        result.imdbID = result.imdbID ?? values[String(record.id)]?.imdb
        result.runtimeMinutes = result.runtimeMinutes ?? values[String(record.id)]?.runtime
        return result
    }

    init(directory: URL, providerID: UUID, kind: IPTVVODKind) {
        fileURL = directory.appendingPathComponent("vod-\(providerID.uuidString)-\(kind.rawValue).jsonl")
        categoriesURL = directory.appendingPathComponent("vod-\(providerID.uuidString)-\(kind.rawValue)-categories.json")
        summaryURL = directory.appendingPathComponent("vod-\(providerID.uuidString)-\(kind.rawValue)-summary.json")
    }

    var exists: Bool { FileManager.default.fileExists(atPath: fileURL.path) }

    func remove() {
        try? FileManager.default.removeItem(at: fileURL)
        try? FileManager.default.removeItem(at: categoriesURL)
        try? FileManager.default.removeItem(at: summaryURL)
        try? FileManager.default.removeItem(at: metadataURL)
        invalidate()
    }

    func invalidate() {
        lock.lock(); offsets = nil; categoryCache = nil; lock.unlock()
    }

    // MARK: Build

    /// Streams `source`, keeps at most `limit` valid unique slim entries, and replaces the index
    /// atomically. The index is not replaced when nothing valid was read.
    func build(from source: URL, kind: IPTVVODKind, limit: Int = IPTVCatalogLimits.maximumVODEntries) throws -> IPTVVODBuildSummary {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temp = fileURL.appendingPathExtension("tmp")
        defer { try? FileManager.default.removeItem(at: temp) }
        FileManager.default.createFile(atPath: temp.path, contents: nil)
        let out = try FileHandle(forWritingTo: temp)
        defer { try? out.close() }
        var summary = IPTVVODBuildSummary()
        summary.metadataRevision = 1
        summary.tmdbCount = 0; summary.imdbCount = 0
        var retained = metadata()
        if exists {
            try forEachRecord { record in
                if record.tmdbID != nil || record.imdbID != nil {
                    let overlay = retained[String(record.id)]
                    retained[String(record.id)] = IDs(tmdb: record.tmdbID ?? overlay?.tmdb,
                        imdb: record.imdbID ?? overlay?.imdb, runtime: record.runtimeMinutes ?? overlay?.runtime)
                }
            }
        }
        var seen = Set<Int>()
        var buffer = Data()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        do {
            let scan = try IPTVJSONArrayScanner.scan(fileURL: source) { element in
                guard !summary.hitEntryLimit else { return }
                guard let parsed = IPTVVODRecordParser.record(from: element, kind: kind) else {
                    summary.skippedInvalid += 1
                    return
                }
                let record = enriched(parsed, with: retained)
                guard seen.insert(record.id).inserted else { summary.duplicatesDropped += 1; return }
                if summary.entries >= limit { summary.hitEntryLimit = true; return }
                if let line = try? encoder.encode(record) {
                    buffer.append(line)
                    buffer.append(0x0A)
                    summary.entries += 1
                    if record.tmdbID != nil { summary.tmdbCount? += 1 }
                    if record.imdbID != nil { summary.imdbCount? += 1 }
                    if buffer.count >= 1 << 20 { try out.write(contentsOf: buffer); buffer.removeAll(keepingCapacity: true) }
                }
            }
            summary.oversizedSkipped = scan.oversizedSkipped
            summary.sourceComplete = scan.complete
            try out.write(contentsOf: buffer)
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
        guard summary.sourceComplete, !summary.hitEntryLimit,
              summary.entries > 0 || (!exists && summary.skippedInvalid == 0) else {
            try? FileManager.default.removeItem(at: temp)
            throw IPTVError.unsupportedResponse
        }
        try Task.checkCancellation()
        try out.synchronize()
        if exists { _ = try FileManager.default.replaceItemAt(fileURL, withItemAt: temp) }
        else { try FileManager.default.moveItem(at: temp, to: fileURL) }
        invalidate()
        return summary
    }

    func saveCategories(_ names: [String: String]) {
        try? FileManager.default.createDirectory(at: categoriesURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(names).write(to: categoriesURL, options: .atomic)
        lock.lock(); categoryCache = nil; lock.unlock()
    }

    func saveSummary(_ summary: IPTVVODBuildSummary) {
        try? JSONEncoder().encode(summary).write(to: summaryURL, options: .atomic)
    }

    func summary() -> IPTVVODBuildSummary? {
        guard let data = try? Data(contentsOf: summaryURL) else { return nil }
        return try? JSONDecoder().decode(IPTVVODBuildSummary.self, from: data)
    }

    func categories() -> [String: String] {
        lock.lock(); defer { lock.unlock() }
        if let categoryCache { return categoryCache }
        let value = (try? Data(contentsOf: categoriesURL)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        categoryCache = value
        return value
    }

    // MARK: Read

    /// Probe only: read a bounded prefix without building the catalog-wide offset index.
    func metadataProbeSample() throws -> [IPTVVODRecord] {
        guard exists else { return [] }
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: 256 * 1024) ?? Data()
        let lines = data.split(separator: 0x0A)
        let complete = data.last == 0x0A ? lines[...] : lines.dropLast()
        let decoder = JSONDecoder()
        let records = complete.prefix(24).compactMap { try? decoder.decode(IPTVVODRecord.self, from: Data($0)) }
        var categories = Set<String>()
        let diverse = records.filter { row in row.categoryID.map { categories.insert($0).inserted } ?? false }
        let preferred = Set(diverse.map(\.id))
        return Array((diverse + records.filter { !preferred.contains($0.id) }).prefix(3))
    }

    private func lineOffsets() throws -> [UInt64] {
        lock.lock()
        if let offsets { lock.unlock(); return offsets }
        lock.unlock()
        var result: [UInt64] = []
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var position: UInt64 = 0
        var lineStart: UInt64 = 0
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            if Task.isCancelled { throw CancellationError() }
            for byte in chunk {
                position += 1
                if byte == 0x0A { result.append(lineStart); lineStart = position }
            }
        }
        result.append(position) // sentinel: end of the last line
        lock.lock(); offsets = result; lock.unlock()
        return result
    }

    func count() throws -> Int {
        guard exists else { return 0 }
        return max(0, try lineOffsets().count - 1)
    }

    /// Unfiltered pages seek; filtered pages scan. `total` is the filtered match count.
    func page(startIndex: Int, limit: Int, query: String? = nil, categoryID: String? = nil) throws
        -> (records: [IPTVVODRecord], total: Int) {
        guard exists, limit > 0, startIndex >= 0 else { return ([], 0) }
        let decoder = JSONDecoder()
        let needle = query?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyVOD
        if needle == nil, categoryID == nil {
            let offsets = try lineOffsets()
            let total = offsets.count - 1
            guard startIndex < total else { return ([], total) }
            let end = min(total, startIndex + limit)
            let handle = try FileHandle(forReadingFrom: fileURL)
            defer { try? handle.close() }
            try handle.seek(toOffset: offsets[startIndex])
            let data = try handle.read(upToCount: Int(offsets[end] - offsets[startIndex])) ?? Data()
            let records = data.split(separator: 0x0A).compactMap { try? decoder.decode(IPTVVODRecord.self, from: Data($0)) }
            let overlay = metadata()
            return (records.map { enriched($0, with: overlay) }, total)
        }
        var matches: [IPTVVODRecord] = []
        var total = 0
        try forEachRecord { record in
            if let categoryID, record.categoryID != categoryID { return }
            if let needle,
               record.name.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) == nil { return }
            if total >= startIndex, matches.count < limit { matches.append(record) }
            total += 1
        }
        let overlay = metadata()
        return (matches.map { enriched($0, with: overlay) }, total)
    }

    func record(id: Int) throws -> IPTVVODRecord? {
        guard exists else { return nil }
        let needle = Data("\"id\":\(id),".utf8)
        let decoder = JSONDecoder()
        var found: IPTVVODRecord?
        try forEachLine { line in
            guard found == nil, line.range(of: needle) != nil,
                  let record = try? decoder.decode(IPTVVODRecord.self, from: line), record.id == id else { return }
            found = record
        }
        return found.map { enriched($0, with: metadata()) }
    }

    private func forEachRecord(_ body: (IPTVVODRecord) -> Void) throws {
        let decoder = JSONDecoder()
        try forEachLine { if let record = try? decoder.decode(IPTVVODRecord.self, from: $0) { body(record) } }
    }

    private func forEachLine(_ body: (Data) throws -> Void) throws {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var carry = Data()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            if Task.isCancelled { throw CancellationError() }
            carry.append(chunk)
            while let newline = carry.firstIndex(of: 0x0A) {
                try body(carry[carry.startIndex..<newline])
                carry.removeSubrange(carry.startIndex...newline)
            }
        }
        if !carry.isEmpty { try body(carry) }
    }
}

enum IPTVVODMapper {
    static func mediaItem(_ record: IPTVVODRecord, providerID: UUID, kind: IPTVVODKind, categoryName: String?) -> MediaItem {
        let part: IPTVVODItemID.Part = kind == .movie ? .movie : .series
        let date = record.added.map { Date(timeIntervalSince1970: TimeInterval($0)) }
            .map { ISO8601DateFormatter().string(from: $0) }
        let art = record.artwork.flatMap(URL.init(string:))
        return MediaItem(
            id: IPTVVODItemID.make(providerID: providerID, part: part, key: String(record.id)),
            title: record.name, subtitle: categoryName ?? "", kind: kind.mediaKind, imageURL: art, accent: "orange",
            overview: record.plot, year: record.year,
            genres: [record.genre, categoryName].compactMap { $0 }.prefix(1).map { $0 },
            runtimeMinutes: record.runtimeMinutes, dateCreated: date, rating: record.rating, tmdbID: record.tmdbID, imdbID: record.imdbID)
    }

    /// Parses an Xtream `get_series_info` reply into episode items ordered by season then episode.
    static func episodes(from data: Data, providerID: UUID, seriesItemID: String, seriesName: String) throws -> [MediaItem] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw IPTVError.unsupportedResponse
        }
        var groups: [(season: Int?, items: [[String: Any]])] = []
        if let bySeason = root["episodes"] as? [String: Any] {
            for (key, value) in bySeason { groups.append((Int(key), (value as? [[String: Any]]) ?? [])) }
        } else if let lists = root["episodes"] as? [Any] {
            for (index, value) in lists.enumerated() { groups.append((index + 1, (value as? [[String: Any]]) ?? [])) }
        }
        var items: [MediaItem] = []
        var seen = Set<String>()
        for group in groups {
            for episode in group.items {
                guard let id = IPTVVODRecordParser.int(episode["id"]), id > 0 else { continue }
                let ext = IPTVVODRecordParser.string(episode["container_extension"]) ?? "mp4"
                let key = "\(id).\(ext)"
                guard seen.insert(key).inserted else { continue }
                let info = episode["info"] as? [String: Any]
                let season = IPTVVODRecordParser.int(episode["season"]) ?? group.season
                let number = IPTVVODRecordParser.int(episode["episode_num"])
                let minutes = IPTVVODRecordParser.int(info?["duration_secs"]).map { $0 / 60 }
                items.append(MediaItem(
                    id: IPTVVODItemID.make(providerID: providerID, part: .episode, key: key),
                    title: IPTVVODRecordParser.string(episode["title"]) ?? "Episode \(number ?? id)",
                    subtitle: seriesName, kind: .episode,
                    imageURL: IPTVVODRecordParser.string(info?["movie_image"]).flatMap(IPTVXtream.webURL),
                    accent: "orange", overview: IPTVVODRecordParser.string(info?["plot"]),
                    runtimeMinutes: minutes, seriesName: seriesName, seriesID: seriesItemID,
                    seasonNumber: season, episodeNumber: number))
            }
        }
        return items.sorted {
            ($0.seasonNumber ?? 0, $0.episodeNumber ?? 0, $0.id) < ($1.seasonNumber ?? 0, $1.episodeNumber ?? 0, $1.id)
        }
    }
}

extension IPTVXtream {
    /// `<server>/movie|series/<user>/<pass>/<id>.<ext>` (VOD and episode streams).
    static func vodURL(server: String, username: String, password: String, part: IPTVVODItemID.Part,
                       key: String) -> URL? {
        guard part != .series, let base = normalizedServer(server),
              var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        let user = username.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        let pass = password.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        let basePath = components.percentEncodedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let folder = part == .movie ? "movie" : "series"
        components.percentEncodedPath = "/" + [basePath, folder, user, pass, key].filter { !$0.isEmpty }.joined(separator: "/")
        components.query = nil
        components.fragment = nil
        return components.url
    }
}

private extension String {
    var nonEmptyVOD: String? { isEmpty ? nil : self }
}
