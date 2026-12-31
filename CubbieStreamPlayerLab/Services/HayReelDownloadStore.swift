import Foundation
import Observation

/// Offline download queue for HayReel. Persists metadata under Application Support and stores
/// media files beside it. Source resolution is injected so the store stays free of UI/player types.
@MainActor
@Observable
final class HayReelDownloadStore {
    private(set) var items: [HayReelDownloadRecord] = []
    private(set) var preferredQuality: HayReelDownloadQuality
    private(set) var isBusy = false

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let fileManager: FileManager
    @ObservationIgnored private let rootDirectory: URL
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private let qualityKey = "hayreel.downloads.quality"
    @ObservationIgnored private let manifestName = "manifest.json"

    /// Resolves a library item to a playback URL when a download starts.
    @ObservationIgnored var resolveSource: (@MainActor (MediaItem) async throws -> PlaybackSource)?
    /// Fires when a download reaches ready or failed so notifications can alert.
    @ObservationIgnored var onTerminalState: (@MainActor (HayReelDownloadRecord) -> Void)?

    init(defaults: UserDefaults = .standard,
         fileManager: FileManager = .default,
         rootDirectory: URL? = nil,
         session: URLSession = .shared) {
        self.defaults = defaults
        self.fileManager = fileManager
        self.session = session
        if let raw = defaults.string(forKey: qualityKey),
           let quality = HayReelDownloadQuality(rawValue: raw) {
            preferredQuality = quality
        } else {
            preferredQuality = .original
        }
        if let rootDirectory {
            self.rootDirectory = rootDirectory
        } else {
            let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fileManager.temporaryDirectory
            self.rootDirectory = base.appendingPathComponent("HayReelDownloads", isDirectory: true)
        }
        try? fileManager.createDirectory(at: self.rootDirectory, withIntermediateDirectories: true)
        items = Self.loadManifest(at: self.rootDirectory.appendingPathComponent(manifestName),
                                  fileManager: fileManager)
    }

