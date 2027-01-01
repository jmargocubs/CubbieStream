import Foundation
import OSLog

enum JellyfinAPIError: LocalizedError {
    case invalidServerURL
    case unauthorized
    case requestFailed(Int)
    case decodingFailed(endpoint: String, details: String)
    case invalidResponse(String)
    case invalidPlayback(String)
    /// HTTP 403 on an already signed-in request: the account lacks a permission (playback,
    /// transcoding, a library). Deliberately not `.unauthorized`, which signs the user out.
    case forbidden
    /// `Users/AuthenticateByName` is absent (HTTP 404/405): the address is not a
    /// MediaBrowser-compatible listener, for example Silo's native API port.
    case signInRouteMissing(Int)

    var errorDescription: String? {
        switch self {
        case .invalidServerURL: "Enter a valid server URL."
        case .unauthorized: "Authentication was rejected by the server."
        case .forbidden: "The server refused this request for this account (HTTP 403). Check the account's playback and library permissions."
        case .signInRouteMissing(let status): "This address does not answer as a Jellyfin-compatible server (HTTP \(status)). For Silo, use the Jellyfin-compatible address (port 8096 by default), not the Silo web/API port."
        case .requestFailed(let status): "The server returned HTTP \(status)."
        case .decodingFailed(let endpoint, let details): "Could not decode \(endpoint): \(details)"
        case .invalidResponse(let message), .invalidPlayback(let message): message
        }
    }
}

/// How a client identifies itself to a MediaBrowser-protocol server (Jellyfin, later Emby).
/// Jellyfin ties sessions and tokens to `deviceID`, so it must stay stable per installation.
struct MediaBrowserClientIdentity: Equatable, Sendable {
    let client: String
    let device: String
    let deviceID: String
    let version: String

    /// `MediaBrowser Client="…", Device="…", DeviceId="…", Version="…"[, Token="…"]`, the
    /// format Jellyfin documents for the `Authorization` header.
    func authorization(token: String?) -> String {
        func quoted(_ value: String) -> String {
            value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        }
        var value = "MediaBrowser Client=\"\(quoted(client))\", Device=\"\(quoted(device))\", "
            + "DeviceId=\"\(quoted(deviceID))\", Version=\"\(quoted(version))\""
        if let token { value += ", Token=\"\(quoted(token))\"" }
        return value
    }
}

/// One client for MediaBrowser-protocol servers. With `clientIdentity == nil` it keeps the
/// established Silo wire format (`X-Emby-Authorization: MediaBrowser Token=…`). With an identity
/// it speaks genuine Jellyfin (`Authorization: MediaBrowser Client=…, DeviceId=…, Token=…`).
struct JellyfinAPIClient {
    private static let playbackLogger = Logger(subsystem: "com.cubbiestream.app", category: "PlaybackTransport")
    var serverURL: URL
    var accessToken: String?
    var clientIdentity: MediaBrowserClientIdentity?
    private let session: URLSession

    init(serverURL: URL, accessToken: String? = nil, clientIdentity: MediaBrowserClientIdentity? = nil,
         session: URLSession = .shared) {
        self.serverURL = serverURL
        self.accessToken = accessToken
        self.clientIdentity = clientIdentity
        self.session = session
    }

    /// The authorization header for this client, if any. Silo keeps its legacy header name.
    var authorizationHeader: (name: String, value: String)? {
        if let clientIdentity {
            return ("Authorization", clientIdentity.authorization(token: accessToken))
        }
        return accessToken.map { ("X-Emby-Authorization", "MediaBrowser Token=\($0)") }
    }

    /// Resolves a server-relative path without dropping a reverse-proxy subpath. For a server
    /// at `https://host/jellyfin`, `Users/1/Views` and `/videos/1/master.m3u8` both stay under
    /// `/jellyfin`. Absolute URLs are returned unchanged (callers check their origin).
    func resolve(_ path: String) -> URL? {
        if let absolute = URL(string: path), absolute.scheme != nil { return absolute }
        let basePath = serverURL.path.hasSuffix("/") ? String(serverURL.path.dropLast()) : serverURL.path
        var directory = URLComponents(url: serverURL, resolvingAgainstBaseURL: false)
        directory?.path = basePath + "/"
        directory?.query = nil
        guard let base = directory?.url else { return nil }
        if path.hasPrefix("/") {
            if !basePath.isEmpty, path == basePath || path.hasPrefix(basePath + "/") {
                return URL(string: path, relativeTo: base)?.absoluteURL
            }
            return URL(string: String(path.dropFirst()), relativeTo: base)?.absoluteURL
        }
        return URL(string: path, relativeTo: base)?.absoluteURL
    }

    func serverInfo() async throws -> JellyfinServerInfo {
        try await request(path: "System/Info")
    }

    /// Unauthenticated reachability and identity probe used by "Test connection".
    func publicServerInfo() async throws -> JellyfinServerInfo {
        try await request(path: "System/Info/Public", timeoutInterval: 10)
    }

