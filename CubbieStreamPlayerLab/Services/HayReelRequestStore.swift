import Foundation
import Observation

/// HayReel media-request queue. Persists connection metadata + local drafts; syncs with an
/// Overseerr / Jellyseerr-compatible service when connected.
@MainActor
@Observable
final class HayReelRequestStore {
    private(set) var endpoint: HayReelRequestEndpoint?
    private(set) var items: [HayReelRequestRecord] = []
    private(set) var searchResults: [HayReelRequestSearchHit] = []
    private(set) var isBusy = false
    private(set) var statusMessage: String?
    private(set) var lastVerifiedUser: String?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let keychain: SessionStorage
    @ObservationIgnored private let fileManager: FileManager
    @ObservationIgnored private let rootDirectory: URL
    /// Fires when a request becomes approved or available so notifications can alert.
    @ObservationIgnored var onSettledStatus: (@MainActor (HayReelRequestRecord) -> Void)?
    @ObservationIgnored private var transport: any HayReelRequestTransport

    init(defaults: UserDefaults = .standard,
         keychain: SessionStorage = KeychainStore(),
         fileManager: FileManager = .default,
         rootDirectory: URL? = nil,
         transport: (any HayReelRequestTransport)? = nil) {
        self.defaults = defaults
        self.keychain = keychain
        self.fileManager = fileManager
        self.transport = transport ?? HayReelRequestHTTPTransport()
        if let rootDirectory {
            self.rootDirectory = rootDirectory
        } else {
            let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fileManager.temporaryDirectory
            self.rootDirectory = base.appendingPathComponent("HayReelRequests", isDirectory: true)
        }
        try? fileManager.createDirectory(at: self.rootDirectory, withIntermediateDirectories: true)
        endpoint = Self.loadEndpoint(defaults: defaults)
        items = Self.loadManifest(
            at: self.rootDirectory.appendingPathComponent(HayReelRequestPresentation.manifestName),
            fileManager: fileManager)
    }

    var isConnected: Bool {
        endpoint != nil && !(keychain.read(account: HayReelRequestPresentation.apiKeyAccount) ?? "").isEmpty
    }

    var openItems: [HayReelRequestRecord] {
        items.filter(\.status.isOpen).sorted { $0.updatedAt > $1.updatedAt }
    }

    var settledItems: [HayReelRequestRecord] {
        items.filter { !$0.status.isOpen }.sorted { $0.updatedAt > $1.updatedAt }
    }

    var settingsLabel: String {
        HayReelRequestPresentation.settingsLabel(connected: isConnected, openCount: openItems.count)
    }

    var connectionSummary: String {
        HayReelRequestPresentation.connectionSummary(endpoint: endpoint)
    }

    func setTransport(_ transport: any HayReelRequestTransport) {
        self.transport = transport
    }

    func setStatusMessage(_ message: String?) {
        statusMessage = message
    }

    func record(forTMDB tmdbID: Int, kind: HayReelRequestMediaKind) -> HayReelRequestRecord? {
        items.first { $0.tmdbID == tmdbID && $0.kind == kind && $0.status != .cancelled }
    }

    func record(forMediaID mediaID: String) -> HayReelRequestRecord? {
        items.first { $0.mediaID == mediaID && $0.status != .cancelled }
    }

