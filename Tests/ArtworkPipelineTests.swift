import Foundation
import UIKit

private final class ArtworkCDNFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let bytes = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aX1sAAAAASUVORK5CYII=")!
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/octet-stream"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: bytes)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@main
struct ArtworkPipelineTests {
    @MainActor static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ArtworkFixture-\(UUID())")
        let bytes = UIGraphicsImageRenderer(size: CGSize(width: 900, height: 1350)).jpegData(withCompressionQuality: 0.8) {
            UIColor.red.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 900, height: 1350))
        }
        let disk = ArtworkDiskCache(directory: root, limit: bytes.count * 2)
        let store = ArtworkSourceStore(disk: disk)
        let lane = ArtworkFetchLane(visible: true)
        let scope = UUID().uuidString
        var calls = 0
        var active = 0
        var peak = 0
        let fetch: @MainActor (URL) async -> Data? = { _ in
            calls += 1; active += 1; peak = max(peak, active)
            try? await Task.sleep(for: .milliseconds(25))
            active -= 1
            return bytes
        }
        func key(_ id: Int, width: Int = 320, account: String? = nil) -> ArtworkRequestKey {
            ArtworkRequestKey(scope: account ?? scope,
                url: URL(string: "https://fixture.invalid/Items/\(id)/Images/Primary?tag=rev1")!,
                pixelWidth: width, serverArtwork: true)
        }
        let poster = key(42)
        let start = ProcessInfo.processInfo.systemUptime
        let a = Task { await store.data(for: poster, lane: lane, fetch: fetch) }
        let b = Task { await store.data(for: key(42, width: 640), lane: lane, fetch: fetch) }
        try await Task.sleep(for: .milliseconds(5))
        a.cancel()
        let cancelled = await a.value, cold = await b.value
        precondition(cancelled == nil && cold == bytes && calls == 1)
        let coldMS = (ProcessInfo.processInfo.systemUptime - start) * 1_000
        await store.flushPersistentWrites()

        let memoryStart = ProcessInfo.processInfo.systemUptime
        for _ in 0..<100 {
            let hit = await store.data(for: poster, lane: lane, fetch: fetch)
            precondition(hit == bytes)
        }
        let memoryMS = (ProcessInfo.processInfo.systemUptime - memoryStart) * 10
        let reopened = ArtworkSourceStore(disk: ArtworkDiskCache(directory: root, limit: bytes.count * 2))
        let diskStart = ProcessInfo.processInfo.systemUptime
        let diskHit = await reopened.data(for: poster, lane: lane, fetch: fetch)
        let diskMS = (ProcessInfo.processInfo.systemUptime - diskStart) * 1_000
        precondition(diskHit == bytes && calls == 1, "reopen should not use the network")

        let decodeStart = ProcessInfo.processInfo.systemUptime
        let decoded = await Task.detached { ArtworkDecoding.decode(data: bytes, targetPixelWidth: 320) }.value
        let decodeMS = (ProcessInfo.processInfo.systemUptime - decodeStart) * 1_000
        guard let bitmap = decoded?.cgImage else { preconditionFailure("fixture failed to decode") }
        precondition(bitmap.width == 320 && bitmap.height == 480)
        let decodedKey = key(9_000)
        let rendered = await ArtworkDecoding.image(for: decodedKey, fetch: fetch)
        let callsBeforeReuse = calls
        let compatible = await ArtworkDecoding.image(for: key(9_000, width: 256), fetch: fetch)
        precondition(compatible === rendered && calls == callsBeforeReuse, "A sufficient decoded image must not be fetched/decoded again")
        precondition(ArtworkDecoding.pixelWidth(406) == ArtworkDecoding.pixelWidth(512), "Nearby poster sizes share one decode bucket")
        let warmStart = ProcessInfo.processInfo.systemUptime
        for _ in 0..<100 {
            precondition(ArtworkDecoding.cachedImage(for: decodedKey) === rendered)
        }
        let decodedHitMS = (ProcessInfo.processInfo.systemUptime - warmStart) * 10
        let isolated = await store.data(for: key(42, account: "other-\(scope)"), lane: lane, fetch: fetch)
        precondition(isolated == bytes && calls == 3)
        let liveSigned = URL(string: "https://fixture.invalid/art/poster/w480.rev1.jpg?sig=short-lived")!
        let nativeScope = "silo-native:\(scope)"
        let signedKey = ArtworkRequestKey(scope: nativeScope, url: liveSigned, pixelWidth: 480)
        let reference = ArtworkRequestKey.siloCacheLocator(liveSigned)!
        let cacheOnly = ArtworkRequestKey(scope: nativeScope, url: reference, pixelWidth: 480)
        let coldReference = await store.data(for: cacheOnly, lane: lane) { _ in preconditionFailure("cache locator is not networkable") }
        precondition(coldReference == nil)
        let filled = await store.data(for: signedKey, lane: lane) { _ in bytes }
        await store.flushPersistentWrites()
        let referenceReader = ArtworkSourceStore(disk: ArtworkDiskCache(directory: root, limit: bytes.count * 2))
        let readReference = await referenceReader.data(for: cacheOnly, lane: lane) { _ in preconditionFailure("cache locator is not networkable") }
        let wrongProfile = ArtworkRequestKey(scope: "silo-native:other", url: reference, pixelWidth: 480)
        let leaked = await referenceReader.data(for: wrongProfile, lane: lane) { _ in preconditionFailure("cache locator is not networkable") }
        precondition(filled == bytes && readReference == bytes && leaked == nil)
        // Saturated IPTV work must not hold the authenticated provider's lane.
        let laneDirectory = root.deletingLastPathComponent().appendingPathComponent("ArtworkLanes-\(UUID())")
        defer { try? FileManager.default.removeItem(at: laneDirectory) }
        let contention = ArtworkSourceStore(disk: ArtworkDiskCache(directory: laneDirectory))
        let slow = (0..<4).map { index in
            Task { await contention.data(for: key(20_000 + index, account: "xtream:slow"), lane: lane) { _ in
                try? await Task.sleep(for: .milliseconds(300))
                return bytes
            } }
        }
        try await Task.sleep(for: .milliseconds(60))
        let otherStarted = ProcessInfo.processInfo.systemUptime
        let other = await contention.data(for: key(30_000, account: "silo:visible"), lane: lane) { _ in bytes }
        let otherMS = (ProcessInfo.processInfo.systemUptime - otherStarted) * 1_000
        precondition(other == bytes && otherMS < 250, "IPTV saturation blocked another provider: \(otherMS) ms")
        for task in slow { _ = await task.value }
        await store.discard(bytes, for: poster)
        let retry = key(43)
        let failure = await store.data(for: retry, lane: lane) { _ in nil }
        let recovered = await store.data(for: retry, lane: lane, fetch: fetch)
        precondition(failure == nil && recovered == bytes)

        let before = calls
        // Catalog size is independent of image work; only the twelve visible
        // requests are submitted, not the other 49,988 entries.
        let catalog = Array(0..<50_000)
        let visible = catalog.prefix(12).map { id in
            Task { await store.data(for: key(id), lane: lane, fetch: fetch) }
        }
        for task in visible {
            let value = await task.value
            precondition(value == bytes)
        }
        precondition(calls - before == 12 && peak == 4)
        await store.flushPersistentWrites()
        let storedFiles = try FileManager.default.contentsOfDirectory(atPath: root.path)
        precondition(storedFiles.count == 2 && storedFiles.allSatisfy { $0.count == 64 })

        let baselineCalls = calls
        let baselineStart = ProcessInfo.processInfo.systemUptime
        let directA = Task { await fetch(poster.url) }
        let directB = Task { await fetch(poster.url) }
        _ = await (directA.value, directB.value)
        let bypassColdMS = (ProcessInfo.processInfo.systemUptime - baselineStart) * 1_000
        let revisitStart = ProcessInfo.processInfo.systemUptime
        _ = await fetch(poster.url)
        let bypassRevisitMS = (ProcessInfo.processInfo.systemUptime - revisitStart) * 1_000
        precondition(calls - baselineCalls == 3)
        print(String(format: "uncached bypass control: cold %.2f ms; revisit %.2f ms; 3 requests for 3 consumers",
                     bypassColdMS, bypassRevisitMS))
        print(String(format: "host fixture: cold %.2f ms; raw hit %.4f ms; reopened disk %.2f ms; decode %.2f ms; decoded hit %.4f ms",
                     coldMS, memoryMS, diskMS, decodeMS, decodedHitMS))
        print("network fixture: 1 request for 2 cold consumers, 0 requests for 101 warm loads, peak \(peak); bitmap \(bitmap.bytesPerRow * bitmap.height) bytes")

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ArtworkCDNFixture.self]
        let session = URLSession(configuration: config)
        let cdn = URL(string: "https://fixture.invalid/\(scope)/opaque-cdn-image")!
        let xtreamA = ArtworkRequestKey(scope: "xtream:a", url: cdn, pixelWidth: 128)
        let xtreamB = ArtworkRequestKey(scope: "xtream:b", url: cdn, pixelWidth: 128)
        let vod = await ArtworkDecoding.publicImage(for: xtreamA, using: session)
        precondition(vod != nil, "Xtream CDN image bytes must decode with a generic MIME type")
        precondition(ArtworkDecoding.cachedImage(for: xtreamB) == nil, "Xtream accounts cannot share private art")
        let rejected = await ArtworkDecoding.publicImage(
            for: ArtworkRequestKey(scope: "tmdb", url: cdn, pixelWidth: 128), using: session)
        precondition(rejected == nil, "TMDB still requires an image MIME type")

        let runtime = UnifiedLibraryRuntime(connectionStore: nil, directory: root.appendingPathComponent("index"))
        let provider = UnifiedProviderID("media-server:same-connection-slot")
        let server = URL(string: "https://fixture.invalid")!
        let adapter = SiloMediaServerAdapter()
        await runtime.registerSession(providerID: provider, adapter: adapter,
                                      session: .init(serverURL: server, userID: "one", userName: "One", credential: "fixture-a"))
        let first = runtime.homeArtworkKey(at: poster.url, providerID: provider, pixelWidth: 320)!
        await runtime.registerSession(providerID: provider, adapter: adapter,
                                      session: .init(serverURL: server, userID: "one", userName: "One", credential: "rotated"))
        precondition(first == runtime.homeArtworkKey(at: poster.url, providerID: provider, pixelWidth: 320))
        await runtime.registerSession(providerID: provider, adapter: adapter,
                                      session: .init(serverURL: server, userID: "two", userName: "Two", credential: "fixture-b"))
        let second = runtime.homeArtworkKey(at: poster.url, providerID: provider, pixelWidth: 320)!
        precondition(first != second && first.sourceID != second.sourceID)
    }
}