    func authenticate(username: String, password: String) async throws -> JellyfinAuthResponse {
        var request = try makeRequest(path: "Users/AuthenticateByName", method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["Username": username, "Pw": password])
        let (data, response) = try await authenticationData(for: request)
        guard let http = response as? HTTPURLResponse else { throw JellyfinAPIError.decodingFailed(endpoint: "POST /Users/AuthenticateByName", details: "Missing HTTP response.") }
        guard (200..<300).contains(http.statusCode) else {
            // At sign-in, 403 means the credentials or account were refused (disabled user,
            // proxy auth), so it is reported as a rejected sign-in.
            if http.statusCode == 401 || http.statusCode == 403 { throw JellyfinAPIError.unauthorized }
            if http.statusCode == 404 || http.statusCode == 405 { throw JellyfinAPIError.signInRouteMissing(http.statusCode) }
            throw JellyfinAPIError.requestFailed(http.statusCode)
        }
        let result = try decode(JellyfinAuthResponse.self, from: data, endpoint: "POST /Users/AuthenticateByName")
        if clientIdentity != nil { try Self.checkAuthenticationResult(result) }
        return result
    }

    func quickConnect(onCode: @MainActor (String) -> Void, timeout: Duration = .seconds(600),
                      pollInterval: Duration = .seconds(2)) async throws -> JellyfinAuthResponse {
        let enabled: Bool = try await authenticationRequest("QuickConnect/Enabled")
        guard enabled else { throw JellyfinConnectionError.quickConnectDisabled }
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        let challenge: JellyfinQuickConnectChallenge
        do {
            challenge = try await authenticationRequest("QuickConnect/Initiate", method: "POST")
        } catch JellyfinAPIError.unauthorized {
            throw JellyfinConnectionError.quickConnectDisabled
        }
        guard challenge.code.utf8.count == 6, !challenge.secret.isEmpty else {
            throw JellyfinConnectionError.invalidAuthenticationResult
        }
        try Task.checkCancellation()
        guard clock.now < deadline else { throw JellyfinConnectionError.quickConnectExpired }
        await onCode(challenge.code)
        var query = URLComponents()
        query.queryItems = [URLQueryItem(name: "secret", value: challenge.secret)]
        let pollPath = "QuickConnect/Connect" + (query.string ?? "").replacingOccurrences(of: "+", with: "%2B")
        while true {
            try await clock.sleep(until: min(deadline, clock.now.advanced(by: pollInterval)))
            guard clock.now < deadline else { throw JellyfinConnectionError.quickConnectExpired }
            let status: JellyfinQuickConnectStatus
            do {
                status = try await authenticationRequest(pollPath)
            } catch JellyfinAPIError.requestFailed(404) {
                throw JellyfinConnectionError.quickConnectExpired
            } catch JellyfinAPIError.unauthorized {
                throw JellyfinConnectionError.quickConnectDisabled
            }
            guard clock.now < deadline else { throw JellyfinConnectionError.quickConnectExpired }
            guard status.authenticated else { continue }
            guard status.secret == challenge.secret else { throw JellyfinConnectionError.invalidAuthenticationResult }
            let result: JellyfinAuthResponse
            do {
                result = try await authenticationRequest("Users/AuthenticateWithQuickConnect", method: "POST",
                                                         body: JSONEncoder().encode(["Secret": challenge.secret]))
            } catch JellyfinAPIError.requestFailed(400) {
                throw JellyfinConnectionError.quickConnectExchangeRejected
            }
            guard clock.now < deadline else { throw JellyfinConnectionError.quickConnectExpired }
            try Self.checkAuthenticationResult(result)
            return result
        }
    }

    func validateSession(userID: String) async throws -> JellyfinUser {
        guard clientIdentity != nil, let accessToken, !accessToken.isEmpty, !userID.isEmpty else {
            throw JellyfinConnectionError.invalidAuthenticationResult
        }
        let user: JellyfinUser = try await authenticationRequest("Users/Me")
        guard user.id.caseInsensitiveCompare(userID) == .orderedSame else {
            throw JellyfinConnectionError.accountMismatch
        }
        return user
    }

    func endSession() async throws {
        guard clientIdentity != nil, let accessToken, !accessToken.isEmpty else { return }
        let request = try makeRequest(path: "Sessions/Logout", method: "POST", timeoutInterval: 8)
        let (_, response) = try await authenticationData(for: request)
        try Self.checkAuthenticationStatus(response)
    }

    private func authenticationRequest<T: Decodable>(_ path: String, method: String = "GET",
                                                      body: Data? = nil) async throws -> T {
        var request = try makeRequest(path: path, method: method, timeoutInterval: 8)
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let (data, response) = try await authenticationData(for: request)
        try Self.checkAuthenticationStatus(response)
        return try decode(T.self, from: data, endpoint: path.components(separatedBy: "?")[0])
    }

