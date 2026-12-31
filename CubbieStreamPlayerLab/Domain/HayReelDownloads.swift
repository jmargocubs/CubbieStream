import Foundation

/// Offline download queue models for HayReel. Provider-neutral: any library item that resolves
/// to a direct-play file URL can be stored locally. HLS / live streams are unsupported.

enum HayReelDownloadState: String, Codable, Sendable, CaseIterable {
    case queued
    case downloading
    case ready
    case failed
    case unsupported
    case cancelled

    var isActive: Bool {
        switch self {
        case .queued, .downloading: true
        case .ready, .failed, .unsupported, .cancelled: false
        }
    }

    var displayTitle: String {
        switch self {
        case .queued: "Queued"
        case .downloading: "Downloading"
        case .ready: "Ready"
        case .failed: "Failed"
        case .unsupported: "Unavailable offline"
        case .cancelled: "Cancelled"
        }
    }
}

enum HayReelDownloadQuality: String, Codable, Sendable, CaseIterable, Identifiable {
    case original
    case high
    case medium

    var id: String { rawValue }

    var title: String {
        switch self {
        case .original: "Original"
        case .high: "High"
        case .medium: "Medium"
        }
    }

    /// Preference hint only — Round 10 stores the provider's direct-play bytes as delivered.
    var preferenceNote: String {
        switch self {
        case .original: "Keep the server’s direct-play file when available."
        case .high: "Prefer a high-bitrate direct-play copy when the server offers one."
        case .medium: "Prefer a smaller direct-play copy when the server offers one."
        }
    }
}

struct HayReelDownloadRecord: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var mediaID: String
    var title: String
    var subtitle: String
    var kindRaw: String
    var seriesName: String?
    var seasonNumber: Int?
    var episodeNumber: Int?
    var artworkURL: URL?
    var providerScope: String
    var quality: HayReelDownloadQuality
    var state: HayReelDownloadState
    var progress: Double
    var byteCount: Int64?
    var localRelativePath: String?
    var sourceURL: URL?
    var failureMessage: String?
    var createdAt: Date
    var updatedAt: Date

    var kind: MediaKind { MediaKind(rawValue: kindRaw) ?? .movie }

    var episodeLabel: String? {
        guard kind == .episode else { return nil }
        return HayReelDownloadPresentation.episodeLabel(
            seriesName: seriesName, season: seasonNumber, episode: episodeNumber, title: title)
    }

    var statusLine: String {
        switch state {
        case .downloading:
            let pct = Int((progress * 100).rounded())
            if let byteCount, byteCount > 0 {
                return "\(pct)% · \(HayReelDownloadPresentation.byteString(byteCount))"
            }
            return "\(pct)%"
        case .ready:
            if let byteCount { return HayReelDownloadPresentation.byteString(byteCount) }
            return state.displayTitle
        case .failed, .unsupported:
            return failureMessage?.isEmpty == false ? failureMessage! : state.displayTitle
        default:
            return state.displayTitle
        }
    }
}

enum HayReelDownloadPresentation {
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

    static func byteString(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// Movies and episodes only; live and bare series pages are not offline targets.
    static func canEnqueue(kind: MediaKind) -> Bool {
        kind == .movie || kind == .episode
    }

    /// Direct-play progressive files can be saved. HLS / MPEG-DASH manifests cannot in Round 10.
    static func isOfflineEligible(source: PlaybackSource) -> Bool {
        guard !source.isLive else { return false }
        if source.mode == .transcoding { return false }
        let path = source.url.path.lowercased()
        let hostPath = source.url.absoluteString.lowercased()
        if path.hasSuffix(".m3u8") || path.hasSuffix(".mpd") { return false }
        if hostPath.contains(".m3u8") || hostPath.contains("format=m3u8") { return false }
        return true
    }

    static func fileExtension(for source: PlaybackSource) -> String {
        let ext = source.url.pathExtension.lowercased()
        if !ext.isEmpty, ext.count <= 5, ext != "php", ext != "aspx" { return ext }
        let container = source.container.lowercased()
        for candidate in ["mp4", "mkv", "mov", "m4v", "ts", "avi"] where container.contains(candidate) {
            return candidate
        }
        return "mp4"
    }

    static func makeRecord(from item: MediaItem, providerScope: String,
                           quality: HayReelDownloadQuality = .original,
                           now: Date = .now) -> HayReelDownloadRecord {
        HayReelDownloadRecord(
            id: "\(providerScope)|\(item.id)",
            mediaID: item.id,
            title: item.title,
            subtitle: item.subtitle,
            kindRaw: item.kind.rawValue,
            seriesName: item.seriesName,
            seasonNumber: item.seasonNumber,
            episodeNumber: item.episodeNumber,
            artworkURL: item.imageURL ?? item.thumbURL,
            providerScope: providerScope,
            quality: quality,
            state: .queued,
            progress: 0,
            byteCount: nil,
            localRelativePath: nil,
            sourceURL: nil,
            failureMessage: nil,
            createdAt: now,
            updatedAt: now
        )
    }
}
