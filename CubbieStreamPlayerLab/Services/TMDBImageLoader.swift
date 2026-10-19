import ImageIO
import SwiftUI
import UIKit

/// Fetches and caches TMDB artwork: its own ephemeral session (no auth headers, no cookies), a
/// memory cache with a hard cost limit, and decoding downsampled to the size requested.
@MainActor
final class TMDBImageLoader {
    static let shared = TMDBImageLoader()

    private let cache: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.totalCostLimit = 40 * 1024 * 1024
        cache.countLimit = 120
        return cache
    }()
    private var inFlight: [URL: Task<UIImage?, Never>] = [:]
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 20
        return URLSession(configuration: configuration)
    }()

    func cached(_ url: URL) -> UIImage? { cache.object(forKey: url as NSURL) }

    /// Concurrent requests for one URL share a single download; cancelling a caller does not
    /// cancel the shared download.
    func image(for url: URL, maxPixel: CGFloat) async -> UIImage? {
        guard TMDBImage.isAllowed(url) else { return nil }
        if let hit = cached(url) { return hit }
        if let task = inFlight[url] { return await task.value }
        let session = session
        let task = Task<UIImage?, Never> {
            var request = URLRequest(url: url)
            request.timeoutInterval = 20
            request.setValue("image/*", forHTTPHeaderField: "Accept")
            guard let (data, response) = try? await session.data(for: request),
                  let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  http.mimeType?.hasPrefix("image/") == true else { return nil }
            return Self.downsample(data, maxPixel: maxPixel)
        }
        inFlight[url] = task
        let image = await task.value
        inFlight[url] = nil
        if let image {
            let cost = Int(image.size.width * image.scale * image.size.height * image.scale * 4)
            cache.setObject(image, forKey: url as NSURL, cost: cost)
        }
        return image
    }

    nonisolated private static func downsample(_ data: Data, maxPixel: CGFloat) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}

/// A TMDB image that fills its frame. Shows a quiet gradient until the image arrives.
struct TMDBImageView: View {
    let path: String?
    let size: TMDBImage.Size
    @State private var image: UIImage?

    var body: some View {
        let url = TMDBImage.url(path: path, size: size)
        ZStack {
            LinearGradient(colors: [KyroTheme.surface.opacity(0.92), KyroTheme.background],
                           startPoint: .top, endPoint: .bottom)
            if let image {
                Image(uiImage: image).resizable().scaledToFill().transition(.opacity)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .task(id: url) {
            guard let url else { image = nil; return }
            if let cached = TMDBImageLoader.shared.cached(url) { image = cached; return }
            image = nil
            let loaded = await TMDBImageLoader.shared.image(for: url, maxPixel: size.maxPixel)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { image = loaded }
        }
    }
}

/// The details hero: a small blurred backdrop appears first, then cross-fades to the sharp one.
struct TrendingHeroView: View {
    let backdropPath: String?
    let posterPath: String?
    @State private var placeholder: UIImage?
    @State private var sharp: UIImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let sharpURL = TMDBImage.url(path: backdropPath, size: .backdrop)
            ?? TMDBImage.url(path: posterPath, size: .posterLarge)
        let placeholderURL = TMDBImage.url(path: backdropPath, size: .backdropSmall)
            ?? TMDBImage.url(path: posterPath, size: .posterSmall)
        GeometryReader { geometry in
            ZStack {
                LinearGradient(colors: [KyroTheme.burgundy.opacity(0.65), KyroTheme.background],
                               startPoint: .top, endPoint: .bottom)
                if let placeholder {
                    Image(uiImage: placeholder).resizable().scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .blur(radius: 24).scaleEffect(1.12)
                        .opacity(sharp == nil ? 1 : 0)
                }
                if let sharp {
                    Image(uiImage: sharp).resizable().scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .transition(.opacity)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .task(id: sharpURL) {
            if let sharpURL, let cached = TMDBImageLoader.shared.cached(sharpURL) { sharp = cached; return }
            if let placeholderURL, placeholderURL != sharpURL {
                let small = await TMDBImageLoader.shared.image(for: placeholderURL, maxPixel: 300)
                guard !Task.isCancelled else { return }
                placeholder = small
            }
            guard let sharpURL else { return }
            let big = await TMDBImageLoader.shared.image(for: sharpURL, maxPixel: TMDBImage.Size.backdrop.maxPixel)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : KyroTheme.Motion.artworkFade) { sharp = big }
        }
        .accessibilityHidden(true)
    }
}
