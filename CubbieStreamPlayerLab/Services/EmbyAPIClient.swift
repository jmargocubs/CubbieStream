import Foundation

enum EmbyAPIError: LocalizedError {
    case invalidServerURL
    case unauthorized
    case forbidden
    case signInRouteMissing(Int)
    case requestFailed(Int)
    case decodingFailed(endpoint: String, details: String)
    case invalidResponse(String)
    case invalidPlayback(String)

    var errorDescription: String? {
        switch self {
        case .invalidServerURL: "Enter a valid server URL."
        case .unauthorized: "Authentication was rejected by the server."
        case .forbidden: "The server refused this request for this account (HTTP 403). Check the account's playback and library permissions."
        case .signInRouteMissing(let status): "This address does not answer as an Emby server (HTTP \(status)). Check the server address and port."
        case .requestFailed(let status): "The server returned HTTP \(status)."
        case .decodingFailed(let endpoint, let details): "Could not decode \(endpoint): \(details)"
        case .invalidResponse(let message), .invalidPlayback(let message): message
        }
    }
}

/// Client for communicating natively with Emby Media Server instances.
/// Implements dedicated Emby headers (`X-Emby-Authorization`, `X-Emby-Token`),
/// correct image parameter formatting (`maxWidth`), chapter marker extraction,
/// and `EventName` playback reporting.
struct EmbyAPIClient: Sendable {
    var serverURL: URL
    var accessToken: String?
    var clientIdentity: MediaBrowserClientIdentity
    private let session: URLSession

    init(serverURL: URL, accessToken: String? = nil,
         clientIdentity: MediaBrowserClientIdentity = KyroXClientIdentity.current(),
         session: URLSession = .shared) {
        self.serverURL = serverURL
        self.accessToken = accessToken
        self.clientIdentity = clientIdentity
        self.session = session
    }

    /// Emby-standard authorization headers. Emby explicitly relies on `X-Emby-Authorization`
    /// for client metadata and `X-Emby-Token` for the authentication token.
    var headers: [String: String] {
        func quoted(_ value: String) -> String {
            value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        }
        var dict: [String: String] = [
            "X-Emby-Authorization": "MediaBrowser Client=\"\(quoted(clientIdentity.client))\", Device=\"\(quoted(clientIdentity.device))\", DeviceId=\"\(quoted(clientIdentity.deviceID))\", Version=\"\(quoted(clientIdentity.version))\"",
            "X-Application": "HayReel/1.0"
        ]
        if let accessToken {
            dict["X-Emby-Token"] = accessToken
        }
        return dict
    }

    /// Resolves a server-relative path while maintaining reverse-proxy prefixes.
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

    func serverInfo() async throws -> EmbyServerInfo {
        try await request(path: "System/Info")
    }

    /// Unauthenticated reachability probe used to verify connectivity and product identity.
    func publicServerInfo() async throws -> EmbyServerInfo {
        try await request(path: "System/Info/Public", timeoutInterval: 10)
    }

    func authenticate(username: String, password: String) async throws -> EmbyAuthResponse {
        var req = try makeRequest(path: "Users/AuthenticateByName", method: "POST")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(["Username": username, "Pw": password])
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw EmbyAPIError.decodingFailed(endpoint: "POST /Users/AuthenticateByName", details: "Missing HTTP response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 || http.statusCode == 403 { throw EmbyAPIError.unauthorized }
            if http.statusCode == 404 || http.statusCode == 405 { throw EmbyAPIError.signInRouteMissing(http.statusCode) }
            throw EmbyAPIError.requestFailed(http.statusCode)
        }
        return try decode(EmbyAuthResponse.self, from: data, endpoint: "POST /Users/AuthenticateByName")
    }

    /// Explicitly end the active session on the server.
    func logout() async throws {
        guard accessToken != nil else { return }
        let req = try makeRequest(path: "Sessions/Logout", method: "POST")
        _ = try? await session.data(for: req)
    }

