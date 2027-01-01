import Foundation

typealias JellyfinMediaServerAdapter = MediaBrowserAdapter<JellyfinServerPolicy>

struct JellyfinServerPolicy: MediaBrowserServerPolicy {
    static let provider = MediaServerProvider.jellyfin
    let identity: MediaBrowserClientIdentity
    var clientIdentity: MediaBrowserClientIdentity? { identity }

    func authenticate(serverURL: URL, session: URLSession, username: String,
                      password: String) async throws -> JellyfinAuthResponse {
        try await JellyfinAPIClient(serverURL: serverURL, clientIdentity: identity, session: session)
            .authenticate(username: username, password: password)
    }

    func selectPlayback(from info: JellyfinPlaybackInfo, client: JellyfinAPIClient,
                        itemID: String) throws -> PlaybackSource {
        try JellyfinPlaybackSourceSelector.select(from: info, client: client, itemID: itemID,
                                                  deviceID: identity.deviceID)
    }
}

extension MediaBrowserAdapter where Policy == JellyfinServerPolicy {
    init(session: URLSession = .shared, identity: MediaBrowserClientIdentity) {
        self.init(httpSession: session, policy: JellyfinServerPolicy(identity: identity))
    }

    func authenticateJellyfinQuickConnect(serverURL: URL, onCode: @MainActor (String) -> Void) async throws -> MediaServerSession {
        let result = try await JellyfinAPIClient(serverURL: serverURL, clientIdentity: policy.identity,
                                                 session: httpSession)
            .quickConnect(onCode: onCode)
        return MediaServerSession(serverURL: serverURL, userID: result.user.id,
                                  userName: result.user.name, credential: result.accessToken)
    }

    func validateJellyfinSession(_ session: MediaServerSession) async throws -> JellyfinUser {
        return try await client(for: session).validateSession(userID: session.userID)
    }

    func endJellyfinSession(_ session: MediaServerSession) async throws {
        try await client(for: session).endSession()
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
            return try MediaBrowserPlaybackSource.make(source, path: path, mode: .directPlay, client: client,
                                                       itemID: itemID, playSessionID: sessionID)
        }
        if let source = info.mediaSources.first(where: { $0.supportsDirectStream && $0.directStreamUrl?.isEmpty == false }) {
            return try MediaBrowserPlaybackSource.make(source, path: source.directStreamUrl!, mode: .directStream,
                                                       client: client, itemID: itemID, playSessionID: sessionID)
        }
        if let source = info.mediaSources.first(where: { $0.supportsTranscoding && $0.transcodingUrl?.isEmpty == false }) {
            return try MediaBrowserPlaybackSource.make(source, path: source.transcodingUrl!, mode: .transcoding,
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
