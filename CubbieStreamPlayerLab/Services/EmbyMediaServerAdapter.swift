import Foundation
import os

/// The stored session format for an authenticated Emby connection in Keychain.
struct EmbySessionCredential: Codable, Equatable {
    let serverURL: String
    let token: String
    let userID: String
    let userName: String
    let serverID: String?
}

/// Dedicated adapter for Emby Media Server instances.
/// Implements native Emby authentication, header rules, artwork sizing, chapter-based
/// marker parsing, and progress reporting with event names.
struct EmbyMediaServerAdapter: MediaServerAdapter {
    let httpSession: URLSession
    let clientIdentity: MediaBrowserClientIdentity

    init(session: URLSession = .shared,
         identity: MediaBrowserClientIdentity = KyroXClientIdentity.current()) {
        self.httpSession = session
        self.clientIdentity = identity
    }

    var provider: MediaServerProvider { .emby }

    var operations: Set<MediaServerOperation> {
        [.passwordAuthentication, .savedSession, .libraries, .pagination, .metadata,
         .artwork, .playbackSources, .playbackProgressReporting, .favorites,
         .resumePositions, .nextUp, .providerIDs, .mediaSegments]
    }

    func authenticate(serverURL: URL, username: String, password: String) async throws -> MediaServerSession {
        let client = EmbyAPIClient(serverURL: serverURL, clientIdentity: clientIdentity, session: httpSession)
        let response = try await client.authenticate(username: username, password: password)
        return MediaServerSession(serverURL: serverURL, userID: response.user.id,
                                  userName: response.user.name, credential: response.accessToken)
    }

    func restoreSession(from storedCredential: String) -> MediaServerSession? {
        guard let saved = try? JSONDecoder().decode(EmbySessionCredential.self, from: Data(storedCredential.utf8)),
              let url = URL(string: saved.serverURL) else { return nil }
        return MediaServerSession(serverURL: url, userID: saved.userID,
                                  userName: saved.userName, credential: saved.token)
    }

    func storedCredential(for session: MediaServerSession) throws -> String {
        let saved = EmbySessionCredential(serverURL: session.serverURL.absoluteString,
                                          token: session.credential, userID: session.userID,
                                          userName: session.userName, serverID: nil)
        return String(decoding: try JSONEncoder().encode(saved), as: UTF8.self)
    }

    func isAuthenticationFailure(_ error: Error) -> Bool {
        if case EmbyAPIError.unauthorized = error { return true }
        if case MediaServerError.unauthorized = error { return true }
        return false
    }

    func serverInfo(session: MediaServerSession) async throws -> MediaServerInfo {
        let info = try await client(for: session).serverInfo()
        return MediaServerInfo(serverName: info.serverName, version: info.version, id: info.id)
    }

    func validateEmbySession(_ session: MediaServerSession) async throws -> EmbyServerInfo {
        try await client(for: session).serverInfo()
    }

    func endEmbySession(_ session: MediaServerSession) async throws {
        try await client(for: session).logout()
    }

    func libraries(session: MediaServerSession) async throws -> [MediaLibrary] {
        try await client(for: session).libraries(userID: session.userID).map {
            MediaLibrary(id: $0.id, name: $0.name, collectionType: $0.collectionType, itemCount: nil)
        }
    }

    func libraryPage(session: MediaServerSession, kind: MediaKind, startIndex: Int,
                     sort: LibrarySort, genre: String?, watchFilter: LibraryWatchFilter) async throws -> MediaServerPage {
        let type: String
        switch kind {
        case .movie: type = "Movie"
        case .series: type = "Series"
        default: throw MediaServerError.unsupportedOperation
        }
        let cl = client(for: session)
        let page = try await cl.itemPage(userID: session.userID, types: type, startIndex: startIndex,
                                          sortBy: sort.embyKey, sortOrder: sort.embyOrder,
                                          genre: genre, isPlayed: watchFilter.embyIsPlayed,
                                          includeStudios: kind == .series)
        return map(page, client: cl)
    }

