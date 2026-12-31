import Foundation

/// Living-room Watch Together party state for HayReel on Apple TV.
/// Behavior-first shell: create/join with a short code, lobby, host-led start,
/// synced play/pause position. Multi-device signaling lands when providers are wired.
enum HayReelWatchPartyPhase: String, Codable, CaseIterable, Sendable {
    case lobby
    case playing
    case paused
    case ended

    var title: String {
        switch self {
        case .lobby: "Lobby"
        case .playing: "Watching"
        case .paused: "Paused"
        case .ended: "Ended"
        }
    }

    var systemImage: String {
        switch self {
        case .lobby: "person.3.fill"
        case .playing: "play.circle.fill"
        case .paused: "pause.circle.fill"
        case .ended: "xmark.circle"
        }
    }
}

enum HayReelWatchPartyRole: String, Codable, Sendable {
    case host
    case guest
}

struct HayReelWatchParticipant: Identifiable, Codable, Equatable, Sendable {
    let id: String
    var displayName: String
    var isHost: Bool
    var isLocal: Bool
    var isReady: Bool
    var joinedAt: Date

    static func localHost(displayName: String = "You", now: Date = .now) -> HayReelWatchParticipant {
        HayReelWatchParticipant(
            id: "local-host",
            displayName: displayName,
            isHost: true,
            isLocal: true,
            isReady: true,
            joinedAt: now
        )
    }

    static func localGuest(displayName: String = "You", now: Date = .now) -> HayReelWatchParticipant {
        HayReelWatchParticipant(
            id: "local-guest",
            displayName: displayName,
            isHost: false,
            isLocal: true,
            isReady: true,
            joinedAt: now
        )
    }
}

struct HayReelWatchParty: Identifiable, Codable, Equatable, Sendable {
    let id: String
    /// Short living-room join code (6 characters, unambiguous alphabet).
    var code: String
    var itemID: String
    var title: String
    var subtitle: String
    var accent: String
    var kindRaw: String
    var phase: HayReelWatchPartyPhase
    var role: HayReelWatchPartyRole
    var participants: [HayReelWatchParticipant]
    /// Host-authoritative playback position in seconds.
    var playbackPositionSeconds: Double
    var isPlaying: Bool
    var createdAt: Date
    var updatedAt: Date

    var isActive: Bool {
        phase == .lobby || phase == .playing || phase == .paused
    }

    var isHost: Bool { role == .host }

    var participantCount: Int { participants.count }

    var readyCount: Int { participants.filter(\.isReady).count }

    var statusLabel: String {
        switch phase {
        case .lobby:
            return "\(readyCount)/\(participantCount) ready · code \(code)"
        case .playing:
            return "Watching together · \(participantCount) people"
        case .paused:
            return "Paused · \(participantCount) people"
        case .ended:
            return "Ended"
        }
    }

    var positionLabel: String {
        let total = Int(max(playbackPositionSeconds, 0).rounded())
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }

    static func create(
        from item: MediaItem,
        hostName: String = "You",
        now: Date = .now
    ) -> HayReelWatchParty {
        HayReelWatchParty(
            id: "party-\(UUID().uuidString.lowercased())",
            code: HayReelWatchPartyCode.generate(now: now),
            itemID: item.id,
            title: item.title,
            subtitle: item.subtitle.isEmpty
                ? (item.year.map(String.init) ?? item.kind.rawValue)
                : item.subtitle,
            accent: item.accent,
            kindRaw: item.kind.rawValue,
            phase: .lobby,
            role: .host,
            participants: [.localHost(displayName: hostName, now: now)],
            playbackPositionSeconds: item.resumePositionTicks > 0
                ? Double(item.resumePositionTicks) / 10_000_000
                : 0,
            isPlaying: false,
            createdAt: now,
            updatedAt: now
        )
    }
}

enum HayReelWatchPartyCode {
    /// Unambiguous alphabet for Siri Remote entry (no 0/O/1/I).
    static let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")

    static func generate(length: Int = 6, now: Date = .now) -> String {
        var generator = SeededGenerator(seed: UInt64(now.timeIntervalSince1970 * 1000))
        var chars: [Character] = []
        chars.reserveCapacity(length)
        for _ in 0..<length {
            let index = Int.random(in: 0..<alphabet.count, using: &generator)
            chars.append(alphabet[index])
        }
        return String(chars)
    }

    static func normalize(_ raw: String) -> String {
        raw.uppercased()
            .filter { alphabet.contains($0) }
    }

    static func isValid(_ raw: String) -> Bool {
        let normalized = normalize(raw)
        return normalized.count == 6
    }
}

/// Deterministic RNG so preview/create codes are stable across a tick without Foundation.random spam.
private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

enum HayReelWatchTogetherStore {
    static let partiesKey = "hayreel.tv.watchTogether.parties"
    static let activePartyKey = "hayreel.tv.watchTogether.activePartyID"

    static func loadParties(from defaults: UserDefaults = .standard) -> [HayReelWatchParty] {
        guard let data = defaults.data(forKey: partiesKey) else { return [] }
        return (try? JSONDecoder().decode([HayReelWatchParty].self, from: data)) ?? []
    }

    static func saveParties(_ parties: [HayReelWatchParty], to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(parties) else { return }
        defaults.set(data, forKey: partiesKey)
    }

    static func loadActivePartyID(from defaults: UserDefaults = .standard) -> String? {
        defaults.string(forKey: activePartyKey)
    }

    static func saveActivePartyID(_ id: String?, to defaults: UserDefaults = .standard) {
        if let id {
            defaults.set(id, forKey: activePartyKey)
        } else {
            defaults.removeObject(forKey: activePartyKey)
        }
    }
}
