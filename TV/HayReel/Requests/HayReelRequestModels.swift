import Foundation

/// Media request queue for HayReel on Apple TV.
/// Behavior-first shell: discover missing titles, submit, track status through
/// pending → approved → processing → available. Provider-backed request services
/// (Overseerr / Jellyseerr / Silo requests) land when adapters are wired in.
enum HayReelRequestStatus: String, Codable, CaseIterable, Sendable {
    case pending
    case approved
    case processing
    case available
    case denied
    case cancelled

    var title: String {
        switch self {
        case .pending: "Pending"
        case .approved: "Approved"
        case .processing: "Processing"
        case .available: "Available"
        case .denied: "Denied"
        case .cancelled: "Cancelled"
        }
    }

    var systemImage: String {
        switch self {
        case .pending: "clock"
        case .approved: "checkmark.seal"
        case .processing: "arrow.triangle.2.circlepath"
        case .available: "checkmark.circle.fill"
        case .denied: "xmark.octagon"
        case .cancelled: "minus.circle"
        }
    }

    var isOpen: Bool {
        switch self {
        case .pending, .approved, .processing: true
        case .available, .denied, .cancelled: false
        }
    }
}

enum HayReelRequestMediaKind: String, Codable, Sendable {
    case movie
    case series

    var title: String {
        switch self {
        case .movie: "Movie"
        case .series: "TV Show"
        }
    }

    var libraryKindRaw: String {
        switch self {
        case .movie: MediaKind.movie.rawValue
        case .series: MediaKind.series.rawValue
        }
    }
}

/// A title that is not in the connected library and can be requested.
struct HayReelRequestableTitle: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let kind: HayReelRequestMediaKind
    let year: Int?
    let overview: String?
    let accent: String
    let genres: [String]
}

struct HayReelMediaRequest: Identifiable, Codable, Equatable, Sendable {
    let id: String
    /// Stable discover / catalog key used to de-dupe requests.
    var catalogID: String
    var title: String
    var subtitle: String
    var kindRaw: String
    var accent: String
    var year: Int?
    var overview: String?
    var status: HayReelRequestStatus
    /// 0...1 while moving through the request pipeline in preview mode.
    var progress: Double
    var statusMessage: String?
    /// When available, the library item id that fulfilled the request.
    var libraryItemID: String?
    var requestedAt: Date
    var updatedAt: Date

    var kind: HayReelRequestMediaKind {
        HayReelRequestMediaKind(rawValue: kindRaw) ?? .movie
    }

    var isActionable: Bool {
        status == .pending || status == .approved || status == .processing || status == .denied
    }

    var percentLabel: String {
        let clamped = min(max(progress, 0), 1)
        return "\(Int((clamped * 100).rounded()))%"
    }

    var statusDetail: String {
        if let statusMessage, !statusMessage.isEmpty { return statusMessage }
        switch status {
        case .pending: return "Waiting for approval"
        case .approved: return "Approved · waiting for grab"
        case .processing: return "Downloading to your library"
        case .available: return libraryItemID == nil ? "Ready in library" : "Ready to watch"
        case .denied: return "Request was denied"
        case .cancelled: return "Cancelled"
        }
    }

    static func make(
        from title: HayReelRequestableTitle,
        now: Date = .now
    ) -> HayReelMediaRequest {
        HayReelMediaRequest(
            id: "request-\(UUID().uuidString.lowercased())",
            catalogID: title.id,
            title: title.title,
            subtitle: title.subtitle,
            kindRaw: title.kind.rawValue,
            accent: title.accent,
            year: title.year,
            overview: title.overview,
            status: .pending,
            progress: 0.05,
            statusMessage: "Submitted · awaiting approval",
            libraryItemID: nil,
            requestedAt: now,
            updatedAt: now
        )
    }
}

enum HayReelRequestStore {
    static let defaultsKey = "hayreel.tv.requests"

    static func load(from defaults: UserDefaults = .standard) -> [HayReelMediaRequest] {
        guard let data = defaults.data(forKey: defaultsKey) else { return [] }
        return (try? JSONDecoder().decode([HayReelMediaRequest].self, from: data)) ?? []
    }

    static func save(_ items: [HayReelMediaRequest], to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(items) else { return }
        defaults.set(data, forKey: defaultsKey)
    }
}