    func libraries(userID: String) async throws -> [EmbyItem] {
        let response: EmbyItemsResponse = try await request(path: "Users/\(userID)/Views")
        return response.items
    }

    func itemPage(userID: String, types: String, startIndex: Int = 0, limit: Int = 50,
                  sortBy: String = "SortName", sortOrder: String = "Ascending",
                  genre: String? = nil, isPlayed: Bool? = nil, isFavorite: Bool? = nil,
                  searchTerm: String? = nil, parentID: String? = nil,
                  includeStudios: Bool = false) async throws -> EmbyItemsPage {
        var query: [URLQueryItem] = [
            .init(name: "IncludeItemTypes", value: types),
            .init(name: "StartIndex", value: String(startIndex)),
            .init(name: "Limit", value: String(limit)),
            .init(name: "Recursive", value: "true"),
            .init(name: "SortBy", value: sortBy),
            .init(name: "SortOrder", value: sortOrder),
            .init(name: "Fields", value: "DateCreated,Genres,Overview,People,ProviderIds,MediaStreams,Chapters" + (includeStudios ? ",Studios" : "")),
            .init(name: "EnableUserData", value: "true")
        ]
        if let genre { query.append(.init(name: "Genres", value: genre)) }
        if let parentID { query.append(.init(name: "ParentId", value: parentID)) }
        if let isPlayed { query.append(.init(name: "IsPlayed", value: String(isPlayed))) }
        if let isFavorite { query.append(.init(name: "IsFavorite", value: String(isFavorite))) }
        if let searchTerm, !searchTerm.isEmpty { query.append(.init(name: "SearchTerm", value: searchTerm)) }

        var components = URLComponents(url: serverURL.appendingPathComponent("Users/\(userID)/Items"), resolvingAgainstBaseURL: false)!
        components.queryItems = query
        let response: EmbyItemsResponse = try await request(path: components.url!.absoluteString)
        return EmbyItemsPage(items: response.items,
                             totalCount: response.totalRecordCount ?? startIndex + response.items.count,
                             reportedTotalCount: response.totalRecordCount)
    }

    func item(userID: String, itemID: String) async throws -> EmbyItem {
        try await request(path: "Users/\(userID)/Items/\(itemID)?Fields=DateCreated,Genres,Overview,People,ProviderIds,MediaStreams,Chapters")
    }

    func movieDetails(userID: String, itemID: String) async throws -> EmbyItem {
        try await request(path: "Users/\(userID)/Items/\(itemID)?Fields=DateCreated,Genres,Overview,People,ProviderIds,MediaStreams,Studios,Chapters")
    }

    func seasons(seriesID: String, userID: String) async throws -> [EmbyItem] {
        let response: EmbyItemsResponse = try await request(path: "Shows/\(seriesID)/Seasons?UserId=\(userID)")
        return response.items
    }

    func episodes(seriesID: String, seasonID: String, userID: String) async throws -> [EmbyItem] {
        let response: EmbyItemsResponse = try await request(path: "Shows/\(seriesID)/Episodes?UserId=\(userID)&SeasonId=\(seasonID)&Limit=100")
        return response.items
    }

    func televisionEpisodes(seriesID: String, seasonID: String, userID: String,
                            offset: Int, limit: Int) async throws -> EmbyItemsPage {
        let response: EmbyItemsResponse = try await request(
            path: "Shows/\(seriesID)/Episodes?UserId=\(userID)&SeasonId=\(seasonID)&StartIndex=\(offset)&Limit=\(limit)&Fields=Overview,ProviderIds,MediaStreams,Chapters&EnableUserData=true")
        return EmbyItemsPage(items: response.items,
                             totalCount: response.totalRecordCount ?? (response.items.count < limit ? offset + response.items.count : offset + response.items.count + 1))
    }

