import Foundation

// Provenance (HayReel Live TV migration, Workstream B)
// The catalog limits, tolerant Xtream decoding, Xtream URL construction/output-format choice and the
// M3U duplicate-identity rules in this file and in IPTVService.swift were adapted by hand from the
// Kyro-original Live TV sources in the read-only donor jmargocubs/Kyro @ ae62d49f
// (iosApp/iosApp/LiveTV/LiveTVModels.swift: LiveTVCatalogLimits, XtreamURLBuilder,
// XtreamResponseParser, LiveTVM3UParser). No Silo-derived (AGPL) UI or code is included, and nothing
// here owns a separate engine, session or channel catalog: IPTVService/IPTVChannel remain the only
// Live TV surface and playback still goes through PlaybackCoordinator.startLive.

enum IPTVRequestPolicy {
    static let timeoutInterval: TimeInterval = 30
    /// Idle timeout for an XMLTV guide request. A panel builds `xmltv.php` on demand and can take
    /// well over 30 seconds to send the first byte for a large account, so the 30 s default turned
    /// a slow-but-working guide into "request timed out". Still finite.
    static let guideTimeoutInterval: TimeInterval = 120

    static func request(for url: URL, timeout: TimeInterval = timeoutInterval, accept: String? = nil) -> URLRequest {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        if let accept { request.setValue(accept, forHTTPHeaderField: "Accept") }
        return request
    }

    static func guideRequest(for url: URL) -> URLRequest {
        request(for: url, timeout: guideTimeoutInterval,
                accept: "application/xml, text/xml, application/gzip, application/x-gzip, */*")
    }
}

/// Live TV capacity shared by import, caching and the add-provider UI.
enum IPTVCatalogLimits {
    /// Target catalog size carried over from the donor (raised from 20,000). Host tests exercise the
    /// parser, importer and search at this size; it has not been validated on a physical iPhone.
    static let maximumChannels = 40_000
    /// M3U and Xtream stream-list downloads. A 40,000-record Xtream list is roughly 16-20 MB.
    static let maximumPlaylistBytes = 40 * 1024 * 1024
    static let maximumCategoryBytes = 5 * 1024 * 1024
    static let maximumAccountBytes = 1024 * 1024
    // Build 3: VOD lists and XMLTV guides are streamed from disk and reduced while scanning, so
    // their download caps are disk/network bounds, not memory bounds. These are separate from the
    // 40,000 live-channel target above.
    /// Xtream `get_vod_streams` / `get_series` downloads (stream-scanned, never decoded whole).
    static let maximumCatalogListBytes = 512 * 1024 * 1024
    /// Slim VOD entries kept in the on-disk index per kind (movies, series).
    static let maximumVODEntries = 400_000
    /// XMLTV download cap. A 26k-channel guide is far larger than the old 50 MiB cap.
    static let maximumGuideDownloadBytes = 768 * 1024 * 1024
    /// A gzipped guide is held to this size after expansion (it compresses roughly 10:1), so a small
    /// download cannot fill the disk.
    static let maximumGuideExpandedBytes: Int64 = 3 * 1024 * 1024 * 1024
    /// Programmes kept: only the window below, only for imported channels.
    static let maximumPrograms = 300_000
    static let maximumProgramsPerChannel = 64
    static let guideWindowPast: TimeInterval = 6 * 3600
    static let guideWindowFuture: TimeInterval = 36 * 3600
    /// When the programme budget fills (a 26,000-channel guide holds over a million programmes in this
    /// window), the window narrows through these steps rather than the parse stopping in file order,
    /// so every matched channel keeps what is on now and next. The last step is about what the grid shows.
    static let guideShrinkSteps: [(past: TimeInterval, future: TimeInterval)] = [
        (3 * 3600, 24 * 3600), (2 * 3600, 14 * 3600), (3_600, 8 * 3600), (3_600, 4 * 3600),
    ]
    static let maximumSynopsisCharacters = 280
}

enum IPTVProviderKind: String, Codable, CaseIterable, Identifiable {
    case m3uURL = "M3U URL"
    case m3uFile = "Local M3U"
    case xtream = "Xtream Codes"
    var id: String { rawValue }
}

struct IPTVProvider: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    let kind: IPTVProviderKind
    var lastRefresh: Date?
    var channelCount: Int
    /// True when the last import stopped at `IPTVCatalogLimits.maximumChannels` with entries left over.
    /// Optional so providers saved by earlier builds still decode.
    var catalogTruncated: Bool? = nil
}