    func discoveryPage(session: MediaServerSession, kind: DiscoveryKind,
                       startIndex: Int) async throws -> MediaServerPage {
        let cl = client(for: session)
        return map(try await cl.discoveryPage(kind, userID: session.userID, startIndex: startIndex), client: cl)
    }

    func movieCatalogPage(session: MediaServerSession, startIndex: Int) async throws -> MediaServerPage {
        let cl = client(for: session)
        let page = try await cl.itemPage(userID: session.userID, types: "Movie", startIndex: startIndex,
                                          includeStudios: true)
        return map(page, client: cl)
    }

    func search(session: MediaServerSession, query: String, startIndex: Int) async throws -> MediaServerPage {
        let cl = client(for: session)
        return map(try await cl.itemPage(userID: session.userID, types: "Movie,Series",
                                          startIndex: startIndex, searchTerm: query), client: cl)
    }

    var supportsCollections: Bool { true }

    func collections(session: MediaServerSession, startIndex: Int) async throws -> [MediaCollection] {
        try await collectionPage(session: session, startIndex: startIndex).items
    }

    func collectionPage(session: MediaServerSession, startIndex: Int) async throws -> MediaServerCollectionPage {
        let cl = client(for: session)
        let page = try await cl.collections(userID: session.userID, startIndex: startIndex, limit: 100)
        let items = page.items.map { item in
            MediaCollection(id: item.id, title: item.name,
                            imageURL: item.imageTags?["Primary"].flatMap { cl.imageURL(itemID: item.id, tag: $0) },
                            backdropURL: item.backdropImageTags?.first.flatMap { cl.backdropURL(itemID: item.id, tag: $0) },
                            overview: item.overview)
        }
        return MediaServerCollectionPage(items: items, totalCount: page.reportedTotalCount)
    }

    func collectionItems(session: MediaServerSession, collectionID: String) async throws -> [MediaItem] {
        let cl = client(for: session)
        let items = try await CollectionPagination.all(id: { $0.id }) { offset, limit in
            let page = try await cl.collectionItems(userID: session.userID, collectionID: collectionID,
                                                   startIndex: offset, limit: limit)
            return CollectionPagination.Page(items: page.items, total: page.reportedTotalCount)
        }
        return items.filter { $0.type == "Movie" || $0.type == "Series" }
            .map { mediaItem(from: $0, client: cl) }
    }

    func collectionHasItems(session: MediaServerSession, collectionID: String, kind: MediaKind) async throws -> Bool {
        let type = kind == .movie ? "Movie" : "Series"
        let page = try await client(for: session).collectionItems(userID: session.userID, collectionID: collectionID,
            limit: 1, types: type)
        return page.items.contains { $0.type == type }
    }

    func movieCollectionItemIDs(session: MediaServerSession, collectionID: String) async throws -> Set<String> {
        Set(try await collectionItems(session: session, collectionID: collectionID)
            .filter { $0.kind == .movie }.map(\.id))
    }

    func seriesCollectionItemIDs(session: MediaServerSession, collectionID: String) async throws -> Set<String> {
        Set(try await collectionItems(session: session, collectionID: collectionID)
            .filter { $0.kind == .series }.map(\.id))
    }

    func genres(session: MediaServerSession) async throws -> [String] {
        try await client(for: session).genres(userID: session.userID)
    }

    func nextUpPage(session: MediaServerSession, seriesID: String?, limit: Int) async throws -> MediaServerPage {
        let cl = client(for: session)
        return map(try await cl.nextUpItems(userID: session.userID, seriesID: seriesID, limit: limit), client: cl)
    }

    func seasons(session: MediaServerSession, seriesID: String) async throws -> [MediaItem] {
        let cl = client(for: session)
        return try await cl.seasons(seriesID: seriesID, userID: session.userID).map { season in
            MediaItem(id: season.id, title: season.name,
                      subtitle: season.indexNumber.map { "Season \($0)" } ?? "Season",
                      kind: .series,
                      imageURL: season.imageTags?["Primary"].flatMap { cl.imageURL(itemID: season.id, tag: $0) },
                      accent: "orange", seasonNumber: season.indexNumber)
        }
    }