    private func authenticationData(for request: URLRequest) async throws -> (Data, URLResponse) {
        // Leave the Silo compatibility client's network behavior unchanged.
        guard clientIdentity != nil else { return try await session.data(for: request) }
        guard let url = request.url, isServerOrigin(url),
              ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
              url.user == nil, url.password == nil, url.fragment == nil else {
            throw JellyfinAPIError.invalidServerURL
        }
        try Task.checkCancellation()
        var request = request
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.httpShouldHandleCookies = false
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        do {
            let response = try await session.data(for: request, delegate: JellyfinAuthenticationRedirectPolicy())
            try Task.checkCancellation()
            return response
        } catch {
            try Task.checkCancellation()
            // A URLSession error may include the poll URL with its one-time secret.
            throw JellyfinConnectionError.transport
        }
    }

    private static func checkAuthenticationStatus(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw JellyfinConnectionError.transport }
        guard (200..<300).contains(http.statusCode) else { throw failure(forStatus: http.statusCode) }
    }

    private static func checkAuthenticationResult(_ result: JellyfinAuthResponse) throws {
        guard !result.accessToken.isEmpty, !result.user.id.isEmpty else {
            throw JellyfinConnectionError.invalidAuthenticationResult
        }
    }

    func libraries(userID: String) async throws -> [JellyfinItem] {
        let response: JellyfinItemsResponse = try await request(path: "Users/\(userID)/Views")
        return response.items
    }

    func items(userID: String, parentID: String, limit: Int = 50) async throws -> [JellyfinItem] {
        let response: JellyfinItemsResponse = try await request(path: "Users/\(userID)/Items?ParentId=\(parentID)&Limit=\(limit)&Recursive=true&SortBy=SortName&IncludeItemTypes=Movie,Series")
        return response.items
    }

    func items(userID: String, types: String, startIndex: Int = 0, limit: Int = 50) async throws -> [JellyfinItem] {
        try await itemPage(userID: userID, types: types, startIndex: startIndex, limit: limit).items
    }

    func itemPage(userID: String, types: String, startIndex: Int = 0, limit: Int = 50,
                  sortBy: String = "SortName", sortOrder: String = "Ascending",
                  genre: String? = nil, isPlayed: Bool? = nil, isFavorite: Bool? = nil,
                  searchTerm: String? = nil, parentID: String? = nil,
                  includeStudios: Bool = false) async throws -> JellyfinItemsPage {
        var query: [URLQueryItem] = [
            .init(name: "IncludeItemTypes", value: types),
            .init(name: "StartIndex", value: String(startIndex)),
            .init(name: "Limit", value: String(limit)),
            .init(name: "Recursive", value: "true"),
            .init(name: "SortBy", value: sortBy),
            .init(name: "SortOrder", value: sortOrder),
            .init(name: "Fields", value: "DateCreated,Genres,Overview,People,ProviderIds" + (includeStudios ? ",Studios" : "")),
            .init(name: "EnableUserData", value: "true")
        ]
        if let genre { query.append(.init(name: "Genres", value: genre)) }
        if let parentID { query.append(.init(name: "ParentId", value: parentID)) }
        if let isPlayed { query.append(.init(name: "IsPlayed", value: String(isPlayed))) }
        if let isFavorite { query.append(.init(name: "IsFavorite", value: String(isFavorite))) }
        if let searchTerm, !searchTerm.isEmpty { query.append(.init(name: "SearchTerm", value: searchTerm)) }
        var components = URLComponents(url: serverURL.appendingPathComponent("Users/\(userID)/Items"), resolvingAgainstBaseURL: false)!
        components.queryItems = query
        let response: JellyfinItemsResponse = try await request(path: components.url!.absoluteString)
        return JellyfinItemsPage(items: response.items, totalCount: response.totalRecordCount ?? startIndex + response.items.count,
                                reportedTotalCount: response.totalRecordCount)
    }

    /// One page of a library type with only the fields needed to read its external
    /// IDs. Matching happens locally, so no server-side provider filter is used.
    func providerIDPage(userID: String, type: String, startIndex: Int, limit: Int) async throws -> JellyfinItemsPage {
        var components = URLComponents(url: serverURL.appendingPathComponent("Users/\(userID)/Items"), resolvingAgainstBaseURL: false)!
        components.queryItems = [
            .init(name: "IncludeItemTypes", value: type),
            .init(name: "Recursive", value: "true"),
            .init(name: "StartIndex", value: String(startIndex)),
            .init(name: "Limit", value: String(limit)),
            .init(name: "Fields", value: "ProviderIds"),
            .init(name: "EnableImages", value: "false"),
            .init(name: "EnableUserData", value: "false")
        ]
        let response: JellyfinItemsResponse = try await request(path: components.url!.absoluteString)
        return JellyfinItemsPage(items: response.items, totalCount: response.totalRecordCount ?? startIndex + response.items.count)
    }

    /// Exact TMDB provider-ID lookup. Callers validate a known-positive control before using an
    /// empty response as proof of absence, since proxies may silently ignore unsupported filters.
    func exactProviderIDPage(userID: String, type: String, tmdbID: Int) async throws -> JellyfinItemsPage {
        guard tmdbID > 0 else { throw MediaServerError.unsupportedOperation }
        var components = URLComponents(url: serverURL.appendingPathComponent("Users/\(userID)/Items"), resolvingAgainstBaseURL: false)!
        components.queryItems = [
            .init(name: "IncludeItemTypes", value: type), .init(name: "Recursive", value: "true"),
            .init(name: "StartIndex", value: "0"), .init(name: "Limit", value: "2"),
            .init(name: "Fields", value: "ProviderIds"), .init(name: "EnableImages", value: "false"),
            .init(name: "EnableUserData", value: "false"), .init(name: "AnyProviderIdEquals", value: "Tmdb.\(tmdbID)")
        ]
        let response: JellyfinItemsResponse = try await request(path: components.url!.absoluteString)
        return JellyfinItemsPage(items: response.items, totalCount: response.totalRecordCount ?? response.items.count)
    }

    /// Small title-search page for availability confirmation. Unlike the general search page,
    /// this asks Silo only for provider IDs and omits images and per-user state.
    func candidateProviderIDPage(userID: String, type: String, searchTerm: String,
                                 limit: Int) async throws -> JellyfinItemsPage {
        var components = URLComponents(url: serverURL.appendingPathComponent("Users/\(userID)/Items"), resolvingAgainstBaseURL: false)!
        components.queryItems = [
            .init(name: "IncludeItemTypes", value: type), .init(name: "SearchTerm", value: searchTerm),
            .init(name: "Recursive", value: "true"), .init(name: "StartIndex", value: "0"),
            .init(name: "Limit", value: String(limit)), .init(name: "Fields", value: "ProviderIds"),
            .init(name: "EnableImages", value: "false"), .init(name: "EnableUserData", value: "false")
        ]
        let response: JellyfinItemsResponse = try await request(path: components.url!.absoluteString,
                                                                  timeoutInterval: 2.5)
        return JellyfinItemsPage(items: response.items, totalCount: response.totalRecordCount ?? response.items.count)
    }

    /// A single item with the detail fields the detail page uses.
    func item(userID: String, itemID: String) async throws -> JellyfinItem {
        try await request(path: "Users/\(userID)/Items/\(itemID)?Fields=DateCreated,Genres,Overview,People,ProviderIds")
    }

    func movieDetails(userID: String, itemID: String) async throws -> JellyfinItem {
        try await request(path: "Users/\(userID)/Items/\(itemID)?Fields=DateCreated,Genres,Overview,People,ProviderIds,MediaStreams,Studios")
    }

    func mediaSegments(itemID: String) async throws -> [JellyfinMediaSegmentDTO] {
        let response: JellyfinMediaSegmentsResponse = try await request(path: "MediaSegments/\(itemID)")
        return response.items
    }

    func resumeItems(userID: String, startIndex: Int = 0, limit: Int = 50) async throws -> JellyfinItemsPage {
        let response: JellyfinItemsResponse = try await request(path: "Users/\(userID)/Items/Resume?IncludeItemTypes=Movie,Episode&StartIndex=\(startIndex)&Limit=\(limit)&Fields=Overview,Genres,People,ProviderIds&EnableUserData=true")
        return JellyfinItemsPage(items: response.items, totalCount: response.totalRecordCount ?? startIndex + response.items.count)
    }

    func nextUpItems(userID: String, seriesID: String? = nil, startIndex: Int = 0, limit: Int = 50) async throws -> JellyfinItemsPage {
        let seriesQuery = seriesID.map { "&SeriesId=\($0)" } ?? ""
        let response: JellyfinItemsResponse = try await request(path: "Shows/NextUp?UserId=\(userID)\(seriesQuery)&StartIndex=\(startIndex)&Limit=\(limit)&Fields=Overview,ProviderIds&EnableUserData=true")
        return JellyfinItemsPage(items: response.items, totalCount: response.totalRecordCount ?? startIndex + response.items.count)
    }

    func discoveryPage(_ kind: DiscoveryKind, userID: String, startIndex: Int = 0, limit: Int = 50) async throws -> JellyfinItemsPage {
        switch kind {
        case .continueWatching:
            return try await resumeItems(userID: userID, startIndex: startIndex, limit: limit)
        case .nextUp:
            return try await nextUpItems(userID: userID, startIndex: startIndex, limit: limit)
        case .recentMovies:
            return try await itemPage(userID: userID, types: "Movie", startIndex: startIndex, limit: limit, sortBy: "DateCreated", sortOrder: "Descending")
        case .recentEpisodes:
            return try await itemPage(userID: userID, types: "Episode", startIndex: startIndex, limit: limit, sortBy: "DateCreated", sortOrder: "Descending")
        case .favorites:
            return try await itemPage(userID: userID, types: "Movie,Series", startIndex: startIndex, limit: limit, sortBy: "SortName", isFavorite: true)
        case .unwatched:
            return try await itemPage(userID: userID, types: "Movie,Series", startIndex: startIndex, limit: limit, sortBy: "DateCreated", sortOrder: "Descending", isPlayed: false)
        }
    }

    func genres(userID: String) async throws -> [String] {
        let response: JellyfinItemsResponse = try await request(path: "Genres?UserId=\(userID)&IncludeItemTypes=Movie&Recursive=true")
        return response.items.map(\.name)
    }

    func seasons(seriesID: String, userID: String) async throws -> [JellyfinItem] {
        let response: JellyfinItemsResponse = try await request(path: "Shows/\(seriesID)/Seasons?UserId=\(userID)")
        return response.items
    }

    func episodes(seriesID: String, seasonID: String, userID: String) async throws -> [JellyfinItem] {
        let response: JellyfinItemsResponse = try await request(path: "Shows/\(seriesID)/Episodes?UserId=\(userID)&SeasonId=\(seasonID)&Limit=100")
        return response.items
    }

    func televisionEpisodes(seriesID: String, seasonID: String, userID: String,
                            offset: Int, limit: Int) async throws -> JellyfinItemsPage {
        let response: JellyfinItemsResponse = try await request(
            path: "Shows/\(seriesID)/Episodes?UserId=\(userID)&SeasonId=\(seasonID)&StartIndex=\(offset)&Limit=\(limit)&Fields=Overview,ProviderIds,MediaStreams&EnableUserData=true")
        return JellyfinItemsPage(items: response.items, totalCount: response.totalRecordCount ?? (response.items.count < limit
                                 ? offset + response.items.count : offset + response.items.count + 1))
    }

    /// True only for URLs on the connected server's own origin. The Silo token is attached to
    /// artwork requests, so a URL for any other host must never reach this client.
    func isServerOrigin(_ url: URL) -> Bool {
        func origin(_ url: URL) -> (String, String, Int)? {
            guard let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased() else { return nil }
            return (scheme, host, url.port ?? (scheme == "https" ? 443 : 80))
        }
        guard let candidate = origin(url), let server = origin(serverURL) else { return false }
        return candidate == server
    }

    private static let artworkSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        return URLSession(configuration: configuration)
    }()

    func artworkData(url: URL) async throws -> Data {
        guard isServerOrigin(url) else {
            throw JellyfinAPIError.invalidResponse("Artwork URL does not belong to the connected server.")
        }
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 20
        request.setValue("HayReel/1.0", forHTTPHeaderField: "X-Application")
        if let header = authorizationHeader { request.setValue(header.value, forHTTPHeaderField: header.name) }
        let transport = session === URLSession.shared ? Self.artworkSession : session
        let metrics = ArtworkFetchMetrics()
#if DEBUG || ARTWORK_DIAGNOSTICS
        let startedAt = ProcessInfo.processInfo.systemUptime
#endif
        let result: (Data, URLResponse)
        do {
            result = try await transport.data(for: request, delegate: metrics)
        } catch {
#if DEBUG || ARTWORK_DIAGNOSTICS
            let nsError = error as NSError
            let cancelled = error is CancellationError
                || (nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled)
            ArtworkDiagnostics.record("transport-failed asset=\(ArtworkDiagnostics.asset(url)) kind=\(ArtworkDiagnostics.kind(url)) ms=\(ArtworkDiagnostics.milliseconds(since: startedAt)) cancelled=\(cancelled) code=\(nsError.code)")
#endif
            throw error
        }
        let (data, response) = result
        guard let http = response as? HTTPURLResponse else { throw JellyfinAPIError.requestFailed(0) }
#if DEBUG || ARTWORK_DIAGNOSTICS
        ArtworkDiagnostics.response(url: url, http: http, bytes: data.count, since: startedAt, fetch: metrics.fetch)
#endif
        guard (200..<300).contains(http.statusCode) else { throw JellyfinAPIError.requestFailed(http.statusCode) }
        guard http.mimeType?.hasPrefix("image/") == true else { throw JellyfinAPIError.invalidResponse("Artwork endpoint returned a non-image response.") }
        return data
    }

    func playbackInfo(itemID: String, userID: String) async throws -> JellyfinPlaybackInfo {
        let profile = JellyfinDeviceProfile.aetherEngine
        var request = try makeRequest(path: "Items/\(itemID)/PlaybackInfo?UserId=\(userID)", method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(JellyfinPlaybackInfoRequest(userID: userID, deviceProfile: profile))
        let route = clientIdentity == nil ? "silo_compat" : "jellyfin"
        let reportRoute: PlaybackRouteReport.Route = clientIdentity == nil ? .mediabrowser_silo_compat : .mediabrowser_jellyfin
        let appVersion = PlaybackTransportDiagnosticToken.version(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            Self.playbackLogger.info("route=mediabrowser_\(route, privacy: .public) stage=playback_info_transport app_version=\(appVersion, privacy: .public) result=cancelled")
            throw CancellationError()
        } catch {
            if !Task.isCancelled {
                PlaybackRouteReport.shared.recordNoResponse(reportRoute, .playback_info_response)
            }
            Self.playbackLogger.error("route=mediabrowser_\(route, privacy: .public) stage=playback_info_transport app_version=\(appVersion, privacy: .public) result=transport_failed")
            throw error
        }
        let endpoint = "POST /Items/\(itemID)/PlaybackInfo"
        guard let http = response as? HTTPURLResponse else {
            PlaybackRouteReport.shared.recordNoResponse(reportRoute, .playback_info_response)
            Self.playbackLogger.error("route=mediabrowser_\(route, privacy: .public) stage=playback_info_response app_version=\(appVersion, privacy: .public) status=0 missing=http_response")
            throw JellyfinAPIError.decodingFailed(endpoint: endpoint, details: "Missing HTTP response.")
        }
        PlaybackRouteReport.shared.recordHTTP(reportRoute, .playback_info_response, status: http.statusCode, body: data)
        guard (200..<300).contains(http.statusCode) else {
            let fields = PlaybackTransportDiagnosticToken.validationFields(status: http.statusCode, data: data)
            Self.playbackLogger.error("route=mediabrowser_\(route, privacy: .public) stage=playback_info_response app_version=\(appVersion, privacy: .public) status=\(http.statusCode, privacy: .public) validation_fields=\(fields, privacy: .public)")
            throw Self.failure(forStatus: http.statusCode)
        }
        do {
            let info = try decode(JellyfinPlaybackInfo.self, from: data, endpoint: endpoint)
            Self.playbackLogger.info("route=mediabrowser_\(route, privacy: .public) stage=playback_info_validation status=\(http.statusCode, privacy: .public) app_version=\(appVersion, privacy: .public) sources=\(info.mediaSources.count, privacy: .public) error=\(PlaybackTransportDiagnosticToken.errorCode(info.errorCode), privacy: .public)")
            return info
        } catch let error as JellyfinAPIError {
            let missing: String
            if case .decodingFailed(_, let details) = error { missing = PlaybackTransportDiagnosticToken.field(details) }
            else { missing = "response_body" }
            Self.playbackLogger.error("route=mediabrowser_\(route, privacy: .public) stage=playback_info_validation status=\(http.statusCode, privacy: .public) app_version=\(appVersion, privacy: .public) missing=\(missing, privacy: .public)")
            throw error
        }
    }

    func reportPlayback(_ event: PlaybackReportEvent, itemID: String, mediaSourceID: String,
                        playSessionID: String?, playMethod: String) async throws {
        let path: String
        let payload: JellyfinPlaybackReport
        switch event {
        case .start(let ticks, let paused):
            path = "Sessions/Playing"
            payload = JellyfinPlaybackReport(itemID: itemID, mediaSourceID: mediaSourceID,
                                            playSessionID: playSessionID, positionTicks: ticks,
                                            playMethod: playMethod, isPaused: paused, canSeek: true,
                                            failed: nil)
        case .progress(let ticks, let paused):
            path = "Sessions/Playing/Progress"
            payload = JellyfinPlaybackReport(itemID: itemID, mediaSourceID: mediaSourceID,
                                            playSessionID: playSessionID, positionTicks: ticks,
                                            playMethod: playMethod, isPaused: paused, canSeek: true,
                                            failed: nil)
        case .stop(let ticks):
            path = "Sessions/Playing/Stopped"
            payload = JellyfinPlaybackReport(itemID: itemID, mediaSourceID: mediaSourceID,
                                            playSessionID: playSessionID, positionTicks: ticks,
                                            playMethod: nil, isPaused: nil, canSeek: nil,
                                            failed: false)
        }
        var request = try makeRequest(path: path, method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(payload)
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw JellyfinAPIError.requestFailed(0) }
        guard (200..<300).contains(http.statusCode) else {
            throw Self.failure(forStatus: http.statusCode)
        }
    }

    // PlaybackInfo supplies the route and session parameters. Never guess a stream path.
    /// `keepsCredentialQuery` keeps a server-issued `api_key` in an HLS URL. Variant playlists and
    /// segments are fetched relative to it, and a header-only credential may not reach them.
    func resolvedPlaybackURL(_ path: String, keepsCredentialQuery: Bool = false) throws -> URL {
        guard let url = resolve(path),
              url.scheme == serverURL.scheme, url.host == serverURL.host,
              url.port == serverURL.port,
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { throw JellyfinAPIError.invalidPlayback("The server returned an invalid or cross-server playback URL.") }
        // Silo's DirectStreamUrl includes api_key. Aether receives it in a header instead.
        if !keepsCredentialQuery {
            components.queryItems = (components.queryItems ?? []).filter {
                !["api_key", "apikey", "access_token"].contains($0.name.lowercased())
            }
            if components.queryItems?.isEmpty == true { components.queryItems = nil }
        }
        guard let resolved = components.url else { throw JellyfinAPIError.invalidPlayback("The server returned an invalid playback URL.") }
        return resolved
    }

    var playbackHeaders: [String: String] {
        guard accessToken != nil, let header = authorizationHeader else { return [:] }
        return [header.name: header.value]
    }

    func imageURL(itemID: String, tag: String?) -> URL? {
        var components = URLComponents(url: serverURL.appendingPathComponent("Items/\(itemID)/Images/Primary"), resolvingAgainstBaseURL: false)
        var queryItems = [URLQueryItem(name: "fillWidth", value: "600")]
        if let tag { queryItems.append(URLQueryItem(name: "tag", value: tag)) }
        components?.queryItems = queryItems
        return components?.url
    }

    /// Silo stores one original and ignores `fillWidth`, `maxWidth`, and
    /// `quality` on this route, so a smaller query still downloads the same bytes.
    func backdropURL(itemID: String, tag: String) -> URL? {
        var components = URLComponents(url: serverURL.appendingPathComponent("Items/\(itemID)/Images/Backdrop/0"), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "fillWidth", value: "1200"), URLQueryItem(name: "tag", value: tag)]
        return components?.url
    }

    /// Landscape-oriented Thumb image (~16:9), the correct wide fallback when a
    /// title has no backdrop: episodes and series almost always expose one.
    func thumbURL(itemID: String, tag: String?) -> URL? {
        var components = URLComponents(url: serverURL.appendingPathComponent("Items/\(itemID)/Images/Thumb"), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "fillWidth", value: "720")]
        if let tag { components?.queryItems?.append(URLQueryItem(name: "tag", value: tag)) }
        return components?.url
    }

    func logoURL(itemID: String, tag: String?) -> URL? {
        var components = URLComponents(url: serverURL.appendingPathComponent("Items/\(itemID)/Images/Logo"), resolvingAgainstBaseURL: false)
        var queryItems = [URLQueryItem(name: "fillWidth", value: "600")]
        if let tag { queryItems.append(URLQueryItem(name: "tag", value: tag)) }
        components?.queryItems = queryItems
        return components?.url
    }

    func personImageURL(personID: String, tag: String?) -> URL? {
        var components = URLComponents(url: serverURL.appendingPathComponent("Items/\(personID)/Images/Primary"), resolvingAgainstBaseURL: false)
        var queryItems = [URLQueryItem(name: "fillWidth", value: "220")]
        if let tag { queryItems.append(URLQueryItem(name: "tag", value: tag)) }
        components?.queryItems = queryItems
        return components?.url
    }

    private func request<T: Decodable>(path: String, timeoutInterval: TimeInterval? = nil) async throws -> T {
        let request = try makeRequest(path: path, method: "GET", timeoutInterval: timeoutInterval)
        let (data, response) = try await session.data(for: request)
        let endpoint = "GET /\(path.components(separatedBy: "?").first ?? path)"
        guard let http = response as? HTTPURLResponse else { throw JellyfinAPIError.decodingFailed(endpoint: endpoint, details: "Missing HTTP response.") }
        guard (200..<300).contains(http.statusCode) else {
            throw Self.failure(forStatus: http.statusCode)
        }
        return try decode(T.self, from: data, endpoint: endpoint)
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data, endpoint: String) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) }
        catch let error as DecodingError { throw JellyfinAPIError.decodingFailed(endpoint: endpoint, details: error.safeDescription) }
        catch { throw JellyfinAPIError.decodingFailed(endpoint: endpoint, details: "Invalid JSON response.") }
    }

    private func makeRequest(path: String, method: String, timeoutInterval: TimeInterval? = nil) throws -> URLRequest {
        guard let url = resolve(path) else { throw JellyfinAPIError.invalidServerURL }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeoutInterval ?? 20
        request.setValue("HayReel/1.0", forHTTPHeaderField: "X-Application")
        if let header = authorizationHeader { request.setValue(header.value, forHTTPHeaderField: header.name) }
        return request
    }

    /// Maps a non-2xx status of a signed-in request. Only 401 means the token is invalid or
    /// expired and triggers return-to-sign-in; 403 is a per-account permission refusal (Jellyfin
    /// uses it for, e.g., playback or remote-access policy) and must not sign the user out.
    static func failure(forStatus status: Int) -> JellyfinAPIError {
        switch status {
        case 401: .unauthorized
        case 403: .forbidden
        default: .requestFailed(status)
        }
    }
}

