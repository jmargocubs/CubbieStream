import Foundation

typealias SiloMediaServerAdapter = MediaBrowserAdapter<SiloCompatibilityPolicy>

struct SiloCompatibilityPolicy: MediaBrowserServerPolicy {
    static let provider = MediaServerProvider.silo
    var clientIdentity: MediaBrowserClientIdentity? { nil }

    func authenticate(serverURL: URL, session: URLSession, username: String,
                      password: String) async throws -> JellyfinAuthResponse {
        if await SiloNativeAPIProbe.detect(serverURL: serverURL, session: session) != nil {
            // Identify a native listener using a public request before placing a password in any
            // request body. The endpoint is informational and same-origin validated by the probe.
            throw SiloEndpointError.nativeAPIRequiresCompatibleListener
        }
        do {
            return try await JellyfinAPIClient(serverURL: serverURL, session: session)
                .authenticate(username: username, password: password)
        } catch JellyfinAPIError.signInRouteMissing(let status) {
            // A 404/405 on the MediaBrowser sign-in route can mean the native Silo listener was
            // entered. Probe only its public, credential-free system-info endpoint; never try
            // native authentication or replay the password against an inferred route.
            if await SiloNativeAPIProbe.detect(serverURL: serverURL, session: session) != nil {
                throw SiloEndpointError.nativeAPIRequiresCompatibleListener
            }
            throw JellyfinAPIError.signInRouteMissing(status)
        }
    }

    func selectPlayback(from info: JellyfinPlaybackInfo, client: JellyfinAPIClient,
                        itemID: String) throws -> PlaybackSource {
        try SiloPlaybackSourceSelector.select(from: info, client: client, itemID: itemID)
    }
}

extension MediaBrowserAdapter where Policy == SiloCompatibilityPolicy {
    init(session: URLSession = .shared) {
        self.init(httpSession: session, policy: SiloCompatibilityPolicy())
    }
}

/// Pure Silo source selection. The player receives only PlaybackSource.
enum SiloPlaybackSourceSelector {
    static func select(from info: JellyfinPlaybackInfo, client: JellyfinAPIClient,
                       itemID: String? = nil) throws -> PlaybackSource {
        if let source = info.mediaSources.first(where: { $0.supportsDirectPlay && $0.directStreamUrl?.isEmpty == false && $0.isAetherCompatible }) {
            return try MediaBrowserPlaybackSource.make(source, path: source.directStreamUrl!, mode: .directPlay,
                            client: client, itemID: itemID, playSessionID: info.playSessionID)
        }
        if let source = info.mediaSources.first(where: { $0.supportsDirectStream && $0.directStreamUrl?.isEmpty == false }) {
            return try MediaBrowserPlaybackSource.make(source, path: source.directStreamUrl!, mode: .directStream,
                            client: client, itemID: itemID, playSessionID: info.playSessionID)
        }
        if let source = info.mediaSources.first(where: { $0.supportsTranscoding && $0.transcodingUrl?.isEmpty == false }) {
            return try MediaBrowserPlaybackSource.make(source, path: source.transcodingUrl!, mode: .transcoding,
                            client: client, itemID: itemID, playSessionID: info.playSessionID)
        }
        let reason = info.errorCode.map { " (\($0))" } ?? ""
        throw JellyfinAPIError.invalidPlayback("Silo offered no supported playback URL\(reason). Try another media version or check server transcoding availability.")
    }
}