    func episodes(session: MediaServerSession, seriesID: String, seasonID: String) async throws -> [MediaItem] {
        let cl = client(for: session)
        return try await cl.episodes(seriesID: seriesID, seasonID: seasonID, userID: session.userID)
            .map { mediaItem(from: $0, client: cl) }
    }

    func televisionEpisodes(session: MediaServerSession, seriesID: String, seasonID: String) async throws -> [MediaItem] {
        let cl = client(for: session)
        var offset = 0
        var rows: [EmbyItem] = []
        var seen = Set<String>()
        while true {
            try Task.checkCancellation()
            let page = try await cl.televisionEpisodes(seriesID: seriesID, seasonID: seasonID, userID: session.userID,
                                                       offset: offset, limit: 100)
            let fresh = page.items.filter { seen.insert($0.id).inserted }
            rows += fresh
            offset += page.items.count
            if fresh.isEmpty || offset >= page.totalCount { break }
        }
        return rows.map { mediaItem(from: $0, client: cl, includesTechnicalMetadata: true) }
    }

    func item(session: MediaServerSession, id: String) async throws -> MediaItem {
        let cl = client(for: session)
        return mediaItem(from: try await cl.item(userID: session.userID, itemID: id), client: cl)
    }

    func movieDetails(session: MediaServerSession, id: String) async throws -> MediaItem {
        let cl = client(for: session)
        return mediaItem(from: try await cl.movieDetails(userID: session.userID, itemID: id), client: cl)
    }

    func providerIDPage(session: MediaServerSession, kind: MediaKind,
                        startIndex: Int, limit: Int) async throws -> MediaServerProviderIDPage {
        let type: String
        switch kind {
        case .movie: type = "Movie"
        case .series: type = "Series"
        default: throw MediaServerError.unsupportedOperation
        }
        let page = try await client(for: session).providerIDPage(userID: session.userID, type: type,
                                                                 startIndex: startIndex, limit: limit)
        return MediaServerProviderIDPage(items: page.items.map { .init(itemID: $0.id, ids: $0.providerIds) },
                                         totalCount: page.totalCount)
    }

    func exactProviderIDPage(session: MediaServerSession, kind: MediaKind,
                             tmdbID: Int) async throws -> MediaServerProviderIDPage {
        let type: String
        switch kind { case .movie: type = "Movie"; case .series: type = "Series"; default: throw MediaServerError.unsupportedOperation }
        let page = try await client(for: session).exactProviderIDPage(userID: session.userID, type: type, tmdbID: tmdbID)
        return MediaServerProviderIDPage(items: page.items.map { MediaServerProviderIDRecord(itemID: $0.id, ids: $0.providerIds) },
                                         totalCount: page.totalCount)
    }

    func candidateProviderIDPage(session: MediaServerSession, kind: MediaKind,
                                 searchTerm: String, limit: Int) async throws -> MediaServerPage {
        let type: String
        switch kind { case .movie: type = "Movie"; case .series: type = "Series"; default: throw MediaServerError.unsupportedOperation }
        let cl = client(for: session)
        let page = try await cl.candidateProviderIDPage(userID: session.userID, type: type,
                                                        searchTerm: searchTerm, limit: limit)
        return map(page, client: cl)
    }

    func artworkData(session: MediaServerSession, at url: URL) async throws -> Data {
        try await client(for: session).artworkData(url: url)
    }

    // MARK: - Playback Source Resolution

    func playbackSource(session: MediaServerSession, itemID: String) async throws -> PlaybackSource {
        let cl = client(for: session)
        let info: EmbyPlaybackInfo
        do {
            info = try await cl.playbackInfo(itemID: itemID, userID: session.userID)
        } catch {
            Self.playbackLog.error("emby_playback_info_failed error=\(Self.errorKind(error), privacy: .public)")
            throw error
        }
        return try EmbyPlaybackSourceSelector.select(from: info, client: cl, itemID: itemID,
                                                     deviceID: clientIdentity.deviceID)
    }

