import Foundation

struct PlexMediaServerAdapter: MediaServerAdapter {
    let clientIdentifier: String
    let http: URLSession
    var provider: MediaServerProvider { .plex }
    var operations: Set<MediaServerOperation> { [.savedSession, .libraries, .pagination, .metadata, .artwork, .playbackSources, .playbackProgressReporting] }

    init(clientIdentifier: String, session: URLSession = .shared) {
        self.clientIdentifier = clientIdentifier; self.http = session
    }

    private var api: PlexAPIClient { PlexAPIClient(session: http, clientIdentifier: clientIdentifier) }

    func authenticate(serverURL: URL, username: String, password: String) async throws -> MediaServerSession {
        throw MediaServerError.unsupportedOperation // Plex uses the account PIN flow.
    }
    func restoreSession(from storedCredential: String) -> MediaServerSession? {
        guard let data = storedCredential.data(using: .utf8),
              let saved = try? JSONDecoder().decode(Saved.self, from: data),
              let url = URL(string: saved.url), url.scheme == "https" else { return nil }
        return MediaServerSession(serverURL: url, userID: saved.userID, userName: saved.name, credential: saved.token)
    }
    func storedCredential(for session: MediaServerSession) throws -> String {
        let saved = Saved(url: session.serverURL.absoluteString, userID: session.userID,
                          name: session.userName, token: session.credential)
        return String(decoding: try JSONEncoder().encode(saved), as: UTF8.self)
    }
    private struct Saved: Codable { let url: String; let userID: String; let name: String; let token: String }
    func isAuthenticationFailure(_ error: Error) -> Bool { if case PlexError.unauthorized = error { return true }; return false }

