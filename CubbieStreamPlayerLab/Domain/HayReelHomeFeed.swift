import CoreGraphics
import Foundation

// HayReel Home feed metrics and card caption rules over provider-neutral MediaItem.

/// Layout constants for the resume-first Home feed.
enum HomeFeedMetrics {
    static let posterAspect: CGFloat = 3.0 / 2.0
    static let posterWidth: CGFloat = 120
    /// Continue Watching / Next Up still: wide card with a peek of the next.
    static let stillWidth: CGFloat = 228
    static let bottomRunway: CGFloat = 104
    static let posterRadius: CGFloat = 12
    static let stillRadius: CGFloat = 14
    static let gutter: CGFloat = 18
    static let cardSpacing: CGFloat = 12
    static let sectionSpacing: CGFloat = 28
    static let headerGap: CGFloat = 10

    static func stillHeight(width: CGFloat = stillWidth) -> CGFloat { (width * 9.0 / 16.0).rounded() }
    static func posterHeight(width: CGFloat = posterWidth) -> CGFloat { (width * posterAspect).rounded() }
}

/// Caption and progress helpers for Home cards.
enum HomeFeedMeta {
    private static let ticksPerSecond = 10_000_000.0

    static func progress(for item: MediaItem) -> Double? {
        guard item.resumePositionTicks > 0, let minutes = item.runtimeMinutes, minutes > 0 else { return nil }
        let fraction = Double(item.resumePositionTicks) / (Double(minutes) * 60 * ticksPerSecond)
        return min(max(fraction, 0), 1)
    }

    static func remaining(for item: MediaItem) -> String? {
        guard let minutes = item.runtimeMinutes, item.resumePositionTicks > 0 else { return nil }
        let watched = Int(Double(item.resumePositionTicks) / ticksPerSecond / 60)
        let left = minutes - watched
        guard left > 0 else { return nil }
        return runtime(minutes: left) + " left"
    }

    static func runtime(minutes: Int) -> String {
        if minutes >= 60 {
            return minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h \(minutes % 60)m"
        }
        return "\(minutes)m"
    }

    static func resumeCaption(for item: MediaItem) -> String? {
        if let left = remaining(for: item) { return left }
        guard let fraction = progress(for: item) else { return nil }
        return "\(Int((fraction * 100).rounded()))% watched"
    }

    static func cardTitle(for item: MediaItem) -> String {
        item.kind == .episode ? (item.seriesName ?? item.title) : item.title
    }

    static func cardSecondLine(for item: MediaItem) -> String {
        guard item.kind == .episode else { return item.subtitle }
        var code = ""
        if let season = item.seasonNumber { code += String(format: "S%02d", season) }
        if let episode = item.episodeNumber { code += String(format: "E%02d", episode) }
        return [code, item.title].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Poster subtitle: episode code line, else year, else provider subtitle.
    static func posterSecondLine(for item: MediaItem) -> String? {
        if item.kind == .episode {
            let line = cardSecondLine(for: item)
            return line.isEmpty ? nil : line
        }
        if let year = item.year, year > 0 { return String(year) }
        let subtitle = item.subtitle.trimmingCharacters(in: .whitespaces)
        return subtitle.isEmpty ? nil : subtitle
    }

    static func siloSecondLine(for item: MediaItem) -> String? { posterSecondLine(for: item) }

    static func stillArtworkURL(for item: MediaItem) -> URL? {
        item.backdropURL ?? item.thumbURL ?? item.imageURL
    }
}
