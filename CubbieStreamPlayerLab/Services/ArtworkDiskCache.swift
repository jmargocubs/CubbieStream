import Foundation
import ImageIO

/// Single persistent source-byte tier. Digest filenames only; no URL index.
/// Insertion order is the eviction order, and reads do not prolong freshness.
actor ArtworkDiskCache {
    static let maxEntryBytes = 16 * 1024 * 1024
    static let shared = ArtworkDiskCache(directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)
        .first?.appendingPathComponent("KyroArtwork-v1", isDirectory: true))

    private struct Entry {
        let size: Int
        let date: Date
    }
    private let directory: URL?
    private let limit: Int
    private let maxAge: TimeInterval
    private var entries: [String: Entry] = [:]
    private var size = 0
    private var initialized = false

    init(directory: URL?, limit: Int = 192 * 1024 * 1024, maxAge: TimeInterval = 7 * 86_400) {
        self.directory = directory
        self.limit = max(0, limit)
        self.maxAge = maxAge
    }

    func data(for id: String) -> Data? {
        guard Self.isDigest(id), let directory else { return nil }
        initialize(directory)
        guard let entry = entries[id] else { return nil }
        if !expired(entry), let bytes = try? Data(contentsOf: directory.appendingPathComponent(id)),
           bytes.count == entry.size { return bytes }
        remove(id, from: directory)
        return nil
    }

    func store(_ data: Data, for id: String) {
        guard Self.isDigest(id), let directory, !data.isEmpty,
              data.count <= min(limit, Self.maxEntryBytes),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceGetCount(source) > 0 else { return }
        initialize(directory)
        if let entry = entries[id], !expired(entry) { return }
        remove(id, from: directory)
        trim(directory, incoming: data.count)
        let url = directory.appendingPathComponent(id)
        guard size <= limit - data.count, entries.count < 8_192,
              (try? data.write(to: url, options: .atomic)) != nil else { return }
        entries[id] = Entry(size: data.count, date: Date())
        size += data.count
    }

    func discard(_ id: String, matching bytes: Data) {
        guard let directory, data(for: id) == bytes else { return }
        remove(id, from: directory)
    }

    private func initialize(_ directory: URL) {
        guard !initialized else { return }
        initialized = true
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory,
                    includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)) ?? []
        for url in urls where Self.isDigest(url.lastPathComponent) {
            guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true,
                  let bytes = values.fileSize, let date = values.contentModificationDate else { continue }
            entries[url.lastPathComponent] = Entry(size: bytes, date: date)
            size += bytes
        }
        trim(directory, incoming: 0)
    }

    private func trim(_ directory: URL, incoming: Int) {
        // Keep directory indexing bounded even for tiny station logos.
        guard size > limit - incoming || entries.count >= 8_192 else { return }
        let targetBytes = max(0, limit - incoming - (entries.count >= 128 ? limit / 10 : 0))
        let targetCount = entries.count >= 8_192 ? 7_372 : 8_191
        let oldest = entries.sorted {
            ($0.value.date, $0.key) < ($1.value.date, $1.key)
        }
        for (id, _) in oldest {
            guard size > targetBytes || entries.count > targetCount else { break }
            remove(id, from: directory)
        }
    }

    private func expired(_ entry: Entry) -> Bool { Date().timeIntervalSince(entry.date) >= maxAge }

    private func remove(_ id: String, from directory: URL) {
        guard let entry = entries[id] else { return }
        do { try FileManager.default.removeItem(at: directory.appendingPathComponent(id)) }
        catch let error as CocoaError where error.code == .fileNoSuchFile {}
        catch { return }
        entries[id] = nil
        size -= entry.size
    }

    private static func isDigest(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}