    @discardableResult
    func connect(baseURLRaw: String, apiKey: String, kind: HayReelRequestServiceKind,
                 displayName: String? = nil) async -> Bool {
        guard let baseURL = HayReelRequestPresentation.normalizeBaseURL(baseURLRaw) else {
            statusMessage = "Enter a valid Overseerr or Jellyseerr URL."
            return false
        }
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            statusMessage = "Paste an API key from the request service."
            return false
        }
        let candidate = HayReelRequestEndpoint(
            baseURL: baseURL,
            kind: kind,
            displayName: displayName?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                ?? kind.title
        )
        isBusy = true
        defer { isBusy = false }
        do {
            let user = try await transport.verify(endpoint: candidate, apiKey: trimmedKey)
            try keychain.save(trimmedKey, account: HayReelRequestPresentation.apiKeyAccount)
            endpoint = candidate
            Self.saveEndpoint(candidate, defaults: defaults)
            lastVerifiedUser = user
            statusMessage = "Connected as \(user)."
            await refreshRemote()
            return true
        } catch {
            statusMessage = error.localizedDescription
            return false
        }
    }

    func disconnect() {
        keychain.delete(account: HayReelRequestPresentation.apiKeyAccount)
        endpoint = nil
        defaults.removeObject(forKey: HayReelRequestPresentation.endpointDefaultsKey)
        lastVerifiedUser = nil
        searchResults = []
        statusMessage = "Request service disconnected."
        // Keep local drafts / history so reconnect can resync.
        persist()
    }

    func refreshRemote() async {
        guard let endpoint, let apiKey = apiKey() else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let remote = try await transport.listRequests(endpoint: endpoint, apiKey: apiKey)
            mergeRemote(remote)
            statusMessage = remote.isEmpty ? "No requests on \(endpoint.kind.title) yet." : nil
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func search(_ query: String) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            searchResults = []
            return
        }
        guard let endpoint, let apiKey = apiKey() else {
            statusMessage = "Connect a request service to search."
            searchResults = []
            return
        }
        isBusy = true
        defer { isBusy = false }
        do {
            searchResults = try await transport.search(endpoint: endpoint, apiKey: apiKey, query: trimmed)
            if searchResults.isEmpty {
                statusMessage = "No titles matched “\(trimmed)”."
            } else {
                statusMessage = nil
            }
        } catch {
            searchResults = []
            statusMessage = error.localizedDescription
        }
    }

    @discardableResult
    func request(_ hit: HayReelRequestSearchHit, seasons: [Int] = []) async -> HayReelRequestRecord? {
        if let existing = record(forTMDB: hit.tmdbID, kind: hit.kind),
           existing.status == .pending || existing.status == .approved || existing.status == .processing {
            statusMessage = "“\(hit.title)” is already \(existing.status.title.lowercased())."
            return existing
        }

        guard let endpoint, let apiKey = apiKey() else {
            let draft = HayReelRequestPresentation.makeRecord(from: hit, seasons: seasons, status: .draft)
            upsert(draft)
            statusMessage = "Saved draft. Connect a request service to submit it."
            return draft
        }

        isBusy = true
        defer { isBusy = false }
        do {
            let submitted = try await transport.submit(
                endpoint: endpoint, apiKey: apiKey, hit: hit, seasons: seasons)
            upsert(submitted)
            statusMessage = "Requested “\(submitted.title)”."
            return submitted
        } catch {
            var failed = HayReelRequestPresentation.makeRecord(from: hit, seasons: seasons, status: .failed)
            failed.failureMessage = error.localizedDescription
            upsert(failed)
            statusMessage = error.localizedDescription
            return failed
        }
    }

    @discardableResult
    func requestLibraryItem(_ item: MediaItem, providerScope: String?) async -> HayReelRequestRecord? {
        guard let mediaKind = HayReelRequestPresentation.mediaKind(for: item.kind) else {
            statusMessage = "Only movies and series can be requested."
            return nil
        }
        guard let tmdbID = item.tmdbID, tmdbID > 0 else {
            statusMessage = "This title has no TMDB id, so it cannot be requested yet."
            return nil
        }
        let hit = HayReelRequestSearchHit(
            tmdbID: tmdbID,
            title: item.title,
            year: item.year,
            kind: mediaKind,
            overview: item.overview,
            posterPath: nil
        )
        let record = await request(hit)
        if var updated = record {
            updated.mediaID = item.id
            updated.providerScope = providerScope
            upsert(updated)
            return updated
        }
        return record
    }

    func submitDrafts() async {
        let drafts = items.filter { $0.status == .draft }
        guard !drafts.isEmpty else { return }
        guard isConnected else {
            statusMessage = "Connect a request service to submit drafts."
            return
        }
        for draft in drafts {
            let hit = HayReelRequestSearchHit(
                tmdbID: draft.tmdbID,
                title: draft.title,
                year: draft.year,
                kind: draft.kind,
                overview: draft.overview,
                posterPath: draft.posterPath
            )
            _ = await request(hit, seasons: draft.seasons)
        }
    }

    func cancel(id: String) async {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        var record = items[index]
        if let remoteID = record.remoteID, let endpoint, let apiKey = apiKey() {
            isBusy = true
            defer { isBusy = false }
            do {
                try await transport.cancel(endpoint: endpoint, apiKey: apiKey, remoteID: remoteID)
            } catch {
                statusMessage = error.localizedDescription
                return
            }
        }
        record.status = .cancelled
        record.updatedAt = .now
        items[index] = record
        persist()
        statusMessage = "Cancelled “\(record.title)”."
    }

    func remove(id: String) {
        items.removeAll { $0.id == id }
        persist()
    }

    func clearSettled() {
        items.removeAll { !$0.status.isOpen }
        persist()
    }

    // MARK: - Private

    private func apiKey() -> String? {
        let value = keychain.read(account: HayReelRequestPresentation.apiKeyAccount)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value, !value.isEmpty else { return nil }
        return value
    }

    private func upsert(_ record: HayReelRequestRecord) {
        let previousStatus: HayReelRequestStatus?
        if let index = items.firstIndex(where: {
            $0.id == record.id
                || ($0.tmdbID == record.tmdbID && $0.kind == record.kind && $0.status != .cancelled)
                || (record.remoteID != nil && $0.remoteID == record.remoteID)
        }) {
            previousStatus = items[index].status
            var merged = record
            if merged.mediaID == nil { merged.mediaID = items[index].mediaID }
            if merged.providerScope == nil { merged.providerScope = items[index].providerScope }
            if merged.overview == nil { merged.overview = items[index].overview }
            items[index] = merged
            notifySettledIfNeeded(previous: previousStatus, record: merged)
        } else {
            items.insert(record, at: 0)
            notifySettledIfNeeded(previous: nil, record: record)
        }
        persist()
    }

    private func notifySettledIfNeeded(previous: HayReelRequestStatus?, record: HayReelRequestRecord) {
        guard record.status == .approved || record.status == .available else { return }
        guard previous != record.status else { return }
        onSettledStatus?(record)
    }

    private func mergeRemote(_ remote: [HayReelRequestRecord]) {
        for record in remote {
            upsert(record)
        }
        // Drop cancelled remote echoes that are already settled locally.
        persist()
    }

    private func persist() {
        let url = rootDirectory.appendingPathComponent(HayReelRequestPresentation.manifestName)
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: url, options: .atomic)
    }

    private static func loadManifest(at url: URL, fileManager: FileManager) -> [HayReelRequestRecord] {
        guard fileManager.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([HayReelRequestRecord].self, from: data) else {
            return []
        }
        return decoded
    }

    private static func loadEndpoint(defaults: UserDefaults) -> HayReelRequestEndpoint? {
        guard let data = defaults.data(forKey: HayReelRequestPresentation.endpointDefaultsKey),
              let endpoint = try? JSONDecoder().decode(HayReelRequestEndpoint.self, from: data) else {
            return nil
        }
        return endpoint
    }

    private static func saveEndpoint(_ endpoint: HayReelRequestEndpoint, defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(endpoint) else { return }
        defaults.set(data, forKey: HayReelRequestPresentation.endpointDefaultsKey)
    }
}

private extension String {
    var nilIfEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
