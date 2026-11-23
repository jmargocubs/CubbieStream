import Foundation

/// Which MediaBrowser-protocol server an adapter talks to. `.silo` keeps the established Silo
/// wire format unchanged; `.jellyfin` uses genuine Jellyfin client authorization and stream rules.
enum MediaBrowserFlavor: Equatable, Sendable {
    case silo
    case jellyfin(MediaBrowserClientIdentity)
}

/// One adapter for MediaBrowser-protocol servers. The name is historical: with the default
/// `.silo` flavor it preserves the existing Silo wire format and Jellyfin-compatible routes;
/// `MediaServerAdapterFactory` builds the `.jellyfin` flavor for standalone Jellyfin servers.
struct SiloMediaServerAdapter: MediaServerAdapter {
    let httpSession: URLSession
    let flavor: MediaBrowserFlavor

    init(session: URLSession = .shared, flavor: MediaBrowserFlavor = .silo) {
        httpSession = session
        self.flavor = flavor
    }

    var provider: MediaServerProvider {
        switch flavor {
        case .silo: .silo
        case .jellyfin: .jellyfin
        }
    }

    private var clientIdentity: MediaBrowserClientIdentity? {
        if case .jellyfin(let identity) = flavor { return identity }
        return nil
    }
    var operations: Set<MediaServerOperation> {
        [.passwordAuthentication, .savedSession, .libraries, .pagination, .metadata,
         .artwork, .playbackSources, .playbackProgressReporting, .favorites,
         .resumePositions, .nextUp, .providerIDs, .mediaSegments]
    }

    func authenticate(serverURL: URL, username: String, password: String) async throws -> MediaServerSession {
        let response = try await JellyfinAPIClient(serverURL: serverURL, clientIdentity: clientIdentity,
                                                   session: httpSession)
            .authenticate(username: username, password: password)
        return MediaServerSession(serverURL: serverURL, userID: response.user.id,
                                  userName: response.user.name, credential: response.accessToken)
    }

    func restoreSession(from storedCredential: String) -> MediaServerSession? {
        guard let saved = try? JSONDecoder().decode(SiloSessionCredential.self, from: Data(storedCredential.utf8)),
              let url = URL(string: saved.serverURL) else { return nil }
        return MediaServerSession(serverURL: url, userID: saved.userID,
                                  userName: saved.userName, credential: saved.token)
    }

    func storedCredential(for session: MediaServerSession) throws -> String {
        let saved = SiloSessionCredential(serverURL: session.serverURL.absoluteString,
                                          token: session.credential, userID: session.userID,
                                          userName: session.userName)
        return String(decoding: try JSONEncoder().encode(saved), as: UTF8.self)
    }

    func isAuthenticationFailure(_ error: Error) -> Bool {
        if case JellyfinAPIError.unauthorized = error { return true }
        if case MediaServerError.unauthorized = error { return true }
        return false
    }

    func serverInfo(session: MediaServerSession) async throws -> MediaServerInfo {
        let info = try await client(for: session).serverInfo()
        return MediaServerInfo(serverName: info.serverName, version: info.version, id: info.id)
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
        let client = client(for: session)
        let page = try await client.itemPage(userID: session.userID, types: type, startIndex: startIndex,
                                             sortBy: sort.siloKey, sortOrder: sort.siloOrder,
                                             genre: genre, isPlayed: watchFilter.siloIsPlayed)
        return map(page, client: client)
    }

    func discoveryPage(session: MediaServerSession, kind: DiscoveryKind,
                       startIndex: Int) async throws -> MediaServerPage {
        let client = client(for: session)
        return map(try await client.discoveryPage(kind, userID: session.userID, startIndex: startIndex), client: client)
    }

    func search(session: MediaServerSession, query: String, startIndex: Int) async throws -> MediaServerPage {
        let client = client(for: session)
        return map(try await client.itemPage(userID: session.userID, types: "Movie,Series",
                                             startIndex: startIndex, searchTerm: query), client: client)
    }

    func genres(session: MediaServerSession) async throws -> [String] {
        try await client(for: session).genres(userID: session.userID)
    }

    func nextUpPage(session: MediaServerSession, seriesID: String?, limit: Int) async throws -> MediaServerPage {
        let client = client(for: session)
        return map(try await client.nextUpItems(userID: session.userID, seriesID: seriesID, limit: limit), client: client)
    }

    func seasons(session: MediaServerSession, seriesID: String) async throws -> [MediaItem] {
        let client = client(for: session)
        return try await client.seasons(seriesID: seriesID, userID: session.userID).map { season in
            MediaItem(id: season.id, title: season.name,
                      subtitle: season.indexNumber.map { "Season \($0)" } ?? "Season",
                      kind: .series,
                      imageURL: season.imageTags?["Primary"].flatMap { client.imageURL(itemID: season.id, tag: $0) },
                      accent: "orange", seasonNumber: season.indexNumber)
        }
    }

