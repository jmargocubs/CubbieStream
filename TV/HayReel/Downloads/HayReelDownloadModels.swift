import Foundation

/// Offline cache / download queue for HayReel on Apple TV.
/// Behavior-first shell: queue, progress, pause/resume, ready playback.
/// Provider-backed byte transfer lands when adapters are wired into this target.
enum HayReelDownloadStatus: String, Codable, CaseIterable, Sendable {
    case queued
    case downloading
    case paused
    case ready
    case failed

    var title: String {
        switch self {
        case .queued: "Queued"
        case .downloading: "Downloading"
        case .paused: "Paused"
        case .ready: "Ready"
        case .failed: "Failed"
        }
    }

    var systemImage: String {
        switch self {
        case .queued: "clock"
        case .downloading: "arrow.down.circle"
        case .paused: "pause.circle"
        case .ready: "checkmark.circle.fill"
        case .failed: "exclamationmark.triangle"
        }
    }
}

struct HayReelDownloadItem: Identifiable, Codable, Equatable, Sendable {
    let id: String
    var title: String
    var subtitle: String
    var kindRaw: String
    var accent: String
    var status: HayReelDownloadStatus
    /// 0...1 while transferring; 1 when ready.
    var progress: Double
    var estimatedBytes: Int64
    var errorMessage: String?
    var enqueuedAt: Date
    var updatedAt: Date

    var isPlayable: Bool { status == .ready }
    var isActive: Bool { status == .downloading || status == .queued }
    var percentLabel: String {
        let clamped = min(max(progress, 0), 1)
        return "\(Int((clamped * 100).rounded()))%"
    }

    var sizeLabel: String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useMB, .useGB]
        return formatter.string(fromByteCount: estimatedBytes)
    }

    static func enqueue(from item: MediaItem, now: Date = .now) -> HayReelDownloadItem {
        let minutes = max(item.runtimeMinutes ?? 90, 20)
        // Rough ~4 Mbps cache estimate for living-room offline.
        let bytes = Int64(minutes) * 60 * 500_000
        return HayReelDownloadItem(
            id: item.id,
            title: item.title,
            subtitle: item.subtitle.isEmpty
                ? (item.year.map(String.init) ?? item.kind.rawValue)
                : item.subtitle,
            kindRaw: item.kind.rawValue,
            accent: item.accent,
            status: .queued,
            progress: 0,
            estimatedBytes: bytes,
            errorMessage: nil,
            enqueuedAt: now,
            updatedAt: now
        )
    }
}

enum HayReelDownloadStore {
    static let defaultsKey = "hayreel.tv.downloads"

    static func load(from defaults: UserDefaults = .standard) -> [HayReelDownloadItem] {
        guard let data = defaults.data(forKey: defaultsKey) else { return [] }
        return (try? JSONDecoder().decode([HayReelDownloadItem].self, from: data)) ?? []
    }

    static func save(_ items: [HayReelDownloadItem], to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(items) else { return }
        defaults.set(data, forKey: defaultsKey)
    }
}