    func resumeItems(userID: String, startIndex: Int = 0, limit: Int = 50) async throws -> EmbyItemsPage {
        let response: EmbyItemsResponse = try await request(
            path: "Users/\(userID)/Items/Resume?IncludeItemTypes=Movie,Episode&MediaTypes=Video&StartIndex=\(startIndex)&Limit=\(limit)&Fields=Overview,Genres,People,ProviderIds,Chapters&EnableUserData=true")
        return EmbyItemsPage(items: response.items, totalCount: response.totalRecordCount ?? startIndex + response.items.count)
    }

    func nextUpItems(userID: String, seriesID: String? = nil, startIndex: Int = 0, limit: Int = 50) async throws -> EmbyItemsPage {
        let seriesQuery = seriesID.map { "&SeriesId=\($0)" } ?? ""
        let response: EmbyItemsResponse = try await request(
            path: "Shows/NextUp?UserId=\(userID)\(seriesQuery)&StartIndex=\(startIndex)&Limit=\(limit)&Fields=Overview,ProviderIds,Chapters&EnableUserData=true")
        return EmbyItemsPage(items: response.items, totalCount: response.totalRecordCount ?? startIndex + response.items.count)
    }

    func discoveryPage(_ kind: DiscoveryKind, userID: String, startIndex: Int = 0, limit: Int = 50) async throws -> EmbyItemsPage {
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
        let response: EmbyItemsResponse = try await request(path: "Genres?UserId=\(userID)&IncludeItemTypes=Movie&Recursive=true")
        return response.items.map(\.name)
    }

    // MARK: - Collections & Playlists

    func collections(userID: String, startIndex: Int = 0, limit: Int = 100) async throws -> EmbyItemsPage {
        let response: EmbyItemsResponse = try await request(
            path: "Users/\(userID)/Items?IncludeItemTypes=BoxSet&StartIndex=\(startIndex)&Limit=\(limit)&Recursive=true&SortBy=SortName&SortOrder=Ascending&EnableUserData=true")
        return EmbyItemsPage(items: response.items, totalCount: response.totalRecordCount ?? startIndex + response.items.count,
                             reportedTotalCount: response.totalRecordCount)
    }

    func collectionItems(userID: String, collectionID: String, startIndex: Int = 0, limit: Int = 100, types: String = "Movie,Series") async throws -> EmbyItemsPage {
        let response: EmbyItemsResponse = try await request(
            path: "Users/\(userID)/Items?ParentId=\(collectionID)&IncludeItemTypes=\(types)&StartIndex=\(startIndex)&Limit=\(limit)&Recursive=true&Fields=Overview,Genres,People,ProviderIds,Chapters&EnableUserData=true")
        return EmbyItemsPage(items: response.items, totalCount: response.totalRecordCount ?? startIndex + response.items.count,
                             reportedTotalCount: response.totalRecordCount)
    }

    // MARK: - Provider ID Matching

    func providerIDPage(userID: String, type: String, startIndex: Int, limit: Int) async throws -> EmbyItemsPage {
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
        let response: EmbyItemsResponse = try await request(path: components.url!.absoluteString)
        return EmbyItemsPage(items: response.items, totalCount: response.totalRecordCount ?? startIndex + response.items.count)
    }

    func exactProviderIDPage(userID: String, type: String, tmdbID: Int) async throws -> EmbyItemsPage {
        guard tmdbID > 0 else { throw MediaServerError.unsupportedOperation }
        var components = URLComponents(url: serverURL.appendingPathComponent("Users/\(userID)/Items"), resolvingAgainstBaseURL: false)!
        components.queryItems = [
            .init(name: "IncludeItemTypes", value: type),
            .init(name: "Recursive", value: "true"),
            .init(name: "StartIndex", value: "0"),
            .init(name: "Limit", value: "2"),
            .init(name: "Fields", value: "ProviderIds"),
            .init(name: "EnableImages", value: "false"),
            .init(name: "EnableUserData", value: "false"),
            .init(name: "AnyProviderIdEquals", value: "Tmdb.\(tmdbID)")
        ]
        let response: EmbyItemsResponse = try await request(path: components.url!.absoluteString)
        return EmbyItemsPage(items: response.items, totalCount: response.totalRecordCount ?? response.items.count)
    }