struct IPTVProviderSecret: Codable, Equatable {
    var playlistURL: String?
    var serverURL: String?
    var username: String?
    var password: String?
    var epgURL: String?
}

struct IPTVChannel: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let providerID: UUID
    let guideID: String?
    let name: String
    let streamURL: URL?
    let logoURL: URL?
    let category: String
    let number: String?
}

struct IPTVCategory: Identifiable, Hashable {
    let id: String
    let name: String
    let channelCount: Int
}

enum IPTVStageState: String, Codable, Equatable {
    case waiting
    case loading
    case ready
    case failed
    case unavailable
}

struct IPTVImportProgress: Equatable {
    let providerID: UUID
    let providerName: String
    var channels: IPTVStageState = .loading
    var channelCount: Int?
    var channelsMessage: String?
    var movies: IPTVStageState = .waiting
    var movieCount: Int?
    var moviesMessage: String?
    var series: IPTVStageState = .waiting
    var seriesCount: Int?
    var seriesMessage: String?
    var guide: IPTVStageState = .waiting
    var guideCount: Int?
    var guideMessage: String?

    var canExplore: Bool { channels == .ready && (channelCount ?? 0) > 0 }
}

struct IPTVImportMetrics: Equatable {
    var authenticationLatency: TimeInterval? = nil
    var networkLatency: TimeInterval? = nil
    var decodingLatency: TimeInterval? = nil
    var normalizationLatency: TimeInterval? = nil
    var persistenceLatency: TimeInterval? = nil
    var firstChannelsLatency: TimeInterval? = nil
    var totalLatency: TimeInterval? = nil
}

struct IPTVChannelSearchDocument: Sendable {
    let channel: IPTVChannel
    let normalizedName: String
    let nameWords: Set<String>
    let normalizedCategory: String
    let ordinal: Int
}

struct IPTVChannelSearchResult: Identifiable, Sendable {
    let channel: IPTVChannel
    let categoryMatch: Bool
    var id: String { channel.id }
}

struct IPTVSearchGenerationGate {
    private(set) var current = 0

    @discardableResult mutating func advance() -> Int {
        current &+= 1
        return current
    }

    func accepts(_ generation: Int) -> Bool { generation == current }
}

enum IPTVChannelSearchEngine {
    static func build(channels: [IPTVChannel]) -> [IPTVChannelSearchDocument] {
        var documents: [IPTVChannelSearchDocument] = []
        documents.reserveCapacity(channels.count)
        for (ordinal, channel) in channels.enumerated() {
            if ordinal.isMultiple(of: 256), Task.isCancelled { return [] }
            let name = normalized(channel.name)
            documents.append(IPTVChannelSearchDocument(
                channel: channel,
                normalizedName: name,
                nameWords: Set(words(channel.name)),
                normalizedCategory: normalized(channel.category),
                ordinal: ordinal
            ))
        }
        return documents
    }

    static func search(_ documents: [IPTVChannelSearchDocument], query: String,
                       limit: Int) -> [IPTVChannelSearchResult] {
        let value = normalized(query)
        guard !value.isEmpty, limit > 0 else { return [] }
        var buckets = Array(repeating: [IPTVChannelSearchResult](), count: 5)
        for (offset, document) in documents.enumerated() {
            if offset.isMultiple(of: 256), Task.isCancelled { return [] }
            let rank: Int
            let categoryMatch: Bool
            if document.normalizedName == value { rank = 0; categoryMatch = false }
            else if document.normalizedName.hasPrefix(value) { rank = 1; categoryMatch = false }
            else if document.nameWords.contains(value) { rank = 2; categoryMatch = false }
            else if document.normalizedName.contains(value) { rank = 3; categoryMatch = false }
            else if document.normalizedCategory.contains(value) { rank = 4; categoryMatch = true }
            else { continue }
            // A result page can consume at most `limit` entries from any rank.
            // Bounding each bucket prevents broad queries such as "US" from
            // allocating a result for most of a 20,000-channel catalog.
            if buckets[rank].count < limit {
                buckets[rank].append(IPTVChannelSearchResult(channel: document.channel,
                                                             categoryMatch: categoryMatch))
            }
        }
        var results: [IPTVChannelSearchResult] = []
        results.reserveCapacity(limit)
        for bucket in buckets {
            results.append(contentsOf: bucket.prefix(limit - results.count))
            if results.count == limit { break }
        }
        return results
    }