    var downloading: [HayReelDownloadRecord] {
        items.filter { $0.state == .queued || $0.state == .downloading }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    var ready: [HayReelDownloadRecord] {
        items.filter { $0.state == .ready }.sorted { $0.updatedAt > $1.updatedAt }
    }

    var other: [HayReelDownloadRecord] {
        items.filter { $0.state == .failed || $0.state == .unsupported || $0.state == .cancelled }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    var totalBytesOnDisk: Int64 {
        items.compactMap(\.byteCount).reduce(0, +)
    }

    func record(forMediaID mediaID: String, scope: String) -> HayReelDownloadRecord? {
        items.first { $0.mediaID == mediaID && $0.providerScope == scope }
    }

    func setPreferredQuality(_ quality: HayReelDownloadQuality) {
        preferredQuality = quality
        defaults.set(quality.rawValue, forKey: qualityKey)
    }

    @discardableResult
    func enqueue(_ item: MediaItem, providerScope: String) -> HayReelDownloadRecord? {
        guard HayReelDownloadPresentation.canEnqueue(kind: item.kind) else { return nil }
        if let existing = record(forMediaID: item.id, scope: providerScope) {
            switch existing.state {
            case .ready, .downloading, .queued:
                return existing
            case .failed, .unsupported, .cancelled:
                remove(id: existing.id)
            }
        }
        var record = HayReelDownloadPresentation.makeRecord(
            from: item, providerScope: providerScope, quality: preferredQuality)
        items.insert(record, at: 0)
        persist()
        start(recordID: record.id, item: item)
        return record
    }

    func cancel(id: String) {
        tasks[id]?.cancel()
        tasks[id] = nil
        update(id: id) { record in
            record.state = .cancelled
            record.progress = 0
            record.failureMessage = nil
            record.updatedAt = .now
        }
    }

    func retry(id: String, item: MediaItem) {
        guard let record = items.first(where: { $0.id == id }) else { return }
        guard record.mediaID == item.id else { return }
        update(id: id) { next in
            next.state = .queued
            next.progress = 0
            next.failureMessage = nil
            next.updatedAt = .now
        }
        start(recordID: id, item: item)
    }

    func remove(id: String) {
        tasks[id]?.cancel()
        tasks[id] = nil
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let record = items.remove(at: index)
        if let relative = record.localRelativePath {
            try? fileManager.removeItem(at: rootDirectory.appendingPathComponent(relative))
        }
        persist()
    }

    func removeAllReady() {
        for record in ready { remove(id: record.id) }
    }

    func localFileURL(for record: HayReelDownloadRecord) -> URL? {
        guard record.state == .ready, let relative = record.localRelativePath else { return nil }
        let url = rootDirectory.appendingPathComponent(relative)
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        return url
    }

    /// When a ready download exists for this media + scope, return a local PlaybackSource.
    func localPlaybackSource(mediaID: String, providerScope: String) -> PlaybackSource? {
        guard let record = record(forMediaID: mediaID, scope: providerScope),
              let url = localFileURL(for: record) else { return nil }
        let ext = url.pathExtension.lowercased()
        return PlaybackSource(
            url: url,
            httpHeaders: [:],
            mode: .directPlay,
            container: ext.isEmpty ? "file" : ext,
            videoCodec: "—",
            audioCodec: "—",
            resolution: "Offline",
            isLive: false
        )
    }

    // MARK: - Pipeline

    private func start(recordID: String, item: MediaItem) {
        tasks[recordID]?.cancel()
        tasks[recordID] = Task { [weak self] in
            await self?.runDownload(recordID: recordID, item: item)
        }
    }

    private func runDownload(recordID: String, item: MediaItem) async {
        isBusy = true
        defer {
            tasks[recordID] = nil
            isBusy = !tasks.isEmpty
        }
        guard let resolveSource else {
            fail(id: recordID, message: "Downloads are not connected to a library yet.")
            return
        }
        update(id: recordID) { record in
            record.state = .downloading
            record.progress = 0.02
            record.updatedAt = .now
        }
        let source: PlaybackSource
        do {
            source = try await resolveSource(item)
        } catch is CancellationError {
            return
        } catch {
            fail(id: recordID, message: error.localizedDescription)
            return
        }
        guard !Task.isCancelled else { return }
        guard HayReelDownloadPresentation.isOfflineEligible(source: source) else {
            update(id: recordID) { record in
                record.state = .unsupported
                record.progress = 0
                record.failureMessage = "This title only streams as HLS and cannot be saved offline yet."
                record.sourceURL = source.url
                record.updatedAt = .now
            }
            return
        }

        update(id: recordID) { record in
            record.sourceURL = source.url
            record.progress = 0.05
            record.updatedAt = .now
        }

        var request = URLRequest(url: source.url)
        request.timeoutInterval = 120
        for (key, value) in source.httpHeaders {
            request.setValue(value, forHTTPHeaderField: key)
        }

        do {
            let (tempURL, response) = try await session.download(for: request)
            guard !Task.isCancelled else {
                try? fileManager.removeItem(at: tempURL)
                return
            }
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                try? fileManager.removeItem(at: tempURL)
                fail(id: recordID, message: "Download failed (HTTP \(http.statusCode)).")
                return
            }
            let ext = HayReelDownloadPresentation.fileExtension(for: source)
            let relative = "\(sanitizedFileName(recordID)).\(ext)"
            let destination = rootDirectory.appendingPathComponent(relative)
            try? fileManager.removeItem(at: destination)
            try fileManager.moveItem(at: tempURL, to: destination)
            let size = (try? fileManager.attributesOfItem(atPath: destination.path)[.size] as? NSNumber)?
                .int64Value
            update(id: recordID) { record in
                record.state = .ready
                record.progress = 1
                record.localRelativePath = relative
                record.byteCount = size
                record.failureMessage = nil
                record.updatedAt = .now
            }
            if let record = items.first(where: { $0.id == recordID }) {
                onTerminalState?(record)
            }
        } catch is CancellationError {
            return
        } catch {
            fail(id: recordID, message: error.localizedDescription)
        }
    }

    private func fail(id: String, message: String) {
        update(id: id) { record in
            record.state = .failed
            record.progress = 0
            record.failureMessage = message
            record.updatedAt = .now
        }
        if let record = items.first(where: { $0.id == id }) {
            onTerminalState?(record)
        }
    }

    private func update(id: String, mutate: (inout HayReelDownloadRecord) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        mutate(&items[index])
        persist()
    }

    private func persist() {
        let url = rootDirectory.appendingPathComponent(manifestName)
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: url, options: [.atomic])
    }

    private static func loadManifest(at url: URL, fileManager: FileManager) -> [HayReelDownloadRecord] {
        guard fileManager.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([HayReelDownloadRecord].self, from: data)
        else { return [] }
        // Interrupted downloads resume as queued so the UI can retry.
        return decoded.map { record in
            var next = record
            if next.state == .downloading {
                next.state = .queued
                next.progress = 0
            }
            return next
        }
    }

    private func sanitizedFileName(_ id: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let scaled = id.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let joined = String(scaled)
        return String(joined.prefix(80))
    }
}