    func candidateProviderIDPage(userID: String, type: String, searchTerm: String, limit: Int) async throws -> EmbyItemsPage {
        var components = URLComponents(url: serverURL.appendingPathComponent("Users/\(userID)/Items"), resolvingAgainstBaseURL: false)!
        components.queryItems = [
            .init(name: "IncludeItemTypes", value: type),
            .init(name: "SearchTerm", value: searchTerm),
            .init(name: "Recursive", value: "true"),
            .init(name: "StartIndex", value: "0"),
            .init(name: "Limit", value: String(limit)),
            .init(name: "Fields", value: "ProviderIds"),
            .init(name: "EnableImages", value: "false"),
            .init(name: "EnableUserData", value: "false")
        ]
        let response: EmbyItemsResponse = try await request(path: components.url!.absoluteString, timeoutInterval: 3.0)
        return EmbyItemsPage(items: response.items, totalCount: response.totalRecordCount ?? response.items.count)
    }

    // MARK: - Playback Planning & Streams

    func playbackInfo(itemID: String, userID: String, mediaSourceID: String? = nil) async throws -> EmbyPlaybackInfo {
        let profile = EmbyDeviceProfile.aetherEngine
        var path = "Items/\(itemID)/PlaybackInfo?UserId=\(userID)"
        if let mediaSourceID { path += "&MediaSourceId=\(mediaSourceID)" }
        var req = try makeRequest(path: path, method: "POST")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(EmbyPlaybackInfoRequest(userID: userID, deviceProfile: profile))
        let (data, response) = try await session.data(for: req)
        let endpoint = "POST /Items/\(itemID)/PlaybackInfo"
        guard let http = response as? HTTPURLResponse else {
            throw EmbyAPIError.decodingFailed(endpoint: endpoint, details: "Missing HTTP response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw Self.failure(forStatus: http.statusCode)
        }
        return try decode(EmbyPlaybackInfo.self, from: data, endpoint: endpoint)
    }

    /// Emby playback progress check-in. Requires `EventName` (`TimeUpdate`, `Pause`, `Unpause`, etc.)
    /// along with current position ticks and stream indexes.
    func reportPlayback(_ event: PlaybackReportEvent, itemID: String, mediaSourceID: String,
                        playSessionID: String?, playMethod: String,
                        audioStreamIndex: Int? = nil, subtitleStreamIndex: Int? = nil) async throws {
        let path: String
        let eventName: String?
        let isPaused: Bool?
        let positionTicks: Int64?
        let canSeek: Bool?

        switch event {
        case .start(let ticks, let paused):
            path = "Sessions/Playing"
            eventName = nil
            positionTicks = ticks
            isPaused = paused
            canSeek = true
        case .progress(let ticks, let paused):
            path = "Sessions/Playing/Progress"
            eventName = paused ? "Pause" : "TimeUpdate"
            positionTicks = ticks
            isPaused = paused
            canSeek = true
        case .stop(let ticks):
            path = "Sessions/Playing/Stopped"
            eventName = nil
            positionTicks = ticks
            isPaused = nil
            canSeek = nil
        }

        let payload = EmbyPlaybackReport(
            eventName: eventName, itemID: itemID, mediaSourceID: mediaSourceID,
            playSessionID: playSessionID, positionTicks: positionTicks,
            playMethod: playMethod, isPaused: isPaused, canSeek: canSeek,
            audioStreamIndex: audioStreamIndex, subtitleStreamIndex: subtitleStreamIndex,
            isMuted: nil, volumeLevel: nil, playbackRate: 1.0
        )

        var req = try makeRequest(path: path, method: "POST")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(payload)
        let (_, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw EmbyAPIError.requestFailed(0) }
        guard (200..<300).contains(http.statusCode) else {
            throw Self.failure(forStatus: http.statusCode)
        }
    }

    /// Emby active encoding termination. Stops active FFmpeg server transcodes when playback ends.
    func stopActiveEncoding(deviceID: String, playSessionID: String?) async {
        var query = "DeviceId=\(deviceID)"
        if let playSessionID { query += "&PlaySessionId=\(playSessionID)" }
        guard let req = try? makeRequest(path: "Videos/ActiveEncodings?\(query)", method: "DELETE") else { return }
        _ = try? await session.data(for: req)
    }

    func resolvedPlaybackURL(_ path: String, keepsCredentialQuery: Bool = false) throws -> URL {
        guard let url = resolve(path),
              url.scheme == serverURL.scheme, url.host == serverURL.host,
              url.port == serverURL.port,
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { throw EmbyAPIError.invalidPlayback("The server returned an invalid or cross-server playback URL.") }
        if !keepsCredentialQuery {
            components.queryItems = (components.queryItems ?? []).filter {
                !["api_key", "apikey", "access_token"].contains($0.name.lowercased())
            }
            if components.queryItems?.isEmpty == true { components.queryItems = nil }
        }
        guard let resolved = components.url else { throw EmbyAPIError.invalidPlayback("The server returned an invalid playback URL.") }
        return resolved
    }

    // MARK: - Emby-Specific Artwork URLs (Uses maxWidth, never fillWidth)

    func imageURL(itemID: String, tag: String?, maxWidth: Int = 600) -> URL? {
        var components = URLComponents(url: serverURL.appendingPathComponent("Items/\(itemID)/Images/Primary"), resolvingAgainstBaseURL: false)
        var queryItems = [URLQueryItem(name: "maxWidth", value: String(maxWidth))]
        if let tag { queryItems.append(URLQueryItem(name: "tag", value: tag)) }
        components?.queryItems = queryItems
        return components?.url
    }

    func backdropURL(itemID: String, tag: String, maxWidth: Int = 1200) -> URL? {
        var components = URLComponents(url: serverURL.appendingPathComponent("Items/\(itemID)/Images/Backdrop/0"), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "maxWidth", value: String(maxWidth)), URLQueryItem(name: "tag", value: tag)]
        return components?.url
    }

