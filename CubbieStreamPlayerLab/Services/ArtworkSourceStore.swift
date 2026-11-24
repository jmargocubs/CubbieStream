import Foundation
import ImageIO

/// One source-byte pipeline for authenticated images and public CDN images.
@MainActor
final class ArtworkSourceStore {
    static let shared = ArtworkSourceStore()
    private let artworkCache = RawArtworkCache(limit: 20 * 1024 * 1024)
    // A single gate let slow IPTV hosts occupy every transfer slot while native
    // Silo and other authenticated providers waited. Scope is already the cache
    // isolation boundary; give each source its own transfer lane as well.
    private var downloadGates: [String: ArtworkDownloadGate] = [:]
    private let disk: ArtworkDiskCache
    private var pendingDiskWrites: [Task<Void, Never>] = []

    init(disk: ArtworkDiskCache = .shared) { self.disk = disk }

    func availability(for key: ArtworkRequestKey) -> String {
        if artworkCache.contains(key.sourceID) { return "hit" }
        if artworkTasks[key.sourceID] != nil { return "inflight" }
        return "miss"
    }

    func purgeMemory() { artworkCache.removeAll() }

    /// Test/support hook for deterministic verification of deferred persistence.
    func flushPersistentWrites() async {
        let writes = pendingDiskWrites
        pendingDiskWrites.removeAll(keepingCapacity: true)
        for write in writes { await write.value }
    }

    func discard(_ data: Data, for key: ArtworkRequestKey) async {
        artworkCache.remove(key.sourceID, matching: data)
        await disk.discard(key.sourceID, matching: data)
    }

    private struct ArtworkDownload {
        let id: UUID
        let task: Task<Data?, Never>
        let lane: ArtworkFetchLane
        var waiters: Set<UUID>
        var cancelGeneration: UUID?
        var started = false
    }
    private var artworkTasks: [String: ArtworkDownload] = [:]
    private var artworkOrphans = ArtworkOrphanRetention<String>(limit: 2)
    /// Keep a download alive briefly after Lazy stack recycling cancels the
    /// last waiter, so the next visible card can join the same request.
    private static let artworkRecycleGraceNanoseconds: UInt64 = 350_000_000