enum JellyfinConnectionError: LocalizedError {
    case quickConnectDisabled, quickConnectExpired, quickConnectExchangeRejected
    case invalidAuthenticationResult, accountMismatch, transport

    var errorDescription: String? {
        switch self {
        case .quickConnectDisabled: "Quick Connect is disabled on this Jellyfin server. Use password sign-in instead."
        case .quickConnectExpired: "The Quick Connect code expired. Request a new code."
        case .quickConnectExchangeRejected: "Jellyfin did not accept this Quick Connect approval. Request a new code or use password sign-in."
        case .invalidAuthenticationResult: "Jellyfin did not return a valid sign-in response."
        case .accountMismatch: "This Jellyfin sign-in belongs to another account. To use it, add a separate connection."
        case .transport: "Could not reach Jellyfin securely. Check the server address and your network connection."
        }
    }
}

private struct JellyfinQuickConnectChallenge: Decodable {
    let code: String
    let secret: String
    enum CodingKeys: String, CodingKey { case code = "Code", secret = "Secret" }
}

private struct JellyfinQuickConnectStatus: Decodable {
    let authenticated: Bool
    let secret: String
    enum CodingKeys: String, CodingKey { case authenticated = "Authenticated", secret = "Secret" }
}

private final class JellyfinAuthenticationRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}