    private static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func words(_ value: String) -> [String] {
        normalized(value).split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}

struct IPTVProviderRemovalState {
    private(set) var provider: IPTVProvider?

    mutating func request(_ provider: IPTVProvider) {
        self.provider = provider
    }

    mutating func cancel() {
        provider = nil
    }

    mutating func confirm() -> UUID? {
        defer { provider = nil }
        return provider?.id
    }
}

struct EPGProgram: Identifiable, Codable, Hashable {
    let id: String
    let channelID: String
    let title: String
    let startDate: Date
    let endDate: Date
    let synopsis: String?

    func isCurrent(at date: Date = .now) -> Bool {
        startDate <= date && date < endDate
    }
}

struct M3UPlaylist: Hashable {
    var channels: [IPTVChannel]
    var epgURL: URL?
    /// True when parsing stopped at the channel limit while more entries remained.
    var hitChannelLimit = false

    var categories: [IPTVCategory] {
        Dictionary(grouping: channels, by: \.category)
            .map { IPTVCategory(id: $0.key, name: $0.key, channelCount: $0.value.count) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

enum IPTVError: LocalizedError {
    fileprivate static func megabytes(_ bytes: Int64) -> Int { Int((bytes + 1_048_575) / 1_048_576) }

    case invalidSource
    case sourceTooLarge
    /// A download passed its cap. Carries only the stage label and byte counts, never a URL.
    case sourceExceedsLimit(what: String, limitBytes: Int64, observedBytes: Int64?)
    case noChannels
    case requestFailed(Int)
    case invalidCredentials
    case authenticationFailed
    case accountExpired
    case unsupportedResponse

    var errorDescription: String? {
        switch self {
        case .invalidSource: "The IPTV source could not be read."
        case .sourceTooLarge: "The IPTV source exceeds HayReel's safe import limit."
        case .sourceExceedsLimit(let what, let limit, let observed):
            if let observed {
                "The \(what) is \(Self.megabytes(observed)) MB, over HayReel's \(Self.megabytes(limit)) MB download limit for it."
            } else {
                "The \(what) is over HayReel's \(Self.megabytes(limit)) MB download limit for it."
            }
        case .noChannels: "No playable channels were found."
        case .requestFailed(let status): "The IPTV provider returned HTTP \(status)."
        case .invalidCredentials: "The IPTV provider rejected these credentials."
        case .authenticationFailed: "The IPTV provider rejected these account credentials. Check them and try again."
        case .accountExpired: "This IPTV account is inactive or expired."
        case .unsupportedResponse: "The IPTV provider returned a response HayReel could not read."
        }
    }
}

// MARK: - Xtream Codes (tolerant decoding and URL construction)

struct IPTVXtreamStream: Sendable, Equatable {
    let streamID: Int
    let number: Int?
    let name: String
    let icon: String?
    let epgChannelID: String?
    let categoryID: String?
}

/// Xtream panels are inconsistent about JSON types (`stream_id` or `category_id` arrive as numbers
/// or strings, `name` or `stream_icon` as null), so every field decodes leniently and one malformed
/// record is skipped instead of failing the whole 40,000-record catalog.
enum IPTVXtream {
    static func normalizedServer(_ value: String) -> URL? {
        var text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "https://" + text }
        guard var components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = components.host, !host.isEmpty else { return nil }
        let path = components.percentEncodedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        components.percentEncodedPath = path.isEmpty ? "" : "/" + path
        components.user = nil
        components.password = nil
        components.query = nil
        components.fragment = nil
        return components.url
    }

    static func apiURL(server: String, username: String, password: String,
                       action: String? = nil, file: String = "player_api.php") -> URL? {
        guard let base = normalizedServer(server),
              var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        let basePath = components.percentEncodedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        components.percentEncodedPath = "/" + [basePath, file].filter { !$0.isEmpty }.joined(separator: "/")
        var query = [URLQueryItem(name: "username", value: username),
                     URLQueryItem(name: "password", value: password)]
        if let action { query.append(URLQueryItem(name: "action", value: action)) }
        components.queryItems = query
        return components.url
    }

    /// Raw MPEG-TS is Xtream's native live output. HLS is used only when the account advertises it
    /// and does not advertise TS. With nothing advertised, panels still serve live TS.
    static func streamURL(server: String, username: String, password: String, streamID: Int,
                          allowedOutputFormats: [String] = []) -> URL? {
        guard let base = normalizedServer(server),
              var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        let advertised = Set(allowedOutputFormats.map { $0.trimmingCharacters(in: .whitespaces).lowercased() })
        let ext = advertised.contains("ts") || !advertised.contains("m3u8") ? "ts" : "m3u8"
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        let user = username.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        let pass = password.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        let basePath = components.percentEncodedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let segments = [basePath, "live", user, pass, "\(streamID).\(ext)"].filter { !$0.isEmpty }
        components.percentEncodedPath = "/" + segments.joined(separator: "/")
        components.query = nil
        components.fragment = nil
        return components.url
    }

    /// Validates the account when the panel answers in the standard shape. A response that does not
    /// look like an account reply is not treated as a failure here; the stream list decides that.
    /// Returns the advertised output formats.
    @discardableResult
    static func account(from data: Data, now: Date = .now) throws -> [String] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let info = root["user_info"] as? [String: Any] else { return [] }
        if let auth = lossyInt(info["auth"]), auth == 0 { throw IPTVError.authenticationFailed }
        if let status = lossyString(info["status"])?.lowercased(), !status.isEmpty, status != "active" {
            throw IPTVError.accountExpired
        }
        if let raw = lossyString(info["exp_date"]), let stamp = TimeInterval(raw), stamp > 0,
           Date(timeIntervalSince1970: stamp) <= now { throw IPTVError.accountExpired }
        return (info["allowed_output_formats"] as? [Any])?.compactMap(lossyString) ?? []
    }

    static func categories(from data: Data) throws -> [String: String] {
        guard let items = try? JSONDecoder().decode([Failable<RawCategory>].self, from: data) else {
            throw IPTVError.unsupportedResponse
        }
        var names: [String: String] = [:]
        for case let item? in items.map(\.value) {
            guard let id = item.id, let name = item.name, names[id] == nil else { continue }
            names[id] = name
        }
        return names
    }

    static func streams(from data: Data) throws -> [IPTVXtreamStream] {
        guard let items = try? JSONDecoder().decode([Failable<RawStream>].self, from: data) else {
            throw IPTVError.unsupportedResponse
        }
        return items.compactMap { item in
            guard let raw = item.value, let id = raw.streamID, id > 0,
                  let name = raw.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
            return IPTVXtreamStream(streamID: id, number: raw.num, name: name, icon: raw.icon,
                                    epgChannelID: raw.epgChannelID, categoryID: raw.categoryID)
        }
    }

    /// Channel identity stays `<providerID>:<streamID>` so favorites and recents saved by earlier
    /// builds keep resolving. Duplicate stream IDs are dropped; `hitLimit` is true only when a further
    /// valid record remained past `limit`.
    static func channels(from streams: [IPTVXtreamStream], categories: [String: String],
                         providerID: UUID, server: String, username: String, password: String,
                         allowedOutputFormats: [String], limit: Int) -> (channels: [IPTVChannel], hitLimit: Bool) {
        var result: [IPTVChannel] = []
        result.reserveCapacity(min(streams.count, limit))
        var seen = Set<Int>()
        for stream in streams {
            guard seen.insert(stream.streamID).inserted else { continue }
            if result.count >= limit { return (result, true) }
            guard let url = streamURL(server: server, username: username, password: password,
                                      streamID: stream.streamID, allowedOutputFormats: allowedOutputFormats) else { continue }
            result.append(IPTVChannel(
                id: "\(providerID.uuidString):\(stream.streamID)", providerID: providerID,
                guideID: stream.epgChannelID, name: stream.name, streamURL: url,
                logoURL: stream.icon.flatMap(webURL), category: stream.categoryID.flatMap { categories[$0] } ?? "Other",
                number: stream.number.map(String.init)))
        }
        return (result, false)
    }

    /// Programmes from a `get_short_epg` response. Panels return `epg_listings` (some forks `epg_list`),
    /// base64-encode titles and descriptions, and send Unix timestamps as strings or numbers. Only the
    /// timestamps are used: the `start`/`end` strings are in the panel's undisclosed local zone.
    /// Adapted from the Kyro-original donor `XtreamEPG.programs` (jmargocubs/Kyro @ ae62d49f).
    static func shortEPG(from data: Data, channelID: String, limit: Int = 32) -> [EPGProgram] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let entries = (root["epg_listings"] ?? root["epg_list"]) as? [[String: Any]] else { return [] }
        func seconds(_ value: Any?) -> TimeInterval? {
            let number: TimeInterval?
            switch value {
            case let n as NSNumber: number = n.doubleValue
            case let s as String: number = TimeInterval(s.trimmingCharacters(in: .whitespaces))
            default: number = nil
            }
            guard let number, number.isFinite, number > 0 else { return nil }
            return number
        }
        func text(_ value: Any?, limit: Int) -> String? {
            guard let raw = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
            let decoded = Data(base64Encoded: raw).flatMap { String(data: $0, encoding: .utf8) }?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let clean = decoded.flatMap { value in
                value.isEmpty || value.unicodeScalars.contains(where: { $0.properties.generalCategory == .control && !"\n\r\t".unicodeScalars.contains($0) })
                    ? nil : value
            }
            return String((clean ?? raw).prefix(limit))
        }
        var result: [EPGProgram] = []
        for entry in entries.prefix(limit) {
            guard let title = text(entry["title"], limit: 160),
                  let start = seconds(entry["start_timestamp"]),
                  let end = seconds(entry["stop_timestamp"] ?? entry["end_timestamp"]), start < end else { continue }
            result.append(EPGProgram(id: "\(channelID):short:\(Int(start))", channelID: channelID, title: title,
                                     startDate: Date(timeIntervalSince1970: start), endDate: Date(timeIntervalSince1970: end),
                                     synopsis: text(entry["description"], limit: IPTVCatalogLimits.maximumSynopsisCharacters)))
        }
        return result
    }

