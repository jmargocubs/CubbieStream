import Foundation

/// Watch Together session models for HayReel. Nearby devices sync play/pause/seek for the
/// same library title. Provider-neutral: guests must resolve the media ID on their own source.

enum HayReelWatchTogetherRole: String, Codable, Sendable, CaseIterable {
    case host
    case guest

    var title: String {
        switch self {
        case .host: "Host"
        case .guest: "Guest"
        }
    }
}

enum HayReelWatchTogetherPhase: String, Codable, Sendable, Equatable {
    case idle
    case hosting
    case joining
    case joined
    case ended

    var isActive: Bool {
        switch self {
        case .hosting, .joining, .joined: true
        case .idle, .ended: false
        }
    }
}

struct HayReelWatchTogetherParticipant: Codable, Equatable, Sendable, Identifiable, Hashable {
    var id: String
    var displayName: String
    var role: HayReelWatchTogetherRole
    var joinedAt: Date

    var roleTitle: String { role.title }
}

struct HayReelWatchTogetherTitleRef: Codable, Equatable, Sendable {
    var mediaID: String
    var title: String
    var subtitle: String
    var kindRaw: String
    var providerScope: String
    var seriesName: String?
    var seasonNumber: Int?
    var episodeNumber: Int?

    var kind: MediaKind { MediaKind(rawValue: kindRaw) ?? .movie }

    var detailLine: String {
        if kind == .episode {
            return HayReelWatchTogetherPresentation.episodeLabel(
                seriesName: seriesName, season: seasonNumber, episode: episodeNumber, title: title)
        }
        if subtitle.isEmpty { return title }
        return "\(title) · \(subtitle)"
    }
}

struct HayReelWatchTogetherSyncSnapshot: Codable, Equatable, Sendable {
    var mediaID: String
    var position: Double
    var isPlaying: Bool
    var rate: Float
    /// Host wall-clock when this snapshot was authored (latency compensation).
    var hostSentAt: Date

    func estimatedPosition(at now: Date = .now) -> Double {
        guard isPlaying else { return max(0, position) }
        let lag = max(0, now.timeIntervalSince(hostSentAt))
        return max(0, position + lag * Double(rate))
    }
}

struct HayReelWatchTogetherSession: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var joinCode: String
    var title: HayReelWatchTogetherTitleRef
    var hostID: String
    var createdAt: Date
    var participants: [HayReelWatchTogetherParticipant]
    var latestSync: HayReelWatchTogetherSyncSnapshot?

    var host: HayReelWatchTogetherParticipant? {
        participants.first { $0.id == hostID }
    }

    var guestCount: Int {
        participants.filter { $0.role == .guest }.count
    }

    var watchingLine: String {
        let total = max(participants.count, 1)
        if total == 1 { return "Waiting for guests" }
        return "\(total) watching"
    }
}

enum HayReelWatchTogetherEnvelope: Codable, Equatable, Sendable {
    case hello(HayReelWatchTogetherParticipant)
    case roster([HayReelWatchTogetherParticipant])
    case title(HayReelWatchTogetherTitleRef, sessionID: String, hostID: String)
    case sync(HayReelWatchTogetherSyncSnapshot)
    case leave(participantID: String)
    case end(sessionID: String)

    enum CodingKeys: String, CodingKey {
        case type, participant, participants, sync, participantID, sessionID, title, hostID
    }

    enum Kind: String, Codable {
        case hello, roster, title, sync, leave, end
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(Kind.self, forKey: .type)
        switch type {
        case .hello:
            self = .hello(try container.decode(HayReelWatchTogetherParticipant.self, forKey: .participant))
        case .roster:
            self = .roster(try container.decode([HayReelWatchTogetherParticipant].self, forKey: .participants))
        case .title:
            self = .title(
                try container.decode(HayReelWatchTogetherTitleRef.self, forKey: .title),
                sessionID: try container.decode(String.self, forKey: .sessionID),
                hostID: try container.decode(String.self, forKey: .hostID)
            )
        case .sync:
            self = .sync(try container.decode(HayReelWatchTogetherSyncSnapshot.self, forKey: .sync))
        case .leave:
            self = .leave(participantID: try container.decode(String.self, forKey: .participantID))
        case .end:
            self = .end(sessionID: try container.decode(String.self, forKey: .sessionID))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .hello(let participant):
            try container.encode(Kind.hello, forKey: .type)
            try container.encode(participant, forKey: .participant)
        case .roster(let participants):
            try container.encode(Kind.roster, forKey: .type)
            try container.encode(participants, forKey: .participants)
        case .title(let title, let sessionID, let hostID):
            try container.encode(Kind.title, forKey: .type)
            try container.encode(title, forKey: .title)
            try container.encode(sessionID, forKey: .sessionID)
            try container.encode(hostID, forKey: .hostID)
        case .sync(let snapshot):
            try container.encode(Kind.sync, forKey: .type)
            try container.encode(snapshot, forKey: .sync)
        case .leave(let participantID):
            try container.encode(Kind.leave, forKey: .type)
            try container.encode(participantID, forKey: .participantID)
        case .end(let sessionID):
            try container.encode(Kind.end, forKey: .type)
            try container.encode(sessionID, forKey: .sessionID)
        }
    }
}

