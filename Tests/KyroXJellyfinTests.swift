import Foundation

/// Standalone Jellyfin: authorization format, reverse-proxy subpaths, playback URL resolution,
/// header propagation into PlaybackSource, progress reporting and provider/factory rules.
private final class JellyfinStub: URLProtocol {
    static let lock = NSLock()
    nonisolated(unsafe) static var requests: [(url: URL, method: String, headers: [String: String], body: Data?)] = []
    nonisolated(unsafe) static var playbackInfo = Data()
    /// Status codes forced for a route, keyed by path suffix (`/Users/AuthenticateByName`).
    nonisolated(unsafe) static var statusOverrides: [String: Int] = [:]
    nonisolated(unsafe) static var bodyOverrides: [String: String] = [:]

    static func reset(playbackInfo: String = "{}", statusOverrides: [String: Int] = [:],
                      bodyOverrides: [String: String] = [:]) {
        lock.lock(); defer { lock.unlock() }
        requests = []
        self.playbackInfo = Data(playbackInfo.utf8)
        self.statusOverrides = statusOverrides
        self.bodyOverrides = bodyOverrides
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
        let bodies = Self.bodyOverrides
        let pollCount = Self.requests.filter { $0.url.path.hasSuffix("/QuickConnect/Connect") }.count
        Self.lock.unlock()
        let path = url.path
        var json: Data
        var status = 200
        // Synthetic fields from the 10.10.7 and 10.11.0 OpenAPI contracts; no live credentials.
        if path.hasSuffix("/Users/AuthenticateByName") || path.hasSuffix("/Users/AuthenticateWithQuickConnect") {
            json = Data(#"{"AccessToken":"jf-token","User":{"Id":"user-1","Name":"Jon"}}"#.utf8)
        } else if path.hasSuffix("/QuickConnect/Enabled") {
            json = Data("true".utf8)
        } else if path.hasSuffix("/QuickConnect/Initiate") {
            json = Data(#"{"Code":"012345","Secret":"fixture+secret&value","Authenticated":false}"#.utf8)
        } else if path.hasSuffix("/QuickConnect/Connect") {
            json = Data(#"{"Secret":"fixture+secret&value","Authenticated":\#(pollCount >= 2)}"#.utf8)
        } else if path.hasSuffix("/Users/Me") {
            json = Data(#"{"Id":"user-1","Name":"Jon"}"#.utf8)
        } else if path.hasSuffix("/Sessions/Logout") {
            json = Data(); status = 204
        } else if path.hasSuffix("/PlaybackInfo") {
            json = info
        } else if path.hasSuffix("/System/Info/Public") {
            json = Data(#"{"ServerName":"Den","Version":"10.10.3","Id":"srv","ProductName":"Jellyfin Server"}"#.utf8)
        } else if path.contains("/Sessions/Playing") {
            json = Data(); status = 204
        } else if path.hasSuffix("/System/Info") {
            json = Data(#"{"ServerName":"Fixture","Version":"10.11.0"}"#.utf8)
        } else if path.contains("/Items") || path.hasSuffix("/Views") || path.hasSuffix("/Shows/NextUp") || path.hasSuffix("/Genres") {
            json = Data(#"{"Items":[],"TotalRecordCount":0}"#.utf8)
        } else {
            json = Data(#"{}"#.utf8); status = 404
        }
        if let body = bodies.first(where: { path.hasSuffix($0.key) })?.value { json = Data(body.utf8) }
        if let forced = overrides.first(where: { path.hasSuffix($0.key) })?.value {
            status = forced
            // An error body that echoes secrets must never surface in errors or logs.
            if !(200..<300).contains(forced) { json = Data(#"{"Message":"denied api_key=jf-token"}"#.utf8) }
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: json)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private final class JellyfinFixtureMetadata: ConnectionMetadataStorage {
    var values: [String: Data] = [:]
    func read(key: String) throws -> Data? { values[key] }
    func write(_ data: Data, key: String) throws { values[key] = data }
}

private final class JellyfinFixtureCredentials: SessionStorage {
    var values = ["session": "untouched legacy value"]
    func read(account: String) -> String? { values[account] }
    func save(_ value: String, account: String) throws { values[account] = value }
    func delete(account: String) { values[account] = nil }
}

@main
struct KyroXJellyfinTests {
    static let identity = MediaBrowserClientIdentity(client: "Kyro X", device: "iPhone", deviceID: "dev-1", version: "1.0")

    static func main() async throws {
        authorizationFormat()
        subpathResolution()
        try await jellyfinSignInAndPlayback()
        try await quickConnectContract()
        try await quickConnectFailures()
        try await quickConnectCancellation()
        try await savedSessionLifecycle()
        try await quickConnectSavedConnection()
        try await rejectedCredentialsAreNormalized()
        try await signedInFailuresKeepTheSession()
        try await wrongListenerIsExplained()
        try await mp4DemuxerListDirectPlays()
        try await selectionDiagnosticsAreSanitized()
        try await silosWireFormatIsUnchanged()
        try legacyCredentialCompatibility()
        factoryAndProbeRules()
        print("Kyro X Jellyfin tests passed")
    }

    static func stubbedSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [JellyfinStub.self]
        return URLSession(configuration: configuration)
    }

    static let jellyfinSession = MediaServerSession(serverURL: URL(string: "https://host.example.test")!,
                                                    userID: "user-1", userName: "Jon", credential: "jf-token")

    static let proxy = URL(string: "https://fixture.invalid:8443/media/jellyfin/")!

    @MainActor
    static func quickConnectContract() async throws {
        JellyfinStub.reset()
        let api = JellyfinAPIClient(serverURL: proxy, clientIdentity: identity, session: stubbedSession())
        var code: String?
        let result = try await api.quickConnect(onCode: { code = $0 }, pollInterval: .zero)
        precondition(code == "012345" && result.accessToken == "jf-token")
        let requests = JellyfinStub.snapshot()
        precondition(requests.map(\.method) == ["GET", "POST", "GET", "GET", "POST"])
        precondition(requests.map { $0.url.path } == [
            "/QuickConnect/Enabled", "/QuickConnect/Initiate", "/QuickConnect/Connect",
            "/QuickConnect/Connect", "/Users/AuthenticateWithQuickConnect"
        ].map { "/media/jellyfin" + $0 })
        precondition(requests.allSatisfy { $0.url.host == proxy.host && $0.url.port == 8443 })
        precondition(requests[2].url.absoluteString.contains("secret=fixture%2Bsecret%26value"))
        let body = try JSONDecoder().decode([String: String].self, from: requests[4].body!)
        precondition(body == ["Secret": "fixture+secret&value"])
        precondition(requests.allSatisfy { $0.headers["Authorization"]?.contains("Token=") == false })
        precondition(requests.allSatisfy { $0.headers["Cache-Control"] == "no-store" })

        let adapter = JellyfinMediaServerAdapter(session: stubbedSession(), identity: identity)
        let context = MediaServerSession(serverURL: proxy, userID: result.user.id,
                                         userName: result.user.name, credential: result.accessToken)
        let verified = try await adapter.validateJellyfinSession(context)
        precondition(verified.id == "user-1")
        try await adapter.endJellyfinSession(context)
        let authenticated = Array(JellyfinStub.snapshot().suffix(2))
        precondition(authenticated.map(\.method) == ["GET", "POST"])
        precondition(authenticated.map { $0.url.path } == ["/media/jellyfin/Users/Me", "/media/jellyfin/Sessions/Logout"])
        precondition(authenticated.allSatisfy { $0.headers["Authorization"]?.contains("Token=\"jf-token\"") == true })
    }

    static func quickConnectFailures() async throws {
        let api = JellyfinAPIClient(serverURL: proxy, clientIdentity: identity, session: stubbedSession())
        JellyfinStub.reset(bodyOverrides: ["/QuickConnect/Enabled": "false"])
        do {
            _ = try await api.quickConnect(onCode: { _ in preconditionFailure("No code expected") })
            preconditionFailure("Disabled")
        } catch JellyfinConnectionError.quickConnectDisabled {}
        precondition(JellyfinStub.snapshot().count == 1)

        JellyfinStub.reset(statusOverrides: ["/QuickConnect/Connect": 404])
        do {
            _ = try await api.quickConnect(onCode: { _ in }, pollInterval: .zero)
            preconditionFailure("Expired server-side code")
        } catch JellyfinConnectionError.quickConnectExpired {}
        precondition(JellyfinStub.snapshot().count == 3)

        JellyfinStub.reset()
        do {
            _ = try await api.quickConnect(onCode: { _ in }, timeout: .zero, pollInterval: .zero)
            preconditionFailure("Expired local deadline")
        } catch JellyfinConnectionError.quickConnectExpired {}
        precondition(JellyfinStub.snapshot().count == 2)

        JellyfinStub.reset(statusOverrides: ["/Users/AuthenticateWithQuickConnect": 400])
        do {
            _ = try await api.quickConnect(onCode: { _ in }, pollInterval: .zero)
            preconditionFailure("Rejected exchange")
        } catch JellyfinConnectionError.quickConnectExchangeRejected {}
    }

    static func quickConnectCancellation() async throws {
        JellyfinStub.reset()
        let api = JellyfinAPIClient(serverURL: proxy, clientIdentity: identity, session: stubbedSession())
        let (codes, continuation) = AsyncStream<String>.makeStream()
        let task = Task {
            try await api.quickConnect(onCode: { continuation.yield($0) }, pollInterval: .seconds(30))
        }
        for await code in codes {
            precondition(code == "012345")
            break
        }
        task.cancel()
        do {
            _ = try await task.value
            preconditionFailure("Cancelled flow completed")
        } catch is CancellationError {}
        precondition(JellyfinStub.snapshot().count == 2, "Cancelled challenge must not poll or exchange")
    }

    @MainActor
    static func savedSessionLifecycle() async throws {
        let credentials = JellyfinFixtureCredentials()
        let store = try ConnectionStore(metadata: JellyfinFixtureMetadata(), credentials: credentials)
        let adapter = JellyfinMediaServerAdapter(session: stubbedSession(), identity: identity)
        func service(restore: Bool = true) -> LibraryService {
            LibraryService(keychain: credentials, connectionStore: store, adapter: adapter,
                           introDB: nil, restoresActiveSession: restore)
        }
        JellyfinStub.reset()
        let login = service(restore: false)
        login.serverURL = proxy
        await login.login(username: "Jon", password: "fixture-password")
        precondition(login.isAuthenticated && store.connections.map(\.provider) == [.jellyfin])
        let id = try unwrap(store.activeConnectionID)
        let original = try unwrap(store.credential(for: id))
        precondition(credentials.values["session"] == "untouched legacy value")
        precondition(JellyfinStub.snapshot().map { $0.url.path } == [
            "/media/jellyfin/Users/AuthenticateByName", "/media/jellyfin/Users/Me"
        ])
        precondition(store.activeConnection?.serverURL == proxy.absoluteString)

        for status in [403, 503] {
            JellyfinStub.reset(statusOverrides: ["/Users/Me": status])
            let restored = service()
            precondition(!restored.isAuthenticated)
            await restored.restoreSavedSessionIfNeeded()
            precondition(!restored.isAuthenticated && restored.canRetryJellyfinValidation)
            precondition(store.credential(for: id) == original)
        }
        JellyfinStub.reset(bodyOverrides: ["/Users/Me": #"{"Id":"another-user","Name":"Other"}"#])
        let mismatch = service()
        await mismatch.restoreSavedSessionIfNeeded()
        precondition(!mismatch.isAuthenticated && store.credential(for: id) == original)

        JellyfinStub.reset()
        let valid = service()
        await valid.restoreSavedSessionIfNeeded()
        precondition(valid.isAuthenticated && store.credential(for: id) == original)

        JellyfinStub.reset(statusOverrides: ["/Users/Me": 401])
        let revoked = service()
        await revoked.restoreSavedSessionIfNeeded()
        precondition(!revoked.isAuthenticated && !revoked.canRetryJellyfinValidation)
        precondition(store.credential(for: id) == nil && store.activeConnectionID == id)
        precondition(credentials.values["session"] == "untouched legacy value")
    }

    private static func unwrap<T>(_ value: T?) throws -> T {
        guard let value else { throw JellyfinAPIError.invalidResponse("Missing fixture value") }
        return value
    }

    @MainActor
    static func quickConnectSavedConnection() async throws {
        let credentials = JellyfinFixtureCredentials()
        let store = try ConnectionStore(metadata: JellyfinFixtureMetadata(), credentials: credentials)
        let old = #"{"serverURL":"https://fixture.invalid:8443/media/jellyfin/","token":"previous-fixture-token","userID":"user-1","userName":"Jon"}"#
        let connection = try store.saveSession(old, provider: .jellyfin, connectionID: nil, displayName: "Fixture",
                                               serverURL: proxy.absoluteString, serverID: "fixture-server", userID: "user-1")
        let adapter = JellyfinMediaServerAdapter(session: stubbedSession(), identity: identity)
        let service = LibraryService(keychain: credentials, connectionStore: store, adapter: adapter,
                                     introDB: nil, restoresActiveSession: false)
        service.serverURL = proxy
        service.reauthenticatingConnectionID = connection.id
        JellyfinStub.reset()
        let (codes, signal) = AsyncStream<String>.makeStream()
        let cancelled = Task { await service.loginJellyfinQuickConnect(shouldCommit: { true }) { signal.yield($0) } }
        for await code in codes {
            precondition(code == "012345")
            break
        }
        cancelled.cancel()
        await cancelled.value
        precondition(!service.isAuthenticated && store.credential(for: connection.id) == old)
        precondition(JellyfinStub.snapshot().count == 2)

        JellyfinStub.reset(bodyOverrides: [
            "/QuickConnect/Connect": #"{"Secret":"fixture+secret&value","Authenticated":true}"#
        ])
        await service.loginJellyfinQuickConnect(shouldCommit: { true }) { _ in }
        precondition(service.isAuthenticated)
        precondition(store.connections.count == 1 && store.activeConnectionID == connection.id)
        precondition(store.activeConnection?.serverID == "fixture-server")
        precondition(store.credential(for: connection.id)?.contains("jf-token") == true)
        precondition(credentials.values["session"] == "untouched legacy value")
        precondition(JellyfinStub.snapshot().last?.url.path == "/media/jellyfin/Users/Me")
    }

    /// Sign-in: 401 and 403 are both a refused sign-in, for Jellyfin and Silo flavors alike.
    static func rejectedCredentialsAreNormalized() async throws {
        let adapters: [any MediaServerAdapter] = [
            JellyfinMediaServerAdapter(session: stubbedSession(), identity: identity),
            SiloMediaServerAdapter(session: stubbedSession())
        ]
        for adapter in adapters {
            for status in [401, 403] {
                JellyfinStub.reset(playbackInfo: "{}", statusOverrides: ["/Users/AuthenticateByName": status])
                do {
                    _ = try await adapter.authenticate(serverURL: URL(string: "https://host.example.test")!,
                                                       username: "user", password: "not-logged")
                    preconditionFailure("Expected rejected credentials to fail")
                } catch {
                    precondition(adapter.isAuthenticationFailure(error), "HTTP \(status) must be recognized as an auth failure")
                    precondition(error.localizedDescription == "Authentication was rejected by the server.",
                                 "Auth diagnostics must not expose response bodies or credentials")
                }
            }
        }
    }

    /// Signed in: only 401 ends the session. A 403 (account may not play/transcode) stays a
    /// visible error and must not send the user back to sign-in.
    static func signedInFailuresKeepTheSession() async throws {
        let adapter = JellyfinMediaServerAdapter(session: stubbedSession(), identity: identity)
        JellyfinStub.reset(playbackInfo: "{}", statusOverrides: ["/PlaybackInfo": 401])
        do { _ = try await adapter.playbackSource(session: jellyfinSession, itemID: "item-1"); preconditionFailure("401") }
        catch { precondition(adapter.isAuthenticationFailure(error)) }

        JellyfinStub.reset(playbackInfo: "{}", statusOverrides: ["/PlaybackInfo": 403])
        do { _ = try await adapter.playbackSource(session: jellyfinSession, itemID: "item-1"); preconditionFailure("403") }
        catch {
            precondition(!adapter.isAuthenticationFailure(error), "403 after sign-in must not sign the user out")
            precondition(JellyfinMediaServerAdapter.errorKind(error) == "forbidden")
            precondition(error.localizedDescription.contains("403") && !error.localizedDescription.contains("jf-token"))
        }

        JellyfinStub.reset(playbackInfo: "{}", statusOverrides: ["/PlaybackInfo": 500])
        do { _ = try await adapter.playbackSource(session: jellyfinSession, itemID: "item-1"); preconditionFailure("500") }
        catch {
            precondition(!adapter.isAuthenticationFailure(error))
            precondition(JellyfinMediaServerAdapter.errorKind(error) == "http_500")
        }
    }

    /// A Silo native-API/web port (or a missing proxy subpath) answers 404 on MediaBrowser
    /// routes. Sign-in and "Test connection" explain that instead of a bare "HTTP 404".
    static func wrongListenerIsExplained() async throws {
        let adapter = SiloMediaServerAdapter(session: stubbedSession())
        JellyfinStub.reset(playbackInfo: "{}", statusOverrides: ["/Users/AuthenticateByName": 404])
        do {
            _ = try await adapter.authenticate(serverURL: URL(string: "https://silo.example.test:8090")!,
                                               username: "a", password: "b")
            preconditionFailure("Expected missing sign-in route")
        } catch {
            precondition(!adapter.isAuthenticationFailure(error))
            guard case JellyfinAPIError.signInRouteMissing(404) = error else { preconditionFailure("\(error)") }
            precondition(error.localizedDescription.contains("8096"))
        }

        JellyfinStub.reset(playbackInfo: "{}", statusOverrides: ["/System/Info/Public": 404])
        do {
            _ = try await MediaServerAdapterFactory.probe(provider: .silo, serverURL: URL(string: "https://silo.example.test:8090")!,
                                                          session: stubbedSession())
            preconditionFailure("Expected probe failure")
        } catch {
            guard case JellyfinAPIError.signInRouteMissing(404) = error else { preconditionFailure("\(error)") }
        }
    }

    /// Jellyfin reports many MP4 files with ffprobe's demuxer list as the container. Those must
    /// direct play through Aether rather than fall through to a server transcode.
    static func mp4DemuxerListDirectPlays() async throws {
        let adapter = JellyfinMediaServerAdapter(session: stubbedSession(), identity: identity)
        JellyfinStub.reset(playbackInfo: """
        {"PlaySessionId":"ps-9","MediaSources":[{"Id":"ms-9","Container":"mov,mp4,m4a,3gp,3g2,mj2",
         "SupportsDirectPlay":true,"SupportsDirectStream":false,"SupportsTranscoding":true,
         "TranscodingUrl":"/videos/item-9/master.m3u8?api_key=jf-token",
         "MediaStreams":[{"Type":"Video","Codec":"h264","Width":1920,"Height":1080}]}]}
        """)
        let source = try await adapter.playbackSource(session: jellyfinSession, itemID: "item-9")
        precondition(source.mode == .directPlay, "MP4 demuxer list must direct play, got \(source.mode)")
        precondition(source.container == "mp4")
        precondition(URLComponents(url: source.url, resolvingAgainstBaseURL: false)?.path == "/Videos/item-9/stream")

        let unknown = try JSONDecoder().decode(JellyfinMediaSource.self, from: Data(#"""
        {"Id":"x","Container":"rmvb","SupportsDirectPlay":true,"SupportsDirectStream":false,"SupportsTranscoding":false}
        """#.utf8))
        precondition(!unknown.isAetherCompatible)
        let matroska = try JSONDecoder().decode(JellyfinMediaSource.self, from: Data(#"""
        {"Id":"y","Container":"matroska,webm","SupportsDirectPlay":true,"SupportsDirectStream":false,"SupportsTranscoding":false}
        """#.utf8))
        precondition(matroska.isAetherCompatible && matroska.displayContainer == "matroska")
    }

    /// The PlaybackInfo selection log line carries flags and codec names only.
    static func selectionDiagnosticsAreSanitized() async throws {
        let json = """
        {"PlaySessionId":"secret-session","ErrorCode":"api_key=jf-token","MediaSources":[{"Id":"secret-source",
         "Container":"mkv","SupportsDirectPlay":false,"SupportsDirectStream":true,"SupportsTranscoding":true,
         "DirectStreamUrl":"/videos/secret-item/stream.mkv?api_key=jf-token",
         "TranscodingUrl":"/videos/secret-item/master.m3u8?api_key=jf-token"}]}
        """
        let info = try JSONDecoder().decode(JellyfinPlaybackInfo.self, from: Data(json.utf8))
        let client = JellyfinAPIClient(serverURL: URL(string: "https://host.example.test")!, accessToken: "jf-token",
                                       clientIdentity: identity)
        let source = try JellyfinPlaybackSourceSelector.select(from: info, client: client, itemID: "secret-item",
                                                               deviceID: "dev-1")
        let summary = PlaybackSelectionDiagnostics.summary(info, provider: "jellyfin", chosen: source)
        for secret in ["jf-token", "api_key", "secret", "host.example.test", "dev-1", "/videos"] {
            precondition(!summary.contains(secret), "Diagnostics leaked \(secret): \(summary)")
        }
        precondition(summary.contains("mode=directStream") && summary.contains("error=redacted")
            && summary.contains("dsURL=true") && summary.contains("authHeader=true"), summary)
        let none = PlaybackSelectionDiagnostics.summary(info, provider: "silo", chosen: nil)
        precondition(none.contains("mode=none") && none.contains("sources=1"))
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
        let adapter = JellyfinMediaServerAdapter(session: http, identity: identity)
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
        // Silo sign-in first probes the public native-API endpoint (no credentials), then posts
        // to the MediaBrowser route; the wire format check applies to the sign-in request.
        let auth = JellyfinStub.snapshot().first { $0.url.path.hasSuffix("/Users/AuthenticateByName") }!
        precondition(auth.url.absoluteString == "https://silo.example.test/Users/AuthenticateByName")
        precondition(auth.headers["Authorization"] == nil, "Silo keeps its established header set")
    }

    static func factoryAndProbeRules() {
        let silo = MediaServerAdapterFactory.adapter(for: .silo, identity: { preconditionFailure("Silo must not initialize Jellyfin identity") }())
        let jellyfin = MediaServerAdapterFactory.adapter(for: .jellyfin, identity: identity)
        precondition(silo is SiloMediaServerAdapter && silo?.provider == .silo)
        precondition(jellyfin is JellyfinMediaServerAdapter && jellyfin?.provider == .jellyfin)
        precondition(!(silo is JellyfinMediaServerAdapter) && !(jellyfin is SiloMediaServerAdapter))
        precondition(MediaServerAdapterFactory.adapter(for: .plex, identity: identity) == nil)
        precondition(MediaServerAdapterFactory.adapter(for: .emby, identity: identity)?.provider == .emby)
        precondition(MediaServerProvider.allCases.filter(\.isAvailable) == [.silo, .jellyfin, .emby])

        precondition(MediaServerAdapterFactory.warning(for: .jellyfin, productName: "Jellyfin Server") == nil)
        precondition(MediaServerAdapterFactory.warning(for: .jellyfin, productName: "Emby Server")?.contains("Emby") == true)
        precondition(MediaServerAdapterFactory.warning(for: .emby, productName: "Emby Server") == nil)
        precondition(MediaServerAdapterFactory.warning(for: .emby, productName: "Jellyfin Server")?.contains("Jellyfin") == true)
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
        precondition(first.client == "HayReel")
    }

    static func legacyCredentialCompatibility() throws {
        let legacy = #"{"serverURL":"https://fixture.invalid/media","token":"fixture-token","userID":"1","userName":"Fixture"}"#
        let fields = try JSONDecoder().decode([String: String].self, from: Data(legacy.utf8))
        for provider in [MediaServerProvider.jellyfin, .silo] {
            let adapter = try unwrap(MediaServerAdapterFactory.adapter(for: provider, identity: identity))
            let restored = try unwrap(adapter.restoreSession(from: legacy))
            let saved = try adapter.storedCredential(for: restored)
            let roundTrip = try JSONDecoder().decode([String: String].self, from: Data(saved.utf8))
            precondition(roundTrip == fields)
        }
    }
}
