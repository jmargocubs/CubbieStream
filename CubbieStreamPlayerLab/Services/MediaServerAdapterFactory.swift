import Foundation

/// HayReel's identity toward MediaBrowser-protocol servers. Jellyfin binds sessions and access
/// tokens to the device ID, so it is generated once per installation and kept. It is not a
/// secret and contains no hardware identifier.
enum KyroXClientIdentity {
    static let deviceIDKey = "kyrox.mediabrowser.device-id"
    static let clientName = "HayReel"

    static func current(defaults: UserDefaults = .standard, device: String = "iPhone",
                        bundle: Bundle = .main) -> MediaBrowserClientIdentity {
        let deviceID: String
        if let saved = defaults.string(forKey: deviceIDKey), !saved.isEmpty {
            deviceID = saved
        } else {
            deviceID = UUID().uuidString.lowercased()
            defaults.set(deviceID, forKey: deviceIDKey)
        }
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        return MediaBrowserClientIdentity(client: clientName, device: device, deviceID: deviceID, version: version)
    }
}

/// Builds the adapter for a saved connection's provider. Planned providers (Emby, Plex) have no
/// adapter yet and return nil, so they can never appear connected.
enum MediaServerAdapterFactory {
    static func adapter(for provider: MediaServerProvider, session: URLSession = .shared,
                        identity: @autoclosure () -> MediaBrowserClientIdentity = KyroXClientIdentity.current())
        -> (any MediaServerAdapter)? {
        switch provider {
        case .silo: SiloMediaServerAdapter(session: session)
        case .jellyfin: SiloMediaServerAdapter(session: session, flavor: .jellyfin(identity()))
        case .emby: EmbyMediaServerAdapter(session: session, identity: identity())
        case .plex: nil
        }
    }

    /// What "Test connection" learned about a server before sign-in.
    struct ProbeResult: Equatable {
        let serverName: String?
        let version: String?
        let productName: String?
        /// Set when the server identifies as a different product than the one chosen.
        let warning: String?
    }

    /// Reaches `System/Info/Public` without credentials. For Jellyfin it also checks the product
    /// name, so an Emby server or a Silo endpoint picked as "Jellyfin" is flagged, not guessed.
    static func probe(provider: MediaServerProvider, serverURL: URL,
                      session: URLSession = .shared) async throws -> ProbeResult {
        if provider == .emby {
            let client = EmbyAPIClient(serverURL: serverURL, session: session)
            let info: EmbyServerInfo
            do {
                info = try await client.publicServerInfo()
            } catch EmbyAPIError.requestFailed(let status) where status == 404 || status == 405 {
                throw EmbyAPIError.signInRouteMissing(status)
            }
            return ProbeResult(serverName: info.serverName, version: info.version, productName: info.productName,
                               warning: warning(for: provider, productName: info.productName))
        }
        let client = JellyfinAPIClient(serverURL: serverURL, session: session)
        let info: JellyfinServerInfo
        do {
            info = try await client.publicServerInfo()
        } catch JellyfinAPIError.requestFailed(let status) where status == 404 || status == 405 {
            if provider == .silo {
                if let native = await SiloNativeAPIProbe.detect(serverURL: serverURL, session: session) {
                    return ProbeResult(serverName: nil, version: native.version, productName: "Silo native API",
                                       warning: SiloNativeAPIProbe.compatibilityMessage)
                }
            }
            // Typical when a Silo server's native API/web port is entered instead of its
            // Jellyfin-compatible listener, or a reverse-proxy subpath is missing.
            throw JellyfinAPIError.signInRouteMissing(status)
        }
        return ProbeResult(serverName: info.serverName, version: info.version, productName: info.productName,
                           warning: warning(for: provider, productName: info.productName))
    }

    static func warning(for provider: MediaServerProvider, productName: String?) -> String? {
        if provider == .emby {
            guard let product = productName?.lowercased() else {
                return "This server did not identify itself as an Emby server."
            }
            if product.contains("emby") { return nil }
            if product.contains("jellyfin") { return "This is a Jellyfin server. Choose Jellyfin instead." }
            return "This server identifies as \(productName ?? "another product"), not Emby."
        }
        guard provider == .jellyfin else { return nil }
        guard let product = productName?.lowercased() else {
            return "This server did not identify itself as Jellyfin. If it is a Silo server, choose Silo instead."
        }
        if product.contains("jellyfin") { return nil }
        if product.contains("emby") { return "This is an Emby server. Choose Emby instead." }
        return "This server identifies as \(productName ?? "another product"), not Jellyfin."
    }

    /// Normalizes typed server addresses: adds https when no scheme is given and drops a trailing
    /// slash, keeping any reverse-proxy subpath (`https://host/jellyfin`).
    static func normalizedServerURL(_ text: String) -> URL? {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        let lowered = value.lowercased()
        if !lowered.hasPrefix("http://") && !lowered.hasPrefix("https://") {
            // Another scheme (ftp://, rtsp://…) is rejected rather than wrapped in https.
            guard !value.contains("://") else { return nil }
            value = "https://" + value
        }
        while value.hasSuffix("/") { value.removeLast() }
        guard let url = URL(string: value), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host?.isEmpty == false,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return nil }
        return url
    }
}
