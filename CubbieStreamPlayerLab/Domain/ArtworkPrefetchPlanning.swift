import Foundation

/// Pure neighbor selection for Lazy stack artwork warming.
enum ArtworkPrefetchPlanning {
    static let defaultAhead = 3
    static let defaultBehind = 1

    struct ImagePlan: Equatable {
        let size: TMDBImage.Size
        let pixelWidth: Int
    }

    /// Selects the same source tier used by visible art. Small wide cards retain w1280
    /// source detail, while featured/detail surfaces can request TMDB original.
    static func imagePlan(wide: Bool, targetPixelWidth: CGFloat, hasBackdrop: Bool) -> ImagePlan {
        let target = max(1, Int(ceil(targetPixelWidth)))
        let size: TMDBImage.Size
        if !wide {
            size = .posterGrid
        } else if hasBackdrop {
            size = target >= 1000 ? .backdropOriginal : .backdrop
        } else {
            size = .posterLarge
        }
        return ImagePlan(size: size, pixelWidth: min(Int(size.maxPixel), target))
    }

    static func episodeStillPlan(targetPixelWidth: CGFloat) -> ImagePlan {
        let target = max(1, Int(ceil(targetPixelWidth)))
        return ImagePlan(size: .episodeStill, pixelWidth: min(Int(TMDBImage.Size.episodeStill.maxPixel), target))
    }

    /// Indices to prefetch around a visible card. Excludes the visible index.
    static func neighborIndices(count: Int, around index: Int,
                                ahead: Int = defaultAhead,
                                behind: Int = defaultBehind) -> [Int] {
        guard count > 0, index >= 0, index < count else { return [] }
        var result: [Int] = []
        if behind > 0 {
            let start = max(0, index - behind)
            if start < index { result.append(contentsOf: start..<index) }
        }
        if ahead > 0 {
            let end = min(count - 1, index + ahead)
            if index < end { result.append(contentsOf: (index + 1)...end) }
        }
        return result
    }
}
