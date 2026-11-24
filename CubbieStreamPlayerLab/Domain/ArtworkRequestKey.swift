import Foundation
import CryptoKit

/// A decoded derivative belongs to one authenticated library session and one
/// display size. The item ID is intentionally separate from the artwork URL:
/// two cards may share one image without sharing their view state.
struct ArtworkRequestKey: Hashable, Sendable {
    let scope: String
    let url: URL
    let pixelWidth: Int
    let asset: String

    init(scope: String, url: URL, pixelWidth: Int, serverArtwork: Bool = false) {
        self.scope = scope
        self.url = url
        self.pixelWidth = pixelWidth
        var identity = scope.hasPrefix("silo-native:") ? Self.revisionedSiloIdentity(url) ?? url.absoluteString : url.absoluteString
        // Only canonicalize known server image routes. Arbitrary signed URLs may
        // use any query parameter to select a different image.
        if serverArtwork, url.path.range(of: "/Items/[^/]+/Images/[^/]+(?:/[0-9]+)?$", options: .regularExpression) != nil,
           var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            components.queryItems = components.queryItems?.filter {
                !["api_key", "apikey", "access_token", "token", "x-emby-token", "x-silo-token"].contains($0.name.lowercased())
            }.sorted { ($0.name, $0.value ?? "") < ($1.name, $1.value ?? "") }
            if components.queryItems?.isEmpty == true { components.queryItems = nil }
            components.user = nil
            components.password = nil
            components.fragment = nil
            identity = components.string ?? identity
        }
        asset = Self.cachedSiloAsset(url) ?? Self.digest(identity)
    }

    /// A cache locator, not a request URL. Never serialize Silo's expiring artwork URLs.
    static func siloCacheLocator(_ url: URL?) -> URL? {
        guard let url, ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { return nil }
        let identity = revisionedSiloIdentity(url) ?? url.absoluteString
        return URL(string: "kyro-artwork://silo/\(digest(identity))")
    }

    static func cachedSiloAsset(_ url: URL) -> String? {
        guard url.scheme == "kyro-artwork", url.host == "silo", url.pathComponents.count == 2,
              let asset = url.pathComponents.last, asset.count == 64,
              asset.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        return asset
    }

    static func digest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func accountScope(provider: String, server: URL, userID: String) -> String {
        let endpoint = server.absoluteString
        return digest("\(provider.utf8.count):\(provider)\(endpoint.utf8.count):\(endpoint)\(userID)")
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.scope == rhs.scope && lhs.asset == rhs.asset && lhs.pixelWidth == rhs.pixelWidth
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(scope)
        hasher.combine(asset)
        hasher.combine(pixelWidth)
    }

    var sourceID: String { Self.digest("\(scope.utf8.count):\(scope)\(asset)") }

    // Build 111 ArtworkCacheKey.swift (Silo, AGPL-3.0-or-later), adapted to a
    // profile-scoped hash. Never strip authorization from mutable artwork.
    private static func revisionedSiloIdentity(_ url: URL) -> String? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let name = url.pathComponents.last else { return nil }
        let fields = name.split(separator: ".", omittingEmptySubsequences: false)
        guard fields.count >= 3, !fields[fields.count - 2].isEmpty else { return nil }
        let kind = url.deletingLastPathComponent().lastPathComponent
        let variant = fields[0]
        guard url.path.contains("/api/v2/artwork/") ||
            (["poster", "backdrop", "still", "logo", "profile", "banner", "thumb", "clearart", "disc"].contains(kind)
             && (variant == "original" || (variant.hasPrefix("w") && !variant.dropFirst().isEmpty
                    && variant.dropFirst().allSatisfy { $0.isASCII && $0.isNumber }))) else { return nil }
        let kept = (parts.percentEncodedQueryItems ?? []).filter {
            let name = $0.name.lowercased()
            return !["exp", "sig", "verify"].contains(name) && !name.hasPrefix("x-amz-")
        }.sorted { ($0.name, $0.value ?? "") < ($1.name, $1.value ?? "") }
        parts.percentEncodedQueryItems = kept.isEmpty ? nil : kept
        parts.fragment = nil
        return parts.string
    }

    static func serverURL(_ url: URL, provider: String, pixelWidth: Int) -> URL {
        guard provider == "jellyfin", pixelWidth > 0,
              url.path.range(of: "/Items/[^/]+/Images/[^/]+(?:/[0-9]+)?$", options: .regularExpression) != nil,
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        var query = (parts.queryItems ?? []).filter { !["fillwidth", "maxwidth", "quality"].contains($0.name.lowercased()) }
        let bucket = [256, 480, 720, 1080, 1600].first { $0 >= pixelWidth } ?? 1600
        query.append(URLQueryItem(name: "maxWidth", value: String(bucket)))
        query.append(URLQueryItem(name: "quality", value: "85"))
        parts.queryItems = query
        return parts.url ?? url
    }
}