    func data(for key: ArtworkRequestKey, lane: ArtworkFetchLane,
              fetch: @escaping @MainActor (URL) async -> Data?) async -> Data? {
        guard !Task.isCancelled else { return nil }
        let url = key.url
        let source = key.sourceID
        if let cached = artworkCache.data(for: source) {
#if DEBUG || ARTWORK_DIAGNOSTICS
            ArtworkDiagnostics.record("raw-hit asset=\(ArtworkDiagnostics.asset(url)) bytes=\(cached.count)")
#endif
            return cached
        }
        // Persisted Home references are disk-only. They never occupy a provider's
        // network lane or publish a failed network transfer for a real URL to join.
        if ArtworkRequestKey.cachedSiloAsset(url) != nil, artworkTasks[source] == nil {
            guard let cached = await disk.data(for: source), !Task.isCancelled else { return nil }
            artworkCache.store(cached, for: source)
            return cached
        }
        let waiterID = UUID()
        let download: ArtworkDownload
        if var existing = artworkTasks[source] {
#if DEBUG || ARTWORK_DIAGNOSTICS
            ArtworkDiagnostics.record("download-joined asset=\(ArtworkDiagnostics.asset(url))")
#endif
            if lane.isVisible { existing.lane.promoteToVisible() }
            existing.waiters.insert(waiterID)
            existing.cancelGeneration = nil
            artworkOrphans.join(source)
            artworkTasks[source] = existing
            download = existing
        } else {
#if DEBUG || ARTWORK_DIAGNOSTICS
            ArtworkDiagnostics.record("raw-miss asset=\(ArtworkDiagnostics.asset(url))")
#endif
            let gate: ArtworkDownloadGate
            if let existing = downloadGates[key.scope] {
                gate = existing
            } else {
                let created = ArtworkDownloadGate(limit: 4)
                downloadGates[key.scope] = created
                gate = created
            }
            let downloadLane = lane
            let downloadID = UUID()
            let task = Task<Data?, Never> { @MainActor in
#if DEBUG || ARTWORK_DIAGNOSTICS
                let diskLookupStartedAt = ProcessInfo.processInfo.systemUptime
#endif
                if let cached = await disk.data(for: source), !Task.isCancelled {
#if DEBUG || ARTWORK_DIAGNOSTICS
                    ArtworkDiagnostics.record("disk-hit asset=\(ArtworkDiagnostics.asset(url)) bytes=\(cached.count) lookupMs=\(ArtworkDiagnostics.milliseconds(since: diskLookupStartedAt))")
#endif
                    self.finishArtworkDownload(source: source, downloadID: downloadID)
                    self.artworkCache.store(cached, for: source)
                    return cached
                }
#if DEBUG || ARTWORK_DIAGNOSTICS
                ArtworkDiagnostics.record("disk-miss asset=\(ArtworkDiagnostics.asset(url)) lookupMs=\(ArtworkDiagnostics.milliseconds(since: diskLookupStartedAt))")
                let queueStartedAt = ProcessInfo.processInfo.systemUptime
#endif
                guard await gate.acquire(lane: downloadLane) else {
                    self.finishArtworkDownload(source: source, downloadID: downloadID)
                    return nil
                }
#if DEBUG || ARTWORK_DIAGNOSTICS
                ArtworkDiagnostics.record("queue asset=\(ArtworkDiagnostics.asset(url)) waitMs=\(ArtworkDiagnostics.milliseconds(since: queueStartedAt)) visible=\(downloadLane.isVisible)")
#endif
                self.markArtworkDownloadStarted(source: source, downloadID: downloadID)
#if DEBUG || ARTWORK_DIAGNOSTICS
                ArtworkDiagnostics.record("download-start asset=\(ArtworkDiagnostics.asset(url))")
#endif
                let data = Task.isCancelled ? nil : await fetch(url)
                await gate.release()
                guard !Task.isCancelled, self.artworkTasks[source]?.id == downloadID else { return nil }
                if let data, !data.isEmpty, data.count <= ArtworkDiskCache.maxEntryBytes {
                    // Publish to the in-memory raw cache before persistent I/O. The disk actor
                    // serializes file writes, and awaiting it here made a successful network
                    // response wait behind unrelated cache work before the visible cell could decode.
                    self.artworkCache.store(data, for: source)
                    self.finishArtworkDownload(source: source, downloadID: downloadID)
                    pendingDiskWrites.append(Task(priority: .utility) { await disk.store(data, for: source) })
                    return data
                }
                self.finishArtworkDownload(source: source, downloadID: downloadID)
                return nil
            }
            download = ArtworkDownload(id: downloadID, task: task, lane: downloadLane, waiters: [waiterID], cancelGeneration: nil)
            artworkTasks[source] = download
        }
        return await withTaskCancellationHandler {
            let value = await download.task.value
            releaseArtworkWaiter(source: source, downloadID: download.id, waiterID: waiterID)
            return Task.isCancelled ? nil : value
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.releaseArtworkWaiter(source: source, downloadID: download.id, waiterID: waiterID)
            }
        }
    }

    private func releaseArtworkWaiter(source: String, downloadID: UUID, waiterID: UUID) {
        guard var download = artworkTasks[source], download.id == downloadID,
              download.waiters.remove(waiterID) != nil else { return }
        if download.waiters.isEmpty {
            let generation = UUID()
            download.cancelGeneration = generation
            artworkTasks[source] = download
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: Self.artworkRecycleGraceNanoseconds)
                self?.expireArtworkDownload(source: source, downloadID: downloadID, generation: generation)
            }
        } else {
            download.cancelGeneration = nil
            artworkTasks[source] = download
        }
    }

    private func markArtworkDownloadStarted(source: String, downloadID: UUID) {
        guard var download = artworkTasks[source], download.id == downloadID else { return }
        download.started = true
        artworkTasks[source] = download
    }

    /// A cell that returns within the recycle grace joins this task. After that,
    /// a transfer that has already started is allowed to finish into the raw
    /// cache. One that is still waiting for a slot is cancelled, and only two
    /// off-screen transfers are kept.
    private func expireArtworkDownload(source: String, downloadID: UUID, generation: UUID) {
        guard let pending = artworkTasks[source], pending.id == downloadID,
              pending.cancelGeneration == generation, pending.waiters.isEmpty else { return }
        let cancel = artworkOrphans.detach(key: source, started: pending.started)
        for doomed in cancel {
            cancelArtworkDownload(source: doomed)
        }
#if DEBUG || ARTWORK_DIAGNOSTICS
        if pending.started && !cancel.contains(source) {
            ArtworkDiagnostics.record("download-retain asset=\(String(source.prefix(10)))")
        }
#endif
    }

    private func cancelArtworkDownload(source: String) {
        guard let download = artworkTasks.removeValue(forKey: source) else { return }
        artworkOrphans.finish(source)
        download.task.cancel()
#if DEBUG || ARTWORK_DIAGNOSTICS
        ArtworkDiagnostics.record("download-cancel asset=\(String(source.prefix(10))) started=\(download.started)")
#endif
    }

    private func finishArtworkDownload(source: String, downloadID: UUID) {
        guard artworkTasks[source]?.id == downloadID else { return }
        artworkOrphans.finish(source)
        artworkTasks[source] = nil
    }
}

@MainActor
private final class RawArtworkCache {
    private var budget: ArtworkMemoryBudget<String>
    private var bytes: [String: Data] = [:]

    init(limit: Int) {
        budget = ArtworkMemoryBudget(limit: limit, countLimit: 512)
    }

    func contains(_ url: String) -> Bool { bytes[url] != nil }

    func data(for url: String) -> Data? {
        guard let data = bytes[url] else { return nil }
        budget.touch(url)
        return data
    }

    func store(_ data: Data, for url: String) {
        let evicted = budget.store(key: url, cost: data.count)
        for item in evicted { bytes[item.key] = nil }
        if budget.contains(url) {
            bytes[url] = data
        } else {
            bytes[url] = nil
        }
    }

    func remove(_ key: String, matching data: Data) {
        guard bytes[key] == data else { return }
        bytes[key] = nil
        budget.remove(key)
    }

    func removeAll() {
        bytes.removeAll()
        _ = budget.removeAll()
    }
}
