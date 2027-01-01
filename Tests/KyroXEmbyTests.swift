import Foundation

/// Emby integration test stub: verifies dedicated header format, reverse-proxy subpaths,
/// maxWidth image formatting (rejecting fillWidth), chapter marker extraction,
/// playback resolution, event-driven progress reporting, and connection store integration.
private final class EmbyStub: URLProtocol {
    static let lock = NSLock()
    nonisolated(unsafe) static var requests: [(url: URL, method: String, headers: [String: String], body: Data?)] = []
    nonisolated(unsafe) static var playbackInfo = Data()
    nonisolated(unsafe) static var statusOverrides: [String: Int] = [:]

    static func reset(playbackInfo: String, statusOverrides: [String: Int] = [:]) {
        lock.lock(); defer { lock.unlock() }
        requests = []
        self.playbackInfo = Data(playbackInfo.utf8)
        self.statusOverrides = statusOverrides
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
        let overrides = Self.statusOverrides
        Self.lock.unlock()

        let path = url.path
        var json: Data
        var status = 200

        if path.hasSuffix("/Users/AuthenticateByName") {
            json = Data(#"{"AccessToken":"emby-token-123","ServerId":"srv-emby-1","User":{"Id":"user-emby-1","Name":"Alice","Policy":{"EnableMediaPlayback":true}}}"#.utf8)
        } else if path.hasSuffix("/PlaybackInfo") {
            json = info
        } else if path.hasSuffix("/System/Info/Public") {
            json = Data(#"{"ServerName":"Vault","Version":"4.8.8.0","Id":"srv-emby-1","ProductName":"Emby Server"}"#.utf8)
        } else if path.contains("/Sessions/Playing") {
            json = Data(); status = 204
        } else if path.contains("/Videos/ActiveEncodings") {
            json = Data(); status = 204
        } else {
            json = Data(#"{}"#.utf8); status = 404
        }

        if let forced = overrides.first(where: { path.hasSuffix($0.key) })?.value {
            status = forced
            if !(200..<300).contains(forced) { json = Data(#"{"Message":"error"}"#.utf8) }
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
struct KyroXEmbyTests {
    static let identity = MediaBrowserClientIdentity(client: "Kyro X", device: "iPhone", deviceID: "dev-emby-1", version: "1.0")

    static func main() async throws {
        authorizationFormat()
        subpathResolution()
        artworkFormattingRejectsFillWidth()
        chapterMarkerExtraction()
        try await embySignInAndPlayback()
        try await rejectedCredentialsAreNormalized()
        try await signedInFailuresKeepTheSession()
        try await sessionRestoreAndKeychain()
        factoryAndProbeRules()
        embyDiscoveryAndConnectPayloads()
        print("Kyro X Emby tests passed")
    }

    static func stubbedSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [EmbyStub.self]
        return URLSession(configuration: configuration)
    }

    static let embySession = MediaServerSession(serverURL: URL(string: "https://emby.example.test")!,
                                                userID: "user-emby-1", userName: "Alice", credential: "emby-token-123")

    static func authorizationFormat() {
        let unauth = EmbyAPIClient(serverURL: URL(string: "https://emby.example.test")!, clientIdentity: identity)
        precondition(unauth.headers["X-Emby-Authorization"]?.contains("Client=\"Kyro X\"") == true)
        precondition(unauth.headers["X-Emby-Authorization"]?.contains("DeviceId=\"dev-emby-1\"") == true)
        precondition(unauth.headers["X-Emby-Token"] == nil, "No token before sign-in")
        precondition(unauth.headers["Authorization"] == nil, "Emby mandates X-Emby-Authorization, not standard Authorization")

        let auth = EmbyAPIClient(serverURL: URL(string: "https://emby.example.test")!, accessToken: "secret-token", clientIdentity: identity)
        precondition(auth.headers["X-Emby-Token"] == "secret-token")
        precondition(auth.headers["X-Emby-Authorization"]?.contains("DeviceId=\"dev-emby-1\"") == true)
        precondition(auth.headers["X-Application"] == "HayReel/1.0")
    }

    static func subpathResolution() {
        let root = EmbyAPIClient(serverURL: URL(string: "https://emby.example.test")!)
        precondition(root.resolve("Users/1/Views")?.absoluteString == "https://emby.example.test/Users/1/Views")
        precondition(root.resolve("/Videos/1/stream")?.absoluteString == "https://emby.example.test/Videos/1/stream")

        let sub = EmbyAPIClient(serverURL: URL(string: "https://emby.example.test/emby")!)
        precondition(sub.resolve("Users/1/Views")?.absoluteString == "https://emby.example.test/emby/Users/1/Views")
        precondition(sub.resolve("/Videos/1/stream")?.absoluteString == "https://emby.example.test/emby/Videos/1/stream")
    }

    static func artworkFormattingRejectsFillWidth() {
        let client = EmbyAPIClient(serverURL: URL(string: "https://emby.example.test")!)
        let primary = client.imageURL(itemID: "item-1", tag: "tag-1", maxWidth: 600)!.absoluteString
        precondition(primary.contains("maxWidth=600"), "Emby requires maxWidth")
        precondition(!primary.contains("fillWidth"), "fillWidth is invalid on Emby")
        precondition(primary.contains("tag=tag-1"))

        let backdrop = client.backdropURL(itemID: "item-1", tag: "tag-bg", maxWidth: 1200)!.absoluteString
        precondition(backdrop.contains("maxWidth=1200"))
        precondition(!backdrop.contains("fillWidth"))

        let thumb = client.thumbURL(itemID: "item-1", tag: "tag-th", maxWidth: 720)!.absoluteString
        precondition(thumb.contains("maxWidth=720"))
        precondition(!thumb.contains("fillWidth"))

        let person = client.personImageURL(personID: "actor-1", tag: "tag-p", maxWidth: 220)!.absoluteString
        precondition(person.contains("maxWidth=220"))
        precondition(!person.contains("fillWidth"))
    }

    static func chapterMarkerExtraction() {
        let chapters = [
            EmbyChapterInfo(startPositionTicks: 0, name: "Scene 1", markerType: "Chapter"),
            EmbyChapterInfo(startPositionTicks: 150_000_000, name: "Intro", markerType: "IntroStart"),
            EmbyChapterInfo(startPositionTicks: 950_000_000, name: "Intro End", markerType: "IntroEnd"),
            EmbyChapterInfo(startPositionTicks: 1_200_000_000, name: "Scene 2", markerType: "Chapter"),
            EmbyChapterInfo(startPositionTicks: 5_000_000_000, name: "Credits", markerType: "CreditsStart")
        ]

        let segments = EmbyAPIClient.extractMediaSegments(from: chapters, runtimeTicks: 6_000_000_000)
        precondition(segments.count == 2, "Expected 1 intro and 1 credits marker")

        let intro = segments.first { $0.kind == .intro }!
        precondition(abs(intro.startSeconds - 15.0) < 0.001)
        precondition(abs(intro.endSeconds - 95.0) < 0.001)

        let credits = segments.first { $0.kind == .credits }!
        precondition(abs(credits.startSeconds - 500.0) < 0.001)
        precondition(abs(credits.endSeconds - 600.0) < 0.001)

        // Invalid marker pairs (e.g. end before start) must not produce invalid segments
        let invalidChapters = [
            EmbyChapterInfo(startPositionTicks: 500_000_000, markerType: "IntroStart"),
            EmbyChapterInfo(startPositionTicks: 100_000_000, markerType: "IntroEnd")
        ]
        precondition(EmbyAPIClient.extractMediaSegments(from: invalidChapters).isEmpty)
    }

    static func embySignInAndPlayback() async throws {
        let adapter = EmbyMediaServerAdapter(session: stubbedSession(), identity: identity)
        EmbyStub.reset(playbackInfo: """
        {
            "PlaySessionId": "sess-emby-42",
            "MediaSources": [{
                "Id": "src-1",
                "Container": "mkv",
                "SupportsDirectPlay": true,
                "SupportsDirectStream": true,
                "SupportsTranscoding": true,
                "MediaStreams": [
                    {"Type": "Video", "Codec": "hevc", "Width": 3840, "Height": 2160},
                    {"Type": "Audio", "Codec": "eac3", "Channels": 6}
                ]
            }]
        }
        """)

        let session = try await adapter.authenticate(serverURL: URL(string: "https://emby.example.test")!,
                                                    username: "alice", password: "pwd")
        precondition(session.credential == "emby-token-123")
        precondition(session.userID == "user-emby-1")
        precondition(session.userName == "Alice")

        let source = try await adapter.playbackSource(session: session, itemID: "movie-99")
        precondition(source.mode == .directPlay)
        precondition(source.container == "mkv")
        precondition(source.videoCodec == "hevc")
        precondition(source.audioCodec == "eac3")
        precondition(source.resolution == "3840×2160")
        precondition(source.url.path.contains("/Videos/movie-99/stream"))
        precondition(source.url.query?.contains("Static=true") == true)
        precondition(source.url.query?.contains("MediaSourceId=src-1") == true)
        precondition(source.url.query?.contains("DeviceId=dev-emby-1") == true)
        precondition(source.httpHeaders["X-Emby-Token"] == "emby-token-123")

        // Progress reporting
        try await source.reporting?.send(.start(positionTicks: 0, isPaused: false))
        try await source.reporting?.send(.progress(positionTicks: 100_000_000, isPaused: false))
        try await source.reporting?.send(.stop(positionTicks: 200_000_000))

        let reqs = EmbyStub.snapshot()
        precondition(reqs.contains { $0.url.path == "/Sessions/Playing" && $0.method == "POST" })
        precondition(reqs.contains { $0.url.path == "/Sessions/Playing/Progress" && $0.method == "POST" })
        precondition(reqs.contains { $0.url.path == "/Sessions/Playing/Stopped" && $0.method == "POST" })

        // Check progress payload contains EventName
        let progressReq = reqs.first { $0.url.path == "/Sessions/Playing/Progress" }!
        let progressBody = String(decoding: progressReq.body ?? Data(), as: UTF8.self)
        precondition(progressBody.contains("\"EventName\":\"TimeUpdate\""), "Emby requires EventName in progress check-ins")
    }

    static func rejectedCredentialsAreNormalized() async throws {
        let adapter = EmbyMediaServerAdapter(session: stubbedSession(), identity: identity)
        for status in [401, 403] {
            EmbyStub.reset(playbackInfo: "{}", statusOverrides: ["/Users/AuthenticateByName": status])
            do {
                _ = try await adapter.authenticate(serverURL: URL(string: "https://emby.example.test")!,
                                                   username: "alice", password: "wrong")
                preconditionFailure("Rejected credentials should throw")
            } catch {
                precondition(adapter.isAuthenticationFailure(error), "Status \(status) must be recognized as auth failure")
            }
        }
    }

    static func signedInFailuresKeepTheSession() async throws {
        let adapter = EmbyMediaServerAdapter(session: stubbedSession(), identity: identity)
        EmbyStub.reset(playbackInfo: "{}", statusOverrides: ["/PlaybackInfo": 403])
        do {
            _ = try await adapter.playbackSource(session: embySession, itemID: "movie-1")
            preconditionFailure("403 should throw")
        } catch {
            precondition(!adapter.isAuthenticationFailure(error), "403 after sign-in must not sign out user")
            precondition(EmbyMediaServerAdapter.errorKind(error) == "forbidden")
        }

        EmbyStub.reset(playbackInfo: "{}", statusOverrides: ["/PlaybackInfo": 401])
        do {
            _ = try await adapter.playbackSource(session: embySession, itemID: "movie-1")
            preconditionFailure("401 should throw")
        } catch {
            precondition(adapter.isAuthenticationFailure(error), "401 after sign-in signals invalid token")
        }
    }

    static func sessionRestoreAndKeychain() async throws {
        let adapter = EmbyMediaServerAdapter(identity: identity)
        let session = embySession
        let stored = try adapter.storedCredential(for: session)
        let restored = adapter.restoreSession(from: stored)
        precondition(restored?.serverURL == session.serverURL)
        precondition(restored?.userID == session.userID)
        precondition(restored?.credential == session.credential)
        precondition(restored?.userName == session.userName)
    }

    static func factoryAndProbeRules() {
        precondition(MediaServerAdapterFactory.adapter(for: .emby, identity: identity)?.provider == .emby)
        precondition(MediaServerProvider.allCases.filter(\.isAvailable) == [.silo, .jellyfin, .emby])

        precondition(MediaServerAdapterFactory.warning(for: .emby, productName: "Emby Server") == nil)
        precondition(MediaServerAdapterFactory.warning(for: .emby, productName: "Jellyfin Server")?.contains("Jellyfin") == true)
        precondition(MediaServerAdapterFactory.warning(for: .jellyfin, productName: "Emby Server")?.contains("Emby") == true)
    }

    static func embyDiscoveryAndConnectPayloads() {
        let discoveryJSON = """
        {"Address": "http://192.168.1.150:8096", "Id": "disc-emby-1", "Name": "Home-Emby"}
        """
        let discovered = try! JSONDecoder().decode(DiscoveredEmbyServer.self, from: Data(discoveryJSON.utf8))
        precondition(discovered.name == "Home-Emby")
        precondition(discovered.address == "http://192.168.1.150:8096")
        precondition(discovered.id == "disc-emby-1")
        precondition(discovered.normalizedURL?.absoluteString == "http://192.168.1.150:8096")

        let connectServerJSON = """
        {
            "AccessKey": "ak-123",
            "SystemId": "sys-99",
            "Name": "Cloud Emby",
            "Url": "https://remote.example.test:8920",
            "LocalAddress": "http://192.168.1.100:8096"
        }
        """
        let server = try! JSONDecoder().decode(EmbyConnectServer.self, from: Data(connectServerJSON.utf8))
        precondition(server.name == "Cloud Emby")
        precondition(server.localAddress == "http://192.168.1.100:8096")
        precondition(server.accessKey == "ak-123")
    }
}