private struct JellyfinPlaybackReport: Encodable {
    let itemID: String
    let mediaSourceID: String
    let playSessionID: String?
    let positionTicks: Int64?
    let playMethod: String?
    let isPaused: Bool?
    let canSeek: Bool?
    let failed: Bool?

    enum CodingKeys: String, CodingKey {
        case itemID = "ItemId", mediaSourceID = "MediaSourceId", playSessionID = "PlaySessionId"
        case positionTicks = "PositionTicks", playMethod = "PlayMethod", isPaused = "IsPaused"
        case canSeek = "CanSeek", failed = "Failed"
    }
}

struct JellyfinItemsPage {
    let items: [JellyfinItem]
    let totalCount: Int
    /// A missing count must not be mistaken for a complete collections page.
    var reportedTotalCount: Int? = nil
}

private struct JellyfinItemsResponse: Codable {
    let items: [JellyfinItem]
    let totalRecordCount: Int?
    let startIndex: Int?
    enum CodingKeys: String, CodingKey { case items = "Items", totalRecordCount = "TotalRecordCount", startIndex = "StartIndex" }
}

private struct JellyfinPlaybackInfoRequest: Encodable {
    let userID: String
    let deviceProfile: JellyfinDeviceProfile
    enum CodingKeys: String, CodingKey { case userID = "UserId", deviceProfile = "DeviceProfile" }
}

