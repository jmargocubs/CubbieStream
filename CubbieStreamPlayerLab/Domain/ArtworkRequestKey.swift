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
        var identity = url.absoluteString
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
        asset = Self.digest(identity)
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