    static func webURL(_ value: String) -> URL? {
        guard let components = URLComponents(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(components.scheme?.lowercased() ?? ""),
              components.host != nil else { return nil }
        return components.url
    }

    // MARK: Lenient decoding

    private struct Failable<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }

    private struct RawCategory: Decodable {
        let id: String?
        let name: String?
        enum Keys: String, CodingKey { case id = "category_id", name = "category_name" }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            id = Self.string(c, .id)
            name = Self.string(c, .name)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyValue
        }
        private static func string(_ c: KeyedDecodingContainer<Keys>, _ key: Keys) -> String? {
            if let value = try? c.decode(String.self, forKey: key) { return value }
            if let value = try? c.decode(Int.self, forKey: key) { return String(value) }
            return nil
        }
    }

    private struct RawStream: Decodable {
        let num: Int?
        let name: String?
        let streamID: Int?
        let icon: String?
        let epgChannelID: String?
        let categoryID: String?
        enum Keys: String, CodingKey {
            case num, name
            case streamID = "stream_id", icon = "stream_icon"
            case epgChannelID = "epg_channel_id", categoryID = "category_id"
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            num = Self.int(c, .num)
            name = Self.string(c, .name)
            streamID = Self.int(c, .streamID)
            icon = Self.string(c, .icon)
            epgChannelID = Self.string(c, .epgChannelID)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyValue
            categoryID = Self.string(c, .categoryID)
        }
        private static func string(_ c: KeyedDecodingContainer<Keys>, _ key: Keys) -> String? {
            if let value = try? c.decode(String.self, forKey: key) { return value }
            if let value = try? c.decode(Int.self, forKey: key) { return String(value) }
            return nil
        }
        private static func int(_ c: KeyedDecodingContainer<Keys>, _ key: Keys) -> Int? {
            if let value = try? c.decode(Int.self, forKey: key) { return value }
            if let value = try? c.decode(String.self, forKey: key) { return Int(value.trimmingCharacters(in: .whitespaces)) }
            if let value = try? c.decode(Double.self, forKey: key), value.isFinite { return Int(value) }
            return nil
        }
    }

    private static func lossyInt(_ value: Any?) -> Int? {
        switch value {
        case let number as NSNumber: return number.intValue
        case let text as String: return Int(text.trimmingCharacters(in: .whitespaces))
        default: return nil
        }
    }

    private static func lossyString(_ value: Any?) -> String? {
        switch value {
        case let text as String: return text.trimmingCharacters(in: .whitespacesAndNewlines)
        case let number as NSNumber: return number.stringValue
        default: return nil
        }
    }
}

private extension String {
    var nonEmptyValue: String? { isEmpty ? nil : self }
}