enum HayReelWatchTogetherPresentation {
    /// Multipeer service type (15 characters max, lowercase + hyphens).
    static let peerServiceType = "hayreel-wt"

    /// Drift above this (seconds) triggers a guest seek to the host timeline.
    static let positionTolerance: Double = 1.5

    /// Alphabet avoids 0/O/1/I lookalikes.
    static let joinCodeAlphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")

    static func makeJoinCode(length: Int = 6, rng: inout some RandomNumberGenerator) -> String {
        precondition(length >= 4 && length <= 8)
        return String((0..<length).map { _ in joinCodeAlphabet.randomElement(using: &rng)! })
    }

    static func makeJoinCode(length: Int = 6) -> String {
        var rng = SystemRandomNumberGenerator()
        return makeJoinCode(length: length, rng: &rng)
    }

    static func normalizeJoinCode(_ raw: String) -> String {
        let trimmed = raw.uppercased().filter { joinCodeAlphabet.contains($0) }
        return String(trimmed.prefix(8))
    }

    static func isValidJoinCode(_ raw: String) -> Bool {
        let code = normalizeJoinCode(raw)
        return (4...8).contains(code.count)
    }

    static func canStart(kind: MediaKind) -> Bool {
        kind == .movie || kind == .episode
    }

    static func episodeLabel(seriesName: String?, season: Int?, episode: Int?, title: String) -> String {
        let code: String = {
            switch (season, episode) {
            case let (s?, e?): return String(format: "S%02dE%02d", s, e)
            case let (s?, nil): return String(format: "Season %d", s)
            case let (nil, e?): return String(format: "Episode %d", e)
            default: return "Episode"
            }
        }()
        if let seriesName, !seriesName.isEmpty { return "\(seriesName) · \(code)" }
        return "\(code) · \(title)"
    }

    static func titleRef(from item: MediaItem, providerScope: String) -> HayReelWatchTogetherTitleRef {
        HayReelWatchTogetherTitleRef(
            mediaID: item.id,
            title: item.title,
            subtitle: item.subtitle,
            kindRaw: item.kind.rawValue,
            providerScope: providerScope,
            seriesName: item.seriesName,
            seasonNumber: item.seasonNumber,
            episodeNumber: item.episodeNumber
        )
    }

    static func makeLocalParticipant(displayName: String, role: HayReelWatchTogetherRole,
                                     now: Date = .now) -> HayReelWatchTogetherParticipant {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? "Viewer" : String(trimmed.prefix(32))
        return HayReelWatchTogetherParticipant(
            id: UUID().uuidString,
            displayName: name,
            role: role,
            joinedAt: now
        )
    }

    /// Whether a guest should apply a host sync (play state change or position drift).
    static func shouldApply(remote: HayReelWatchTogetherSyncSnapshot,
                            localPosition: Double,
                            localPlaying: Bool,
                            localMediaID: String?,
                            now: Date = .now) -> Bool {
        guard localMediaID == nil || localMediaID == remote.mediaID else { return false }
        if localPlaying != remote.isPlaying { return true }
        let target = remote.estimatedPosition(at: now)
        return abs(target - localPosition) > positionTolerance
    }

    static func shareText(code: String, title: String) -> String {
        "Join my HayReel Watch Together for “\(title)”. Code: \(code)"
    }

    static func statusLine(phase: HayReelWatchTogetherPhase, session: HayReelWatchTogetherSession?,
                           role: HayReelWatchTogetherRole?) -> String {
        switch phase {
        case .idle:
            return "Start a session from a movie or episode, or join with a code."
        case .joining:
            return "Looking for a nearby host…"
        case .hosting:
            guard let session else { return "Hosting" }
            return "Code \(session.joinCode) · \(session.watchingLine)"
        case .joined:
            guard let session else { return "Joined" }
            let roleBit = role?.title ?? "Guest"
            return "\(roleBit) · \(session.joinCode) · \(session.watchingLine)"
        case .ended:
            return "Session ended"
        }
    }
}
