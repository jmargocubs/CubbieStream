import CoreGraphics
import Foundation
import ImageIO
import UIKit

/// Off-main, size-bounded artwork decoding shared by every artwork consumer.
///
/// The network layer (`LibraryService.artworkData(at:)`) keeps its own deduped,
/// cancelable download cache; this layer keeps the decoded derivatives cache
/// keyed by URL, downsamples to the displaying surface's pixel width with
/// ImageIO (`kCGImageSourceShouldCacheImmediately`), and decodes off the main
/// thread so scrolling never stalls or flashes placeholders while cells are
/// recreated.
@MainActor
enum ArtworkDecoding {
    private static let cache: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.totalCostLimit = 48 * 1024 * 1024
        return cache
    }()

    /// TargetWidth in pixels (never stretched; the thumbnailer only downsizes).
    static func image(at url: URL?, service: LibraryService?, targetPixelWidth: CGFloat) async -> UIImage? {
        guard let url, let service, targetPixelWidth >= 32 else { return nil }
        if let decoded = cache.object(forKey: url as NSURL) { return decoded }
        guard let data = await service.artworkData(at: url) else { return nil }
        let pixelWidth = max(120, targetPixelWidth)
        let decoded = await Task.detached(priority: .userInitiated) {
            Self.decode(data: data, maxPixelWidth: pixelWidth)
        }.value
        guard let decoded else { return nil }
        cache.setObject(decoded, forKey: url as NSURL,
                        cost: max(1, Int(decoded.size.width * decoded.size.height * decoded.scale * decoded.scale * 4)))
        return decoded
    }

    nonisolated static func decode(data: Data, maxPixelWidth: CGFloat) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelWidth,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}