    // MARK: - Chapter-Based Marker Parsing

    func mediaSegments(session: MediaServerSession, itemID: String) async throws -> [MediaSegment] {
        let cl = client(for: session)
        let detail = try await cl.item(userID: session.userID, itemID: itemID)
        let chapters = detail.chapters ?? detail.mediaSources?.first?.chapters
        return EmbyAPIClient.extractMediaSegments(from: chapters, runtimeTicks: detail.runTimeTicks)
    }

    private static let playbackLog = Logger(subsystem: "com.cubbiestream.app", category: "EmbyPlayback")

    static func errorKind(_ error: Error) -> String {
        switch error {
        case EmbyAPIError.unauthorized: "unauthorized"
        case EmbyAPIError.forbidden: "forbidden"
        case EmbyAPIError.requestFailed(let status): "http_\(status)"
        case EmbyAPIError.signInRouteMissing(let status): "sign_in_route_missing_\(status)"
        case EmbyAPIError.decodingFailed: "decoding_failed"
        case EmbyAPIError.invalidPlayback: "invalid_playback"
        case EmbyAPIError.invalidResponse: "invalid_response"
        case EmbyAPIError.invalidServerURL: "invalid_server_url"
        case let error as URLError: "url_error_\(error.code.rawValue)"
        default: "other"
        }
    }

    private func client(for session: MediaServerSession) -> EmbyAPIClient {
        EmbyAPIClient(serverURL: session.serverURL, accessToken: session.credential,
                      clientIdentity: clientIdentity, session: httpSession)
    }

    private func map(_ page: EmbyItemsPage, client: EmbyAPIClient) -> MediaServerPage {
        MediaServerPage(items: page.items.map { mediaItem(from: $0, client: client) }, totalCount: page.totalCount)
    }

    private func mediaItem(from item: EmbyItem, client: EmbyAPIClient,
                           includesTechnicalMetadata: Bool = false) -> MediaItem {
        let kind: MediaKind = item.type == "Episode" ? .episode : item.type == "Movie" ? .movie : .series
        let year = item.premiereDate.flatMap { Int($0.prefix(4)) }
        let minutes = item.runTimeTicks.map { Int($0 / 600_000_000) }
        let subtitle: String
        if kind == .episode {
            let episode = item.indexNumber.map { "E\($0)" } ?? "Episode"
            let season = item.parentIndexNumber.map { "S\($0)" } ?? ""
            subtitle = [item.seriesName, season + episode].compactMap { $0 }.joined(separator: " · ")
        } else {
            subtitle = [year.map(String.init), minutes.map { "\($0)m" }].compactMap { $0 }.joined(separator: " · ")
        }
        let primaryTag = item.imageTags?["Primary"]
        let backdrop = item.backdropImageTags?.first.flatMap { client.backdropURL(itemID: item.id, tag: $0) }
        let thumb = item.imageTags?["Thumb"].flatMap { client.thumbURL(itemID: item.id, tag: $0) }
        let logo = item.imageTags?["Logo"].flatMap { client.logoURL(itemID: item.id, tag: $0) }
        let cast = (item.people ?? []).filter { $0.type == nil || $0.type == "Actor" }.prefix(12).map { person in
            MediaCastMember(id: person.id ?? "\(item.id)-\(person.name)", name: person.name, role: person.role,
                            imageURL: person.id.flatMap { client.personImageURL(personID: $0, tag: person.primaryImageTag) })
        }
        var result = MediaItem(id: item.id, title: item.name, subtitle: subtitle, kind: kind,
                               imageURL: primaryTag.flatMap { client.imageURL(itemID: item.id, tag: $0) },
                               backdropURL: backdrop, thumbURL: thumb, logoURL: logo,
                               accent: kind == .movie ? "purple" : "orange", overview: item.overview,
                               year: year, genres: item.genres ?? [], runtimeMinutes: minutes,
                               dateCreated: item.dateCreated, rating: item.communityRating,
                               isPlayed: item.userData?.played ?? false, isFavorite: item.userData?.isFavorite ?? false,
                               resumePositionTicks: item.userData?.playbackPositionTicks ?? 0,
                               seriesName: item.seriesName, seriesID: item.seriesID,
                               seasonNumber: item.parentIndexNumber, episodeNumber: item.indexNumber,
                               unplayedItemCount: item.userData?.unplayedItemCount, cast: Array(cast),
                               tmdbID: Self.verifiedTMDBID(item.providerIds),
                               tvdbID: Self.verifiedTVDBID(item.providerIds),
                               imdbID: Self.verifiedIMDbID(item.providerIds))
        if kind == .movie || (kind == .series && (item.criticRating != nil || item.studios?.isEmpty == false)) || includesTechnicalMetadata {
            let video = item.mediaStreams?.first { $0.type.caseInsensitiveCompare("Video") == .orderedSame }
            let audio = item.mediaStreams?.first { $0.type.caseInsensitiveCompare("Audio") == .orderedSame }
            result.movieMetadata = MovieProviderMetadata(
                studios: item.studios?.compactMap(\.name),
                criticRating: item.criticRating, width: video?.width, height: video?.height,
                videoRange: video?.videoRangeType, audioCodec: audio?.codec, audioChannels: audio?.channels
            )
        }
        return result
    }

