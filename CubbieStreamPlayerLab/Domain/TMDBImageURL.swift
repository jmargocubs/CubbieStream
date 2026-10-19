import CoreGraphics
import Foundation

/// TMDB artwork URLs. TMDB images must never be fetched through the library artwork pipeline
/// (`LibraryService.artworkData` / `ArtworkDecoding`), which attaches the Silo token to every
/// request. This type only builds `https://image.tmdb.org/t/p/...` URLs, and the loader below
/// refuses any other host.
enum TMDBImage {
    static let host = "image.tmdb.org"

    /// Sizes TMDB documents for its image configuration.
    enum Size: String {
        case posterSmall = "w154"
        case poster = "w342"
        case posterLarge = "w780"
        case backdropSmall = "w300"
        case backdrop = "w1280"

        var maxPixel: CGFloat {
            switch self {
            case .posterSmall: 154
            case .poster: 342
            case .posterLarge: 780
            case .backdropSmall: 300
            case .backdrop: 1280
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