    func thumbURL(itemID: String, tag: String?, maxWidth: Int = 720) -> URL? {
        var components = URLComponents(url: serverURL.appendingPathComponent("Items/\(itemID)/Images/Thumb"), resolvingAgainstBaseURL: false)
        var queryItems = [URLQueryItem(name: "maxWidth", value: String(maxWidth))]
        if let tag { queryItems.append(URLQueryItem(name: "tag", value: tag)) }
        components?.queryItems = queryItems
        return components?.url
    }

    func logoURL(itemID: String, tag: String?, maxWidth: Int = 600) -> URL? {
        var components = URLComponents(url: serverURL.appendingPathComponent("Items/\(itemID)/Images/Logo"), resolvingAgainstBaseURL: false)
        var queryItems = [URLQueryItem(name: "maxWidth", value: String(maxWidth))]
        if let tag { queryItems.append(URLQueryItem(name: "tag", value: tag)) }
        components?.queryItems = queryItems
        return components?.url
    }

    func personImageURL(personID: String, tag: String?, maxWidth: Int = 220) -> URL? {
        var components = URLComponents(url: serverURL.appendingPathComponent("Items/\(personID)/Images/Primary"), resolvingAgainstBaseURL: false)
        var queryItems = [URLQueryItem(name: "maxWidth", value: String(maxWidth))]
        if let tag { queryItems.append(URLQueryItem(name: "tag", value: tag)) }
        components?.queryItems = queryItems
        return components?.url
    }