private struct JellyfinDeviceProfile: Encodable {
    let directPlayProfiles: [JellyfinDirectPlayProfile]
    let transcodingProfiles: [JellyfinTranscodingProfile]
    enum CodingKeys: String, CodingKey { case directPlayProfiles = "DirectPlayProfiles", transcodingProfiles = "TranscodingProfiles" }
    static let aetherEngine = JellyfinDeviceProfile(
        directPlayProfiles: [JellyfinDirectPlayProfile(container: "mkv,mp4,m4v,mov,webm,avi,ts,mpegts,asf,wmv,flv", videoCodec: "h264,hevc,h265,av1,vp9,vp8,mpeg2video,mpeg4,vc1", audioCodec: "aac,ac3,eac3,dts,truehd,flac,alac,mp3,mp2,opus,vorbis,pcm")],
        transcodingProfiles: [JellyfinTranscodingProfile(protocolName: "hls", container: "ts", videoCodec: "h264", audioCodec: "aac")]
    )
}

private struct JellyfinDirectPlayProfile: Encodable {
    let type = "Video"
    let container: String
    let videoCodec: String
    let audioCodec: String
    enum CodingKeys: String, CodingKey { case type = "Type", container = "Container", videoCodec = "VideoCodec", audioCodec = "AudioCodec" }
}

