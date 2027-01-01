import Foundation

public protocol FeatureDataTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionFeatureDataTransport: FeatureDataTransport {
    public init() {}
    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw FeatureDataError.invalidResponse }
        return (data, http)
    }
}

public enum FeatureDataError: Error, Equatable, Sendable {
    case invalidInput
    case invalidResponse
    case httpStatus(Int)
    case payloadTooLarge
    case malformedFeed
}

public struct RadioBrowserStation: Codable, Equatable, Identifiable, Sendable {
    public let stationUUID: String
    public let name: String
    public let streamURL: URL?
    public let homepageURL: URL?
    public let faviconURL: URL?
    public let countryCode: String?
    public let language: String?
    public let tags: String?
    public let codec: String?
    public let bitrate: Int?
    public var id: String { stationUUID }

    enum CodingKeys: String, CodingKey {
        case stationUUID = "stationuuid", name, streamURL = "url_resolved"
        case homepageURL = "homepage", faviconURL = "favicon", countryCode = "countrycode"
        case language, tags, codec, bitrate
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        stationUUID = try values.decode(String.self, forKey: .stationUUID)
        name = try values.decode(String.self, forKey: .name)
        streamURL = Self.url(values, key: .streamURL)
        homepageURL = Self.url(values, key: .homepageURL)
        faviconURL = Self.url(values, key: .faviconURL)
        countryCode = try values.decodeIfPresent(String.self, forKey: .countryCode)
        language = try values.decodeIfPresent(String.self, forKey: .language)
        tags = try values.decodeIfPresent(String.self, forKey: .tags)
        codec = try values.decodeIfPresent(String.self, forKey: .codec)
        bitrate = try values.decodeIfPresent(Int.self, forKey: .bitrate)
    }

    private static func url(_ values: KeyedDecodingContainer<CodingKeys>, key: CodingKeys) -> URL? {
        guard let value = try? values.decode(String.self, forKey: key),
              !value.isEmpty, let url = URL(string: value),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil,
              url.user == nil, url.password == nil else { return nil }
        return url
    }
}

/// Read-only search against Radio Browser's documented `/json/stations/search` API.
public struct RadioBrowserClient: Sendable {
    public static let defaultBaseURL = URL(string: "https://de1.api.radio-browser.info")!
    private let baseURL: URL
    private let transport: any FeatureDataTransport
    private let userAgent: String

    public init(baseURL: URL = defaultBaseURL, transport: any FeatureDataTransport,
                userAgent: String = "HayReel/1.0 (radio directory)") throws {
        guard baseURL.scheme == "https", baseURL.host != nil,
              baseURL.user == nil, baseURL.password == nil,
              !userAgent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              userAgent.count <= 160,
              userAgent.utf8.allSatisfy({ (32...126).contains($0) }) else { throw FeatureDataError.invalidInput }
        self.baseURL = baseURL
        self.transport = transport
        self.userAgent = userAgent
    }

    public func search(name: String, countryCode: String? = nil, limit: Int = 30) async throws -> [RadioBrowserStation] {
        let query = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, query.count <= 200, (1...100).contains(limit) else {
            throw FeatureDataError.invalidInput
        }
        if let countryCode,
           (countryCode.count != 2 || countryCode.contains(where: { !$0.isASCII || !$0.isLetter })) {
            throw FeatureDataError.invalidInput
        }
        guard var components = URLComponents(url: baseURL.appendingPathComponent("json/stations/search"),
                                             resolvingAgainstBaseURL: false) else {
            throw FeatureDataError.invalidInput
        }
        var items = [URLQueryItem(name: "name", value: query), URLQueryItem(name: "limit", value: String(limit))]
        if let countryCode { items.append(URLQueryItem(name: "countrycode", value: countryCode.lowercased())) }
        items.append(URLQueryItem(name: "hidebroken", value: "true"))
        components.queryItems = items
        guard let url = components.url else { throw FeatureDataError.invalidInput }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await transport.data(for: request)
        guard (200..<300).contains(response.statusCode) else { throw FeatureDataError.httpStatus(response.statusCode) }
        guard data.count <= 2 * 1024 * 1024 else { throw FeatureDataError.payloadTooLarge }
        do { return Array(try JSONDecoder().decode([RadioBrowserStation].self, from: data).prefix(limit)) }
        catch { throw FeatureDataError.malformedFeed }
    }
}