    // MARK: - Artwork Download Transport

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
            throw EmbyAPIError.invalidResponse("Artwork URL does not belong to the connected server.")
        }
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 20
        req.setValue("HayReel/1.0", forHTTPHeaderField: "X-Application")
        for (key, val) in headers {
            req.setValue(val, forHTTPHeaderField: key)
        }
        let transport = session === URLSession.shared ? Self.artworkSession : session
        let (data, response) = try await transport.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw EmbyAPIError.requestFailed(0) }
        guard (200..<300).contains(http.statusCode) else { throw EmbyAPIError.requestFailed(http.statusCode) }
        guard http.mimeType?.hasPrefix("image/") == true else {
            throw EmbyAPIError.invalidResponse("Artwork endpoint returned a non-image response.")
        }
        return data
    }

    // MARK: - Favorites & Watch History

    func markFavorite(userID: String, itemID: String, isFavorite: Bool) async throws {
        let path = "Users/\(userID)/FavoriteItems/\(itemID)"
        let method = isFavorite ? "POST" : "DELETE"
        let req = try makeRequest(path: path, method: method)
        _ = try await session.data(for: req)
    }

    func markPlayed(userID: String, itemID: String, isPlayed: Bool) async throws {
        let path = "Users/\(userID)/PlayedItems/\(itemID)"
        let method = isPlayed ? "POST" : "DELETE"
        let req = try makeRequest(path: path, method: method)
        _ = try await session.data(for: req)
    }

    // MARK: - Chapter / Intro Marker Extraction

    /// Extracts intro and credits markers from Emby's `Chapters` array into Kyro's `MediaSegment` models.
    static func extractMediaSegments(from chapters: [EmbyChapterInfo]?, runtimeTicks: Int64? = nil) -> [MediaSegment] {
        guard let chapters, !chapters.isEmpty else { return [] }
        var segments: [MediaSegment] = []

        let introStart = chapters.first(where: { $0.markerType?.caseInsensitiveCompare("IntroStart") == .orderedSame })
        let introEnd = chapters.first(where: { $0.markerType?.caseInsensitiveCompare("IntroEnd") == .orderedSame })
        if let introStart, let introEnd, introEnd.startPositionTicks > introStart.startPositionTicks {
            segments.append(MediaSegment(
                kind: .intro,
                startSeconds: Double(introStart.startPositionTicks) / 10_000_000,
                endSeconds: Double(introEnd.startPositionTicks) / 10_000_000
            ))
        }

        if let creditsStart = chapters.first(where: { $0.markerType?.caseInsensitiveCompare("CreditsStart") == .orderedSame }) {
            let start = Double(creditsStart.startPositionTicks) / 10_000_000
            let end = runtimeTicks.map { Double($0) / 10_000_000 } ?? (start + 60.0)
            segments.append(MediaSegment(kind: .credits, startSeconds: start, endSeconds: end))
        }

        return segments
    }

    // MARK: - Private Helpers

    private func request<T: Decodable>(path: String, timeoutInterval: TimeInterval? = nil) async throws -> T {
        let req = try makeRequest(path: path, method: "GET", timeoutInterval: timeoutInterval)
        let (data, response) = try await session.data(for: req)
        let endpoint = "GET /\(path.components(separatedBy: "?").first ?? path)"
        guard let http = response as? HTTPURLResponse else {
            throw EmbyAPIError.decodingFailed(endpoint: endpoint, details: "Missing HTTP response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw Self.failure(forStatus: http.statusCode)
        }
        return try decode(T.self, from: data, endpoint: endpoint)
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data, endpoint: String) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) }
        catch let error as DecodingError {
            throw EmbyAPIError.decodingFailed(endpoint: endpoint, details: error.safeDescription)
        }
        catch { throw EmbyAPIError.decodingFailed(endpoint: endpoint, details: "Invalid JSON response.") }
    }

    private func makeRequest(path: String, method: String, timeoutInterval: TimeInterval? = nil) throws -> URLRequest {
        guard let url = resolve(path) else { throw EmbyAPIError.invalidServerURL }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = timeoutInterval ?? 20
        for (key, val) in headers {
            req.setValue(val, forHTTPHeaderField: key)
        }
        return req
    }

    static func failure(forStatus status: Int) -> EmbyAPIError {
        switch status {
        case 401: .unauthorized
        case 403: .forbidden
        default: .requestFailed(status)
        }
    }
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