private struct JellyfinTranscodingProfile: Encodable {
    let type = "Video"
    let context = "Streaming"
    let protocolName: String
    let container: String
    let videoCodec: String
    let audioCodec: String
    enum CodingKeys: String, CodingKey { case type = "Type", context = "Context", protocolName = "Protocol", container = "Container", videoCodec = "VideoCodec", audioCodec = "AudioCodec" }
}

private extension DecodingError {
    var safeDescription: String {
        func path(_ codingPath: [any CodingKey]) -> String {
            codingPath.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".").ifEmpty("<root>")
        }
        switch self {
        case .keyNotFound(let key, let context): return "missing field '\(key.stringValue)' at \(path(context.codingPath))"
        case .typeMismatch(let type, let context): return "expected \(String(describing: type)) at \(path(context.codingPath))"
        case .valueNotFound(let type, let context): return "missing value for \(String(describing: type)) at \(path(context.codingPath))"
        case .dataCorrupted(let context): return "invalid value at \(path(context.codingPath))"
        @unknown default: return "invalid response structure"
        }
    }
}

private extension String {
    func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}

/// Do not forward a media-server authorization header to an external redirect.
private final class ArtworkFetchMetrics: NSObject, URLSessionDataDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        func origin(_ url: URL?) -> String? {
            guard let scheme = url?.scheme?.lowercased(), let host = url?.host?.lowercased() else { return nil }
            return "\(scheme)|\(host)|\(url?.port ?? (scheme == "https" ? 443 : 80))"
        }
        guard let from = origin(task.originalRequest?.url), from == origin(request.url) else { return nil }
        return request
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    willCacheResponse proposedResponse: CachedURLResponse) async -> CachedURLResponse? { nil }

#if DEBUG || ARTWORK_DIAGNOSTICS
    private let lock = NSLock()
    private var stored = "unknown"

    var fetch: String {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        let value: String
        switch metrics.transactionMetrics.last?.resourceFetchType {
        case .localCache: value = "localCache"
        case .networkLoad: value = "networkLoad"
        case .serverPush: value = "serverPush"
        default: value = "unknown"
        }
        lock.lock()
        stored = value
        lock.unlock()
    }
#endif
}
