import CoreGraphics
import Foundation

/// TMDB artwork URLs. TMDB images must never be fetched through the library artwork pipeline
/// (`LibraryService.artworkData` / `ArtworkDecoding`), which attaches the Silo token to every
/// request. This type only builds `https://image.tmdb.org/t/p/...` URLs, and the loader below
/// refuses any other host.
enum TMDBImage {
    static let host = "image.tmdb.org"

    /// Sizes TMDB documents for its image configuration.
    enum Size: String, Hashable {
        case posterSmall = "w154"
        case poster = "w342"
        case posterGrid = "w500"
        case posterLarge = "w780"
        case profile = "w185"
        case backdropSmall = "w300"
        case backdrop = "w1280"
        case backdropOriginal = "original"

        static var episodeStill: Self { .posterLarge }

        var maxPixel: CGFloat {
            switch self {
            case .posterSmall: 154
            case .poster: 342
            case .posterGrid: 500
            case .posterLarge: 780
            case .profile: 185
            case .backdropSmall: 300
            case .backdrop: 1280
            // Keep the decoded bitmap bounded even when the source is very large.
            case .backdropOriginal: 2400
            }
        }
    }

    /// `path` is TMDB's own `poster_path` / `backdrop_path`: a leading slash and a file name.
    static func url(path: String?, size: Size) -> URL? {
        guard let path, path.hasPrefix("/"), path.count > 1, path.count < 200,
              path.dropFirst().allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) })
        else { return nil }
        return URL(string: "https://\(host)/t/p/\(size.rawValue)\(path)")
    }

    static func isAllowed(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.lowercased() == host && url.port == nil
    }
}

/// Decoded variants are separate cache entries, while their downloads can still be shared by URL.
struct TMDBImageRequestKey: Hashable {
    let url: URL
    let pixelWidth: Int

    init(url: URL, maxPixel: CGFloat) {
        self.url = url
        self.pixelWidth = max(1, min(2400, Int(ceil(maxPixel))))
    }

    var cacheKey: NSString { "\(url.absoluteString)|\(pixelWidth)" as NSString }
}

extension TMDBImage {
    static func renderedPixelWidth(width: CGFloat, height: CGFloat, scale: CGFloat) -> CGFloat {
        min(2400, max(1, ceil(max(width, height) * max(1, scale))))
    }
}

enum TMDBHeroLayout {
    static func height(width: CGFloat, topInset: CGFloat) -> CGFloat {
        max(400, min(500, width * 1.05)) + topInset
    }

    /// Smallest share of a landscape image's width the hero may show. Below this a backdrop
    /// stops reading as the same picture.
    static let minimumVisibleWidth: CGFloat = 0.66

    /// Where the sharp artwork sits inside a hero of `container` size. Landscape art spans the
    /// full width from the top edge and is cropped at most to `minimumVisibleWidth`, so it is
    /// never letterboxed into a thin band. Portrait art (a poster fallback) is never cropped; it
    /// is shown whole below the status bar. Either way the blurred copy fills the rest.
    static func artworkFrame(imageAspect: CGFloat, container: CGSize, topInset: CGFloat) -> CGRect {
        guard imageAspect.isFinite, imageAspect > 0, container.width > 0, container.height > 0 else {
            return CGRect(origin: .zero, size: container)
        }
        let width = container.width
        if imageAspect >= 1 {
            let natural = width / imageAspect
            let mostCropped = width / (imageAspect * minimumVisibleWidth)
            let height = min(container.height * 0.86, max(natural, min(width * 0.82, mostCropped)))
            return CGRect(x: 0, y: 0, width: width, height: height)
        }
        let top = topInset + 8
        let height = max(0, min(container.height * 0.66 - top, width * 0.62 / imageAspect))
        let posterWidth = height * imageAspect
        return CGRect(x: (width - posterWidth) / 2, y: top, width: posterWidth, height: height)
    }
}