    static func verifiedTMDBID(_ providerIDs: [String: String]?) -> Int? {
        verifiedInteger(providerIDs, key: "Tmdb")
    }

    static func verifiedTVDBID(_ providerIDs: [String: String]?) -> Int? {
        verifiedInteger(providerIDs, key: "Tvdb")
    }

    static func verifiedIMDbID(_ providerIDs: [String: String]?) -> String? {
        guard let pair = providerIDs?.first(where: { $0.key.caseInsensitiveCompare("Imdb") == .orderedSame }) else { return nil }
        let value = pair.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.range(of: #"^tt[0-9]{5,10}$"#, options: .regularExpression) != nil else { return nil }
        return value
    }

    private static func verifiedInteger(_ providerIDs: [String: String]?, key: String) -> Int? {
        guard let pair = providerIDs?.first(where: { $0.key.caseInsensitiveCompare(key) == .orderedSame }),
              let value = Int(pair.value), value > 0 else { return nil }
        return value
    }
}

// MARK: - Emby Playback Source Selection

enum EmbyPlaybackSourceSelector {
    static func select(from info: EmbyPlaybackInfo, client: EmbyAPIClient,
                       itemID: String, deviceID: String) throws -> PlaybackSource {
        let sessionID = info.playSessionID

        // 1. Direct Play: AetherEngine handles almost all containers and codecs natively.
        if let source = info.mediaSources.first(where: { $0.supportsDirectPlay && $0.isAetherCompatible }) {
            let path = source.directStreamUrl.flatMap { $0.isEmpty ? nil : $0 }
                ?? staticStreamPath(itemID: itemID, mediaSourceID: source.id,
                                    playSessionID: sessionID, deviceID: deviceID)
            return try make(source, path: path, mode: .directPlay, client: client,
                            itemID: itemID, playSessionID: sessionID, deviceID: deviceID)
        }

        // 2. Direct Stream (Remux): container changed, video/audio copied.
        if let source = info.mediaSources.first(where: { $0.supportsDirectStream && $0.directStreamUrl?.isEmpty == false }) {
            return try make(source, path: source.directStreamUrl!, mode: .directStream,
                            client: client, itemID: itemID, playSessionID: sessionID, deviceID: deviceID)
        }

        // 3. Server Transcoding (HLS)
        if let source = info.mediaSources.first(where: { $0.supportsTranscoding && $0.transcodingUrl?.isEmpty == false }) {
            return try make(source, path: source.transcodingUrl!, mode: .transcoding,
                            client: client, itemID: itemID, playSessionID: sessionID, deviceID: deviceID,
                            keepsCredentialQuery: true)
        }

        let reason = info.errorCode.map { " (\($0))" } ?? ""
        throw EmbyAPIError.invalidPlayback("Emby offered no playable stream\(reason). Check whether server transcoding is available or if Emby Premiere is required for this title.")
    }