    func episodes(session: MediaServerSession, seriesID: String, seasonID: String) async throws -> [MediaItem] {
        let client = client(for: session)
        return try await client.episodes(seriesID: seriesID, seasonID: seasonID, userID: session.userID)
            .map { mediaItem(from: $0, client: client) }
    }

    func item(session: MediaServerSession, id: String) async throws -> MediaItem {
        let client = client(for: session)
        return mediaItem(from: try await client.item(userID: session.userID, itemID: id), client: client)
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
        return MediaServerProviderIDPage(items: page.items.map { MediaServerProviderIDRecord(itemID: $0.id, ids: $0.providerIds) }, totalCount: page.totalCount)
    }

    func candidateProviderIDPage(session: MediaServerSession, kind: MediaKind,
                                 searchTerm: String, limit: Int) async throws -> MediaServerPage {
        let type: String
        switch kind { case .movie: type = "Movie"; case .series: type = "Series"; default: throw MediaServerError.unsupportedOperation }
        let client = client(for: session)
        let page = try await client.candidateProviderIDPage(userID: session.userID, type: type,
                                                             searchTerm: searchTerm, limit: limit)
        return map(page, client: client)
    }

    func artworkData(session: MediaServerSession, at url: URL) async throws -> Data {
        try await client(for: session).artworkData(url: url)
    }

    func playbackSource(session: MediaServerSession, itemID: String) async throws -> PlaybackSource {
        let client = client(for: session)
        let info = try await client.playbackInfo(itemID: itemID, userID: session.userID)
        switch flavor {
        case .silo:
            return try SiloPlaybackSourceSelector.select(from: info, client: client, itemID: itemID)
        case .jellyfin(let identity):
            return try JellyfinPlaybackSourceSelector.select(from: info, client: client, itemID: itemID,
                                                             deviceID: identity.deviceID)
        }
    }

    func mediaSegments(session: MediaServerSession, itemID: String) async throws -> [MediaSegment] {
        try await client(for: session).mediaSegments(itemID: itemID).compactMap { dto in
            guard dto.belongs(to: itemID) else { return nil }
            return dto.mediaSegment
        }
    }

    private func client(for session: MediaServerSession) -> JellyfinAPIClient {
        JellyfinAPIClient(serverURL: session.serverURL, accessToken: session.credential,
                          clientIdentity: clientIdentity, session: httpSession)
    }

    private func map(_ page: JellyfinItemsPage, client: JellyfinAPIClient) -> MediaServerPage {
        MediaServerPage(items: page.items.map { mediaItem(from: $0, client: client) }, totalCount: page.totalCount)
    }

