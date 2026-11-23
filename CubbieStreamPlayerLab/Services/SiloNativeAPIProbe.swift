import Foundation

/// A deliberately small native-Silo discriminator. Kyro X's Silo adapter currently implements
/// the Jellyfin-compatible media protocol, not Silo's separate `/api/v2` contract. This probe
/// recognizes the native listener so connection setup can direct the user to the compatible
/// listener instead of presenting a native-API 404 as bad credentials.
enum SiloNativeAPIProbe {
    struct Server: Equatable {
        let version: String?
    }

    static let compatibilityMessage =
        "This is Silo's native API address. Kyro X currently connects through Silo's Jellyfin-compatible listener; use that listener's URL (port 8096 by default)."

    static func detect(serverURL: URL, session: URLSession = .shared) async -> Server? {
        guard let endpoint = endpointURL(serverURL) else { return nil }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "GET"
        request.timeoutInterval = 8
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let finalURL = http.url,
              sameOrigin(finalURL, serverURL),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let apiMajor = object["api_major"] as? Int,
              apiMajor == 2,
              let version = object["server_version"] as? String,
              let digest = object["contract_digest"] as? String, !digest.isEmpty,
              let links = object["links"] as? [String: Any],
              links["openapi"] is String, links["capabilities"] is String else { return nil }
        return Server(version: version)
    }

    static func endpointURL(_ serverURL: URL) -> URL? {
        var components = URLComponents(url: serverURL, resolvingAgainstBaseURL: false)
        let prefix = serverURL.path.hasSuffix("/") ? String(serverURL.path.dropLast()) : serverURL.path
        components?.path = prefix + "/api/v2/system/info"
        components?.query = nil
        components?.fragment = nil
        return components?.url
    }

    private static func sameOrigin(_ lhs: URL, _ rhs: URL) -> Bool {
        func origin(_ url: URL) -> (String, String, Int)? {
            guard let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased() else { return nil }
            return (scheme, host, url.port ?? (scheme == "https" ? 443 : 80))
        }
        guard let left = origin(lhs), let right = origin(rhs) else { return false }
        return left.0 == right.0 && left.1 == right.1 && left.2 == right.2
    }
}

enum SiloEndpointError: LocalizedError {
    case nativeAPIRequiresCompatibleListener

    var errorDescription: String? {
        switch self {
        case .nativeAPIRequiresCompatibleListener: SiloNativeAPIProbe.compatibilityMessage
        }
    }
}