    static func staticStreamPath(itemID: String, mediaSourceID: String, playSessionID: String?,
                                 deviceID: String) -> String {
        var components = URLComponents()
        components.path = "Videos/\(itemID)/stream"
        components.queryItems = [
            URLQueryItem(name: "Static", value: "true"),
            URLQueryItem(name: "MediaSourceId", value: mediaSourceID),
            URLQueryItem(name: "DeviceId", value: deviceID)
        ] + (playSessionID.map { [URLQueryItem(name: "PlaySessionId", value: $0)] } ?? [])
        return components.string ?? "Videos/\(itemID)/stream?Static=true"
    }

    static func make(_ source: EmbyMediaSource, path: String, mode: PlaybackMode,
                     client: EmbyAPIClient, itemID: String,
                     playSessionID: String?, deviceID: String,
                     keepsCredentialQuery: Bool = false) throws -> PlaybackSource {
        let video = source.mediaStreams?.first { $0.type.caseInsensitiveCompare("Video") == .orderedSame }
        let audio = source.mediaStreams?.first { $0.type.caseInsensitiveCompare("Audio") == .orderedSame }
        let resolution = (video?.width).flatMap { width in video?.height.map { "\(width)×\($0)" } } ?? "—"
        let deliveredContainer = switch mode {
        case .directPlay: source.displayContainer ?? "—"
        case .directStream: "MP4 remux"
        case .transcoding: "HLS"
        }

        let sessionID = playSessionID ?? URLComponents(string: path)?.queryItems?
            .first(where: { $0.name.caseInsensitiveCompare("PlaySessionId") == .orderedSame })?.value

        let reporter = EmbyPlaybackReporter(client: client, itemID: itemID, mediaSourceID: source.id,
                                            playSessionID: sessionID, mode: mode, deviceID: deviceID)

        return PlaybackSource(
            url: try client.resolvedPlaybackURL(path, keepsCredentialQuery: keepsCredentialQuery),
            httpHeaders: client.headers,
            mode: mode,
            container: deliveredContainer,
            videoCodec: video?.codec ?? "—",
            audioCodec: audio?.codec ?? "—",
            resolution: resolution,
            reporting: reporter
        )
    }
}

// MARK: - Emby Playback Reporter

private struct EmbyPlaybackReporter: PlaybackReportTransport {
    let client: EmbyAPIClient
    let itemID: String
    let mediaSourceID: String
    let playSessionID: String?
    let mode: PlaybackMode
    let deviceID: String

    func send(_ event: PlaybackReportEvent) async throws {
        let method: String
        switch mode {
        case .directPlay: method = "DirectPlay"
        case .directStream: method = "DirectStream"
        case .transcoding: method = "Transcode"
        }
        try await client.reportPlayback(event, itemID: itemID, mediaSourceID: mediaSourceID,
                                        playSessionID: playSessionID, playMethod: method)
        if case .stop = event, mode == .transcoding {
            await client.stopActiveEncoding(deviceID: deviceID, playSessionID: playSessionID)
        }
    }
}

private extension LibrarySort {
    var embyKey: String {
        switch self {
        case .title: "SortName"
        case .dateAdded: "DateCreated"
        case .releaseDate: "PremiereDate"
        case .rating: "CommunityRating"
        }
    }
    var embyOrder: String { self == .title ? "Ascending" : "Descending" }
}

private extension LibraryWatchFilter {
    var embyIsPlayed: Bool? {
        switch self {
        case .all: nil
        case .unwatched: false
        case .watched: true
        }
    }
}