    private func mediaItem(from item: JellyfinItem, client: JellyfinAPIClient) -> MediaItem {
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
        return MediaItem(id: item.id, title: item.name, subtitle: subtitle, kind: kind,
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

/// Pure Silo source selection. The player receives only PlaybackSource.
enum SiloPlaybackSourceSelector {
    static func select(from info: JellyfinPlaybackInfo, client: JellyfinAPIClient,
                       itemID: String? = nil) throws -> PlaybackSource {
        if let source = info.mediaSources.first(where: { $0.supportsDirectPlay && $0.directStreamUrl?.isEmpty == false && $0.isAetherCompatible }) {
            return try make(source, path: source.directStreamUrl!, mode: .directPlay,
                            client: client, itemID: itemID, playSessionID: info.playSessionID)
        }
        if let source = info.mediaSources.first(where: { $0.supportsDirectStream && $0.directStreamUrl?.isEmpty == false }) {
            return try make(source, path: source.directStreamUrl!, mode: .directStream,
                            client: client, itemID: itemID, playSessionID: info.playSessionID)
        }
        if let source = info.mediaSources.first(where: { $0.supportsTranscoding && $0.transcodingUrl?.isEmpty == false }) {
            return try make(source, path: source.transcodingUrl!, mode: .transcoding,
                            client: client, itemID: itemID, playSessionID: info.playSessionID)
        }
        let reason = info.errorCode.map { " (\($0))" } ?? ""
        throw JellyfinAPIError.invalidPlayback("Silo offered no supported playback URL\(reason). Try another media version or check server transcoding availability.")
    }

    static func make(_ source: JellyfinMediaSource, path: String, mode: PlaybackMode,
                     client: JellyfinAPIClient, itemID: String?,
                     playSessionID: String?, keepsCredentialQuery: Bool = false) throws -> PlaybackSource {
        let video = source.mediaStreams?.first { $0.type.caseInsensitiveCompare("Video") == .orderedSame }
        let audio = source.mediaStreams?.first { $0.type.caseInsensitiveCompare("Audio") == .orderedSame }
        let resolution = (video?.width).flatMap { width in video?.height.map { "\(width)×\($0)" } } ?? "—"
        let deliveredContainer = switch mode {
        case .directPlay: source.container ?? "—"
        case .directStream: "MP4 remux"
        case .transcoding: "HLS"
        }
        let sessionID = playSessionID ?? URLComponents(string: path)?.queryItems?
            .first(where: { $0.name.caseInsensitiveCompare("PlaySessionId") == .orderedSame })?.value
        let reporter = itemID.map {
            SiloPlaybackReporter(client: client, itemID: $0, mediaSourceID: source.id,
                                 playSessionID: sessionID, mode: mode)
        }
        return PlaybackSource(url: try client.resolvedPlaybackURL(path, keepsCredentialQuery: keepsCredentialQuery),
                              httpHeaders: client.playbackHeaders, mode: mode,
                              container: deliveredContainer,
                              videoCodec: video?.codec ?? "—", audioCodec: audio?.codec ?? "—", resolution: resolution,
                              reporting: reporter)
    }
}

private struct SiloPlaybackReporter: PlaybackReportTransport {
    let client: JellyfinAPIClient
    let itemID: String
    let mediaSourceID: String
    let playSessionID: String?
    let mode: PlaybackMode

    func send(_ event: PlaybackReportEvent) async throws {
        let method: String
        switch mode {
        case .directPlay: method = "DirectPlay"
        case .directStream: method = "DirectStream"
        case .transcoding: method = "Transcode"
        }
        try await client.reportPlayback(event, itemID: itemID, mediaSourceID: mediaSourceID,
                                        playSessionID: playSessionID, playMethod: method)
    }
}

/// Stream selection for a standalone Jellyfin server. The request advertises AetherEngine's broad
/// direct-play profile (MKV, HEVC, AV1, DTS, TrueHD…), so most files play untouched; Jellyfin only
/// transcodes what Aether cannot open. Kyro Labs Build 117 advertised MP4/H.264 only, which forced
/// most libraries into server transcodes.
enum JellyfinPlaybackSourceSelector {
    static func select(from info: JellyfinPlaybackInfo, client: JellyfinAPIClient,
                       itemID: String, deviceID: String) throws -> PlaybackSource {
        let sessionID = info.playSessionID
        if let source = info.mediaSources.first(where: { $0.supportsDirectPlay && $0.isAetherCompatible }) {
            let path = source.directStreamUrl.flatMap { $0.isEmpty ? nil : $0 }
                ?? staticStreamPath(itemID: itemID, mediaSourceID: source.id,
                                    playSessionID: sessionID, deviceID: deviceID)
            return try SiloPlaybackSourceSelector.make(source, path: path, mode: .directPlay, client: client,
                                                       itemID: itemID, playSessionID: sessionID)
        }
        if let source = info.mediaSources.first(where: { $0.supportsDirectStream && $0.directStreamUrl?.isEmpty == false }) {
            return try SiloPlaybackSourceSelector.make(source, path: source.directStreamUrl!, mode: .directStream,
                                                       client: client, itemID: itemID, playSessionID: sessionID)
        }
        if let source = info.mediaSources.first(where: { $0.supportsTranscoding && $0.transcodingUrl?.isEmpty == false }) {
            return try SiloPlaybackSourceSelector.make(source, path: source.transcodingUrl!, mode: .transcoding,
                                                       client: client, itemID: itemID, playSessionID: sessionID,
                                                       keepsCredentialQuery: true)
        }
        let reason = info.errorCode.map { " (\($0))" } ?? ""
        throw JellyfinAPIError.invalidPlayback("Jellyfin offered no playable stream\(reason). Check that this account may play or transcode this title.")
    }

    /// Jellyfin's static stream route. Credentials travel in the Authorization header, never here.
    static func staticStreamPath(itemID: String, mediaSourceID: String, playSessionID: String?,
                                 deviceID: String) -> String {
        var components = URLComponents()
        components.path = "Videos/\(itemID)/stream"
        components.queryItems = [URLQueryItem(name: "Static", value: "true"),
                                 URLQueryItem(name: "MediaSourceId", value: mediaSourceID),
                                 URLQueryItem(name: "DeviceId", value: deviceID)]
            + (playSessionID.map { [URLQueryItem(name: "PlaySessionId", value: $0)] } ?? [])
        return components.string ?? "Videos/\(itemID)/stream?Static=true"
    }
}

extension JellyfinMediaSource {
    var isAetherCompatible: Bool {
        guard let container else { return true }
        return ["mkv", "mp4", "m4v", "mov", "webm", "avi", "ts", "mpegts", "asf", "wmv", "flv", "ogg", "ogv"].contains(container.lowercased())
    }
}

private extension LibrarySort {
    var siloKey: String {
        switch self {
        case .title: "SortName"
        case .dateAdded: "DateCreated"
        case .releaseDate: "PremiereDate"
        case .rating: "CommunityRating"
        }
    }
    var siloOrder: String { self == .title ? "Ascending" : "Descending" }
}

private extension LibraryWatchFilter {
    var siloIsPlayed: Bool? {
        switch self {
        case .all: nil
        case .unwatched: false
        case .watched: true
        }
    }
}
