import Foundation

@main
struct HayReelRequestsTests {
    @MainActor static func main() async {
        testURLNormalization()
        testEligibilityAndRecords()
        testRemoteStatusMapping()
        await testConnectSearchSubmitCancel()
        await testDraftWithoutConnection()
        print("HayReelRequestsTests passed")
    }

    private static func testURLNormalization() {
        let https = HayReelRequestPresentation.normalizeBaseURL("requests.example.com")
        precondition(https?.absoluteString == "https://requests.example.com")
        let kept = HayReelRequestPresentation.normalizeBaseURL("http://lan.local:5055/")
        precondition(kept?.host == "lan.local")
        precondition(kept?.port == 5055)
        precondition(HayReelRequestPresentation.normalizeBaseURL("   ") == nil)
        precondition(HayReelRequestPresentation.settingsLabel(connected: false, openCount: 2) == "Requests")
        precondition(HayReelRequestPresentation.settingsLabel(connected: true, openCount: 2) == "Requests (2 open)")
        precondition(HayReelRequestPresentation.settingsLabel(connected: true, openCount: 0) == "Requests")
    }

    private static func testEligibilityAndRecords() {
        precondition(HayReelRequestPresentation.canRequest(kind: .movie))
        precondition(HayReelRequestPresentation.canRequest(kind: .series))
        precondition(!HayReelRequestPresentation.canRequest(kind: .episode))
        precondition(!HayReelRequestPresentation.canRequest(kind: .live))

        let hit = HayReelRequestSearchHit(
            tmdbID: 42, title: "Film", year: 2024, kind: .movie, overview: "Plot", posterPath: "/x.jpg")
        let record = HayReelRequestPresentation.makeRecord(from: hit, status: .draft)
        precondition(record.id == "local-movie-42")
        precondition(record.detailLine == "Film · 2024")

        let movie = MediaItem(id: "lib-1", title: "Film", subtitle: "2024", kind: .movie,
                              imageURL: nil, accent: "#fff", year: 2024, tmdbID: 42)
        let fromLibrary = HayReelRequestPresentation.makeRecord(from: movie, providerScope: "scope")
        precondition(fromLibrary?.tmdbID == 42)
        precondition(fromLibrary?.mediaID == "lib-1")

        let noTMDB = MediaItem(id: "lib-2", title: "Mystery", subtitle: "", kind: .movie,
                               imageURL: nil, accent: "#fff")
        precondition(HayReelRequestPresentation.makeRecord(from: noTMDB, providerScope: nil) == nil)
    }

    private static func testRemoteStatusMapping() {
        precondition(HayReelRequestPresentation.mapRemoteStatus(requestStatus: 3, mediaStatus: 2) == .declined)
        precondition(HayReelRequestPresentation.mapRemoteStatus(requestStatus: 2, mediaStatus: 5) == .available)
        precondition(HayReelRequestPresentation.mapRemoteStatus(requestStatus: 2, mediaStatus: 3) == .processing)
        precondition(HayReelRequestPresentation.mapRemoteStatus(requestStatus: 2, mediaStatus: 2) == .approved)
        precondition(HayReelRequestPresentation.mapRemoteStatus(requestStatus: 1, mediaStatus: 1) == .pending)
    }

    @MainActor
    private static func testConnectSearchSubmitCancel() async {
        let suite = "HayReelRequestsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(suite, isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: root)
            defaults.removePersistentDomain(forName: suite)
        }

        let catalog = [
            HayReelRequestSearchHit(tmdbID: 7, title: "Arrival", year: 2016, kind: .movie,
                                    overview: nil, posterPath: nil),
            HayReelRequestSearchHit(tmdbID: 9, title: "Andor", year: 2022, kind: .series,
                                    overview: nil, posterPath: nil),
        ]
        let transport = HayReelRequestMemoryTransport(catalog: catalog)
        let keychain = MemorySessionStorage()
        let store = HayReelRequestStore(
            defaults: defaults, keychain: keychain, rootDirectory: root, transport: transport)

        let connected = await store.connect(
            baseURLRaw: "https://requests.test", apiKey: "secret-key", kind: .jellyseerr)
        precondition(connected)
        precondition(store.isConnected)
        precondition(store.lastVerifiedUser == "Test User")
        precondition(keychain.read(account: HayReelRequestPresentation.apiKeyAccount) == "secret-key")

        await store.search("Arr")
        precondition(store.searchResults.count == 1)
        precondition(store.searchResults[0].title == "Arrival")

        let submitted = await store.request(catalog[0])
        precondition(submitted?.status == .pending)
        precondition(store.openItems.count == 1)
        precondition(store.settingsLabel == "Requests (1 open)")

        let duplicate = await store.request(catalog[0])
        precondition(duplicate?.id == submitted?.id)
        precondition(store.openItems.count == 1)

        if let id = submitted?.id {
            await store.cancel(id: id)
        }
        precondition(store.openItems.isEmpty)
        precondition(store.settledItems.contains { $0.status == .cancelled })

        store.disconnect()
        precondition(!store.isConnected)
        precondition(keychain.read(account: HayReelRequestPresentation.apiKeyAccount) == nil)
    }

    @MainActor
    private static func testDraftWithoutConnection() async {
        let suite = "HayReelRequestsDraft.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(suite, isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: root)
            defaults.removePersistentDomain(forName: suite)
        }

        let transport = HayReelRequestMemoryTransport(catalog: [
            HayReelRequestSearchHit(tmdbID: 11, title: "Draft Film", year: 2025, kind: .movie,
                                    overview: nil, posterPath: nil),
        ])
        let store = HayReelRequestStore(
            defaults: defaults, keychain: MemorySessionStorage(), rootDirectory: root, transport: transport)

        let hit = HayReelRequestSearchHit(
            tmdbID: 11, title: "Draft Film", year: 2025, kind: .movie, overview: nil, posterPath: nil)
        let draft = await store.request(hit)
        precondition(draft?.status == .draft)
        precondition(store.openItems.count == 1)

        let connected = await store.connect(
            baseURLRaw: "jellyseerr.local", apiKey: "key", kind: .overseerr)
        precondition(connected)
        await store.submitDrafts()
        precondition(store.openItems.contains { $0.tmdbID == 11 && $0.status == .pending })
    }
}

private final class MemorySessionStorage: SessionStorage, @unchecked Sendable {
    private var values: [String: String] = [:]

    func save(_ value: String, account: String) throws {
        values[account] = value
    }

    func read(account: String) -> String? {
        values[account]
    }

    func delete(account: String) {
        values.removeValue(forKey: account)
    }
}
