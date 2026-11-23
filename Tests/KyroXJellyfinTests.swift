import Foundation

/// Standalone Jellyfin: authorization format, reverse-proxy subpaths, playback URL resolution,
/// header propagation into PlaybackSource, progress reporting and provider/factory rules.
private final class JellyfinStub: URLProtocol {
    static let lock = NSLock()
    nonisolated(unsafe) static var requests: [(url: URL, method: String, headers: [String: String], body: Data?)] = []
    nonisolated(unsafe) static var playbackInfo = Data()

    static func reset(playbackInfo: String) {
        lock.lock(); defer { lock.unlock() }
        requests = []
        self.playbackInfo = Data(playbackInfo.utf8)
    }
    static func snapshot() -> [(url: URL, method: String, headers: [String: String], body: Data?)] {
        lock.lock(); defer { lock.unlock() }
        return requests
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var body = request.httpBody
        if body == nil, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var data = Data(); var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
            body = data
        }
        let url = request.url!
        Self.lock.lock()
        Self.requests.append((url, request.httpMethod ?? "GET", request.allHTTPHeaderFields ?? [:], body))
        let info = Self.playbackInfo
        Self.lock.unlock()
        let path = url.path
        let json: Data
        var status = 200
        if path.hasSuffix("/Users/AuthenticateByName") {
            json = Data(#"{"AccessToken":"jf-token","User":{"Id":"user-1","Name":"Jon"}}"#.utf8)
        } else if path.hasSuffix("/PlaybackInfo") {
            json = info
        } else if path.hasSuffix("/System/Info/Public") {
            json = Data(#"{"ServerName":"Den","Version":"10.10.3","Id":"srv","ProductName":"Jellyfin Server"}"#.utf8)
        } else if path.contains("/Sessions/Playing") {
            json = Data(); status = 204
        } else {
            json = Data(#"{}"#.utf8); status = 404
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: json)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main
struct KyroXJellyfinTests {
    static let identity = MediaBrowserClientIdentity(client: "Kyro X", device: "iPhone", deviceID: "dev-1", version: "1.0")

    static func main() async throws {
        authorizationFormat()
        subpathResolution()
        try await jellyfinSignInAndPlayback()
        try await silosWireFormatIsUnchanged()
        factoryAndProbeRules()
        print("Kyro X Jellyfin tests passed")
    }

    static func authorizationFormat() {
        precondition(identity.authorization(token: nil)
            == #"MediaBrowser Client="Kyro X", Device="iPhone", DeviceId="dev-1", Version="1.0""#)
        precondition(identity.authorization(token: "t\"1")
            == #"MediaBrowser Client="Kyro X", Device="iPhone", DeviceId="dev-1", Version="1.0", Token="t\"1""#)
        let jellyfin = JellyfinAPIClient(serverURL: URL(string: "https://media.example.test")!, accessToken: "abc",
                                         clientIdentity: identity)
        precondition(jellyfin.authorizationHeader?.name == "Authorization")
        precondition(jellyfin.playbackHeaders["Authorization"]?.hasSuffix(#"Token="abc""#) == true)
        precondition(jellyfin.playbackHeaders["X-Emby-Authorization"] == nil)
        let silo = JellyfinAPIClient(serverURL: URL(string: "https://media.example.test")!, accessToken: "abc")
        precondition(silo.playbackHeaders == ["X-Emby-Authorization": "MediaBrowser Token=abc"])
        let signedOut = JellyfinAPIClient(serverURL: URL(string: "https://media.example.test")!, clientIdentity: identity)
        precondition(signedOut.playbackHeaders.isEmpty, "No credential, no playback header")
    }

    static func subpathResolution() {
        let sub = JellyfinAPIClient(serverURL: URL(string: "https://host.example.test/jellyfin")!)
        precondition(sub.resolve("Users/1/Views")?.absoluteString == "https://host.example.test/jellyfin/Users/1/Views")
        precondition(sub.resolve("/videos/1/master.m3u8?a=b")?.absoluteString
            == "https://host.example.test/jellyfin/videos/1/master.m3u8?a=b")
        precondition(sub.resolve("/jellyfin/videos/1/stream")?.absoluteString
            == "https://host.example.test/jellyfin/videos/1/stream", "An already-prefixed path is not doubled")
        let slash = JellyfinAPIClient(serverURL: URL(string: "https://host.example.test/jellyfin/")!)
        precondition(slash.resolve("System/Info")?.absoluteString == "https://host.example.test/jellyfin/System/Info")
        let root = JellyfinAPIClient(serverURL: URL(string: "https://host.example.test:8096")!)
        precondition(root.resolve("Users/1/Views")?.absoluteString == "https://host.example.test:8096/Users/1/Views")
        precondition(root.resolve("/videos/1/stream")?.absoluteString == "https://host.example.test:8096/videos/1/stream")

        let withKey = "/videos/1/master.m3u8?MediaSourceId=m&api_key=secret"
        precondition(try! sub.resolvedPlaybackURL(withKey).absoluteString
            == "https://host.example.test/jellyfin/videos/1/master.m3u8?MediaSourceId=m")
        precondition(try! sub.resolvedPlaybackURL(withKey, keepsCredentialQuery: true).absoluteString
            == "https://host.example.test/jellyfin/videos/1/master.m3u8?MediaSourceId=m&api_key=secret")
        do {
            _ = try sub.resolvedPlaybackURL("https://elsewhere.example.test/videos/1/stream")
            preconditionFailure("Cross-origin playback URLs must be rejected")
        } catch {}
    }

    static func jellyfinSignInAndPlayback() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [JellyfinStub.self]
        let http = URLSession(configuration: configuration)
        let adapter = SiloMediaServerAdapter(session: http, flavor: .jellyfin(identity))
        precondition(adapter.provider == .jellyfin)
        let server = URL(string: "https://host.example.test/jellyfin")!

        JellyfinStub.reset(playbackInfo: "{}")
        let session = try await adapter.authenticate(serverURL: server, username: "jon", password: "pw")
        precondition(session.userID == "user-1" && session.credential == "jf-token")
        let auth = JellyfinStub.snapshot().first!
        precondition(auth.url.absoluteString == "https://host.example.test/jellyfin/Users/AuthenticateByName")
        precondition(auth.headers["Authorization"]
            == #"MediaBrowser Client="Kyro X", Device="iPhone", DeviceId="dev-1", Version="1.0""#)
        precondition(auth.headers["X-Emby-Authorization"] == nil)

        // The stored credential round-trips for relaunch.
        let stored = try adapter.storedCredential(for: session)
        precondition(adapter.restoreSession(from: stored)?.serverURL == server)

        // Direct play of an MKV without a server-supplied URL: Jellyfin's static route, no token in the URL.
        JellyfinStub.reset(playbackInfo: """
        {"PlaySessionId":"ps-1","MediaSources":[{"Id":"ms-1","Container":"mkv","SupportsDirectPlay":true,
         "SupportsDirectStream":true,"SupportsTranscoding":true,
         "MediaStreams":[{"Type":"Video","Codec":"hevc","Width":3840,"Height":2160},{"Type":"Audio","Codec":"truehd"}]}]}
        """)
        let direct = try await adapter.playbackSource(session: session, itemID: "item-1")
        precondition(direct.mode == .directPlay)
        let directComponents = URLComponents(url: direct.url, resolvingAgainstBaseURL: false)!
        precondition(directComponents.path == "/jellyfin/Videos/item-1/stream")
        let query = Dictionary(uniqueKeysWithValues: (directComponents.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        precondition(query["Static"] == "true" && query["MediaSourceId"] == "ms-1"
            && query["DeviceId"] == "dev-1" && query["PlaySessionId"] == "ps-1")
        precondition(query.keys.allSatisfy { !["api_key", "apikey", "access_token"].contains($0.lowercased()) })
        precondition(direct.httpHeaders["Authorization"]?.hasSuffix(#"Token="jf-token""#) == true,
                     "Playback headers carry the Jellyfin token to the engine")
        precondition(direct.videoCodec == "hevc" && direct.resolution == "3840×2160")

        // The PlaybackInfo request advertised Aether's broad profile (MKV/HEVC/TrueHD), not MP4-only.
        let infoRequest = JellyfinStub.snapshot().first { $0.url.path.hasSuffix("/PlaybackInfo") }!
        precondition(infoRequest.url.path == "/jellyfin/Items/item-1/PlaybackInfo")
        let body = String(decoding: infoRequest.body ?? Data(), as: UTF8.self)
        precondition(body.contains("mkv") && body.contains("hevc") && body.contains("truehd"))
        precondition(infoRequest.headers["Authorization"]?.contains(#"Token="jf-token""#) == true)

        // Progress reporting uses the same server, path prefix and authorization.
        try await direct.reporting!.send(.progress(positionTicks: 600_000_000, isPaused: false))
        let report = JellyfinStub.snapshot().last!
        precondition(report.url.path == "/jellyfin/Sessions/Playing/Progress" && report.method == "POST")
        precondition(report.headers["Authorization"]?.contains(#"Token="jf-token""#) == true)
        let reportBody = try JSONSerialization.jsonObject(with: report.body ?? Data()) as! [String: Any]
        precondition(reportBody["ItemId"] as? String == "item-1" && reportBody["PlayMethod"] as? String == "DirectPlay")
        precondition(reportBody["PositionTicks"] as? Int == 600_000_000)

        // Transcoding keeps the server-issued api_key for HLS child requests and stays under the subpath.
        JellyfinStub.reset(playbackInfo: """
        {"PlaySessionId":"ps-2","MediaSources":[{"Id":"ms-2","Container":"rmvb","SupportsDirectPlay":false,
         "SupportsDirectStream":false,"SupportsTranscoding":true,
         "TranscodingUrl":"/videos/item-2/master.m3u8?MediaSourceId=ms-2&api_key=jf-token"}]}
        """)
        let hls = try await adapter.playbackSource(session: session, itemID: "item-2")
        precondition(hls.mode == .transcoding)
        precondition(hls.url.absoluteString
            == "https://host.example.test/jellyfin/videos/item-2/master.m3u8?MediaSourceId=ms-2&api_key=jf-token")
        precondition(hls.httpHeaders["Authorization"] != nil)

        // No playable source: a clear Jellyfin error, never a guessed URL.
        JellyfinStub.reset(playbackInfo: #"{"ErrorCode":"NotAllowed","MediaSources":[]}"#)
        do {
            _ = try await adapter.playbackSource(session: session, itemID: "item-3")
            preconditionFailure("Expected no playable stream")
        } catch let JellyfinAPIError.invalidPlayback(message) {
            precondition(message.contains("Jellyfin") && message.contains("NotAllowed"))
        }
    }

    static func silosWireFormatIsUnchanged() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [JellyfinStub.self]
        let adapter = SiloMediaServerAdapter(session: URLSession(configuration: configuration))
        precondition(adapter.provider == .silo)
        JellyfinStub.reset(playbackInfo: "{}")
        _ = try await adapter.authenticate(serverURL: URL(string: "https://silo.example.test")!, username: "a", password: "b")
        let auth = JellyfinStub.snapshot().first!
        precondition(auth.url.absoluteString == "https://silo.example.test/Users/AuthenticateByName")
        precondition(auth.headers["Authorization"] == nil, "Silo keeps its established header set")
    }

    static func factoryAndProbeRules() {
        precondition(MediaServerAdapterFactory.adapter(for: .silo, identity: identity)?.provider == .silo)
        precondition(MediaServerAdapterFactory.adapter(for: .jellyfin, identity: identity)?.provider == .jellyfin)
        precondition(MediaServerAdapterFactory.adapter(for: .plex, identity: identity) == nil)
        precondition(MediaServerAdapterFactory.adapter(for: .emby, identity: identity) == nil)
        precondition(MediaServerProvider.allCases.filter(\.isAvailable) == [.silo, .jellyfin])

        precondition(MediaServerAdapterFactory.warning(for: .jellyfin, productName: "Jellyfin Server") == nil)
        precondition(MediaServerAdapterFactory.warning(for: .jellyfin, productName: "Emby Server")?.contains("Emby") == true)
        precondition(MediaServerAdapterFactory.warning(for: .jellyfin, productName: nil)?.contains("Silo") == true)
        precondition(MediaServerAdapterFactory.warning(for: .silo, productName: nil) == nil)

        precondition(MediaServerAdapterFactory.normalizedServerURL("media.example.test:8096/")?.absoluteString
            == "https://media.example.test:8096")
        precondition(MediaServerAdapterFactory.normalizedServerURL(" http://host.example.test/jellyfin// ")?.absoluteString
            == "http://host.example.test/jellyfin")
        precondition(MediaServerAdapterFactory.normalizedServerURL("ftp://host") == nil)
        precondition(MediaServerAdapterFactory.normalizedServerURL("https://user:pw@host.example.test") == nil)
        precondition(MediaServerAdapterFactory.normalizedServerURL("") == nil)

        let defaults = UserDefaults(suiteName: "kyrox.tests.\(UUID().uuidString)")!
        let first = KyroXClientIdentity.current(defaults: defaults)
        let second = KyroXClientIdentity.current(defaults: defaults)
        precondition(first.deviceID == second.deviceID && !first.deviceID.isEmpty, "Device ID is stable per install")
        precondition(first.client == "Kyro X")
    }
}
