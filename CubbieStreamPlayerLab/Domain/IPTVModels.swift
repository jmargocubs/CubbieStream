import Foundation

enum IPTVRequestPolicy {
    static let timeoutInterval: TimeInterval = 30

    static func request(for url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeoutInterval
        return request
    }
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

    var categories: [IPTVCategory] {
        Dictionary(grouping: channels, by: \.category)
            .map { IPTVCategory(id: $0.key, name: $0.key, channelCount: $0.value.count) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

enum IPTVError: LocalizedError {
    case invalidSource
    case sourceTooLarge
    case noChannels
    case requestFailed(Int)
    case invalidCredentials

    var errorDescription: String? {
        switch self {
        case .invalidSource: "The IPTV source could not be read."
        case .sourceTooLarge: "The IPTV source exceeds Kyro X's safe import limit."
        case .noChannels: "No playable channels were found."
        case .requestFailed(let status): "The IPTV provider returned HTTP \(status)."
        case .invalidCredentials: "The IPTV provider rejected these credentials."
        }
    }
}
