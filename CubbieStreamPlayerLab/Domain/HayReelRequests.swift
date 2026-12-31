import Foundation

/// Media request models for HayReel. Provider-neutral queue that talks to an Overseerr /
/// Jellyseerr-compatible request service when connected, and keeps a local draft queue otherwise.

enum HayReelRequestMediaKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case movie
    case series

    var id: String { rawValue }

    var title: String {
        switch self {
        case .movie: "Movie"
        case .series: "Series"
        }
    }

    var systemImage: String {
        switch self {
        case .movie: "film"
        case .series: "tv"
        }
    }
}

enum HayReelRequestStatus: String, Codable, Sendable, CaseIterable, Identifiable {
    case draft
    case pending
    case approved
    case processing
    case available
    case declined
    case failed
    case cancelled

    var id: String { rawValue }

    var title: String {
        switch self {
        case .draft: "Draft"
        case .pending: "Pending"
        case .approved: "Approved"
        case .processing: "Processing"
        case .available: "Available"
        case .declined: "Declined"
        case .failed: "Failed"
        case .cancelled: "Cancelled"
        }
    }

    var isOpen: Bool {
        switch self {
        case .draft, .pending, .approved, .processing: true
        case .available, .declined, .failed, .cancelled: false
        }
    }

    var canCancel: Bool {
        switch self {
        case .draft, .pending, .approved, .processing, .failed: true
        case .available, .declined, .cancelled: false
        }
    }
}

enum HayReelRequestServiceKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case overseerr
    case jellyseerr

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overseerr: "Overseerr"
        case .jellyseerr: "Jellyseerr"
        }
    }
}

struct HayReelRequestEndpoint: Codable, Equatable, Sendable {
    var baseURL: URL
    var kind: HayReelRequestServiceKind
    var displayName: String

    var hostLine: String {
        baseURL.host ?? baseURL.absoluteString
    }
}

struct HayReelRequestSearchHit: Codable, Equatable, Sendable, Identifiable, Hashable {
    var tmdbID: Int
    var title: String
    var year: Int?
    var kind: HayReelRequestMediaKind
    var overview: String?
    var posterPath: String?

    var id: String { "\(kind.rawValue)-\(tmdbID)" }

    var detailLine: String {
        if let year { return "\(title) · \(year)" }
        return title
    }
}

struct HayReelRequestRecord: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var tmdbID: Int
    var title: String
    var year: Int?
    var kind: HayReelRequestMediaKind
    var status: HayReelRequestStatus
    var seasons: [Int]
    var mediaID: String?
    var providerScope: String?
    var overview: String?
    var posterPath: String?
    var remoteID: Int?
    var failureMessage: String?
    var createdAt: Date
    var updatedAt: Date

    var detailLine: String {
        if let year { return "\(title) · \(year)" }
        return title
    }

    var seasonsLine: String? {
        guard kind == .series else { return nil }
        if seasons.isEmpty { return "All seasons" }
        if seasons.count == 1 { return "Season \(seasons[0])" }
        let sorted = seasons.sorted()
        return "Seasons \(sorted.map(String.init).joined(separator: ", "))"
    }

    var statusLine: String {
        if status == .failed, let failureMessage, !failureMessage.isEmpty {
            return failureMessage
        }
        if let seasonsLine { return "\(status.title) · \(seasonsLine)" }
        return status.title
    }
}

enum HayReelRequestPresentation {
    static let apiKeyAccount = "hayreel.requests.apiKey"
    static let endpointDefaultsKey = "hayreel.requests.endpoint"
    static let manifestName = "requests-manifest.json"

    static func canRequest(kind: MediaKind) -> Bool {
        kind == .movie || kind == .series
    }

    static func mediaKind(for kind: MediaKind) -> HayReelRequestMediaKind? {
        switch kind {
        case .movie: .movie
        case .series: .series
        default: nil
        }
    }

    static func normalizeBaseURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let withScheme: String
        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
            withScheme = trimmed
        } else {
            withScheme = "https://\(trimmed)"
        }
        guard var components = URLComponents(string: withScheme),
              let host = components.host, !host.isEmpty else { return nil }
        components.path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if components.path.isEmpty {
            components.path = ""
        }
        components.query = nil
        components.fragment = nil
        return components.url
    }

    static func makeRecord(
        from hit: HayReelRequestSearchHit,
        seasons: [Int] = [],
        status: HayReelRequestStatus = .draft,
        now: Date = .now
    ) -> HayReelRequestRecord {
        HayReelRequestRecord(
            id: "local-\(hit.kind.rawValue)-\(hit.tmdbID)",
            tmdbID: hit.tmdbID,
            title: hit.title,
            year: hit.year,
            kind: hit.kind,
            status: status,
            seasons: seasons,
            mediaID: nil,
            providerScope: nil,
            overview: hit.overview,
            posterPath: hit.posterPath,
            remoteID: nil,
            failureMessage: nil,
            createdAt: now,
            updatedAt: now
        )
    }

    static func makeRecord(
        from item: MediaItem,
        providerScope: String?,
        status: HayReelRequestStatus = .draft,
        now: Date = .now
    ) -> HayReelRequestRecord? {
        guard let mediaKind = mediaKind(for: item.kind), let tmdbID = item.tmdbID, tmdbID > 0 else {
            return nil
        }
        return HayReelRequestRecord(
            id: "local-\(mediaKind.rawValue)-\(tmdbID)",
            tmdbID: tmdbID,
            title: item.title,
            year: item.year,
            kind: mediaKind,
            status: status,
            seasons: [],
            mediaID: item.id,
            providerScope: providerScope,
            overview: item.overview,
            posterPath: nil,
            remoteID: nil,
            failureMessage: nil,
            createdAt: now,
            updatedAt: now
        )
    }

    static func mapRemoteStatus(requestStatus: Int?, mediaStatus: Int?) -> HayReelRequestStatus {
        // Overseerr/Jellyseerr request status: 1 pending, 2 approved, 3 declined
        // Media status: 1 unknown, 2 pending, 3 processing, 4 partial, 5 available
        if requestStatus == 3 { return .declined }
        if mediaStatus == 5 { return .available }
        if mediaStatus == 3 || mediaStatus == 4 { return .processing }
        if requestStatus == 2 { return .approved }
        if requestStatus == 1 { return .pending }
        return .pending
    }

    static func settingsLabel(connected: Bool, openCount: Int) -> String {
        if !connected { return "Requests" }
        if openCount > 0 { return "Requests (\(openCount) open)" }
        return "Requests"
    }

    static func connectionSummary(endpoint: HayReelRequestEndpoint?) -> String {
        guard let endpoint else {
            return "Connect Overseerr or Jellyseerr to request titles for your library."
        }
        return "\(endpoint.kind.title) · \(endpoint.hostLine)"
    }
}