    func serverInfo(session: MediaServerSession) async throws -> MediaServerInfo {
        _ = try await api.container("", server: session.serverURL, token: session.credential)
        return MediaServerInfo(serverName: session.userName, version: nil, id: nil)
    }
    func libraries(session: MediaServerSession) async throws -> [MediaLibrary] {
        let body = try await api.container("library/sections", server: session.serverURL, token: session.credential)
        return (body.Directory ?? []).filter { $0.type == "movie" || $0.type == "show" }
            .map { MediaLibrary(id: $0.key, name: $0.title, collectionType: $0.type, itemCount: nil) }
    }
    func libraryPage(session: MediaServerSession, kind: MediaKind, startIndex: Int,
                     sort: LibrarySort, genre: String?, watchFilter: LibraryWatchFilter) async throws -> MediaServerPage {
        let sections = try await libraries(session: session).filter { $0.collectionType == (kind == .movie ? "movie" : "show") }
        var items: [MediaItem] = []
        var total = 0
        for section in sections {
            let body = try await api.container("library/sections/\(section.id)/all", server: session.serverURL,
                                               token: session.credential,
                                               query: [URLQueryItem(name: "X-Plex-Container-Start", value: String(startIndex)),
                                                       URLQueryItem(name: "X-Plex-Container-Size", value: "50")])
            items += (body.Metadata ?? []).compactMap { map($0, session: session) }
            total += body.totalSize ?? body.size ?? 0
        }
        return MediaServerPage(items: items, totalCount: total)
    }
    func item(session: MediaServerSession, id: String) async throws -> MediaItem {
        let body = try await api.container("library/metadata/\(id)", server: session.serverURL, token: session.credential)
        guard let item = body.Metadata?.first.flatMap({ map($0, session: session) }) else { throw PlexError.invalidResponse }
        return item
    }
    private func map(_ value: PlexContainer.Metadata, session: MediaServerSession) -> MediaItem? {
        let kind: MediaKind
        switch value.type { case "movie": kind = .movie; case "show": kind = .series; case "episode": kind = .episode; default: return nil }
        func artwork(_ path: String?) -> URL? {
            guard let path, let url = URL(string: path, relativeTo: session.serverURL)?.absoluteURL else { return nil }
            return url
        }
        return MediaItem(id: value.ratingKey, title: value.title, subtitle: value.grandparentTitle ?? "",
                         kind: kind, imageURL: artwork(value.thumb), backdropURL: artwork(value.art),
                         accent: "plex", overview: value.summary, year: value.year,
                         runtimeMinutes: value.duration.map { $0 / 60000 }, isPlayed: (value.viewCount ?? 0) > 0,
                         resumePositionTicks: Int64(value.viewOffset ?? 0) * 10_000,
                         seriesName: value.grandparentTitle, seriesID: value.grandparentRatingKey,
                         seasonNumber: value.parentIndex, episodeNumber: value.index)
    }
    func artworkData(session: MediaServerSession, at url: URL) async throws -> Data {
        guard url.host == session.serverURL.host else { throw PlexError.noSecureConnection }
        return try await api.request(url, token: session.credential)
    }
    var supportsCollections: Bool { true }
    func collections(session: MediaServerSession, startIndex: Int) async throws -> [MediaCollection] {
        let body = try await api.container("library/collections", server: session.serverURL,
                                           token: session.credential,
                                           query: [URLQueryItem(name: "X-Plex-Container-Start", value: String(startIndex)),
                                                   URLQueryItem(name: "X-Plex-Container-Size", value: "50")])
        return (body.Metadata ?? []).map { value in
            MediaCollection(id: value.ratingKey, title: value.title,
                            imageURL: value.thumb.flatMap { URL(string: $0, relativeTo: session.serverURL)?.absoluteURL },
                            backdropURL: value.art.flatMap { URL(string: $0, relativeTo: session.serverURL)?.absoluteURL },
                            overview: value.summary)
        }
    }
    func collectionItems(session: MediaServerSession, collectionID: String) async throws -> [MediaItem] {
        let body = try await api.container("library/collections/\(collectionID)/items", server: session.serverURL,
                                           token: session.credential)
        return (body.Metadata ?? []).compactMap { map($0, session: session) }
    }
    func playlists(session: MediaServerSession) async throws -> [MediaCollection] {
        let body = try await api.container("playlists", server: session.serverURL, token: session.credential)
        return (body.Metadata ?? []).map { value in
            MediaCollection(id: value.ratingKey, title: value.title,
                            imageURL: value.thumb.flatMap { URL(string: $0, relativeTo: session.serverURL)?.absoluteURL },
                            overview: value.summary)
        }
    }
    func playlistItems(session: MediaServerSession, playlistID: String) async throws -> [MediaItem] {
        let body = try await api.container("playlists/\(playlistID)/items", server: session.serverURL,
                                           token: session.credential)
        return (body.Metadata ?? []).compactMap { map($0, session: session) }
    }
    func playbackSource(session: MediaServerSession, itemID: String) async throws -> PlaybackSource {
        try await PlexPlaybackService(api: api).source(session: session, itemID: itemID, policy: .direct)
    }
    func discoveryPage(session: MediaServerSession, kind: DiscoveryKind, startIndex: Int) async throws -> MediaServerPage { throw MediaServerError.unsupportedOperation }
    func search(session: MediaServerSession, query: String, startIndex: Int) async throws -> MediaServerPage { throw MediaServerError.unsupportedOperation }
    func genres(session: MediaServerSession) async throws -> [String] { [] }
    func nextUpPage(session: MediaServerSession, seriesID: String?, limit: Int) async throws -> MediaServerPage { throw MediaServerError.unsupportedOperation }
    func seasons(session: MediaServerSession, seriesID: String) async throws -> [MediaItem] { throw MediaServerError.unsupportedOperation }
    func episodes(session: MediaServerSession, seriesID: String, seasonID: String) async throws -> [MediaItem] { throw MediaServerError.unsupportedOperation }
    func providerIDPage(session: MediaServerSession, kind: MediaKind, startIndex: Int, limit: Int) async throws -> MediaServerProviderIDPage { throw MediaServerError.unsupportedOperation }
}
