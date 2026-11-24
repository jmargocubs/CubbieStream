import SwiftUI
import UIKit

/// TMDB URL policy and size selection over the shared artwork pipeline.
@MainActor
final class TMDBImageLoader {
    static let shared = TMDBImageLoader()

    func key(_ url: URL, maxPixel: CGFloat) -> ArtworkRequestKey {
        ArtworkRequestKey(scope: "tmdb", url: url, pixelWidth: ArtworkDecoding.pixelWidth(maxPixel))
    }

    func cached(_ url: URL, maxPixel: CGFloat) -> UIImage? {
        ArtworkDecoding.cachedImage(for: key(url, maxPixel: maxPixel))
    }

    func image(for url: URL, maxPixel: CGFloat, prefetch: Bool = false) async -> UIImage? {
        guard TMDBImage.isAllowed(url) else { return nil }
        return await ArtworkDecoding.publicImage(for: key(url, maxPixel: maxPixel),
                                                  lane: ArtworkFetchLane(visible: !prefetch), longestEdge: true)
    }
}

enum TMDBArtworkRetry {
    static let delay: Duration = .milliseconds(1500)
}

/// A TMDB image that fills its frame. Shows a quiet gradient until the image arrives.
struct TMDBImageView: View {
    let path: String?
    let size: TMDBImage.Size
    var targetPixelWidth: CGFloat? = nil
    var cornerRadius: CGFloat = 14
    var fitImage = false
    @State private var image: UIImage?
    @State private var loadedKey: ArtworkRequestKey?

    var body: some View {
        let url = TMDBImage.url(path: path, size: size)
        let pixelWidth = min(size.maxPixel, targetPixelWidth ?? size.maxPixel)
        let requestKey = url.map { TMDBImageLoader.shared.key($0, maxPixel: pixelWidth) }
        let shown = (loadedKey == requestKey ? image : nil)
            ?? url.flatMap { TMDBImageLoader.shared.cached($0, maxPixel: pixelWidth) }
        ZStack {
            // The placeholder is only drawn until the image arrives. A fitted image must not sit
            // on an opaque slab that hides whatever its parent composed behind it.
            if shown == nil {
                LinearGradient(colors: [KyroTheme.surface.opacity(0.92), KyroTheme.background],
                               startPoint: .top, endPoint: .bottom)
            }
            if let image = shown {
                if fitImage {
                    Image(uiImage: image).resizable().scaledToFit().transition(.opacity)
                } else {
                    Image(uiImage: image).resizable().scaledToFill().transition(.opacity)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
        .task(id: requestKey) {
            guard let url, let requestKey else { image = nil; loadedKey = nil; return }
            if loadedKey == requestKey, image != nil { return }
            if let cached = TMDBImageLoader.shared.cached(url, maxPixel: pixelWidth) {
                image = cached; loadedKey = requestKey; return
            }
            var loaded = await TMDBImageLoader.shared.image(for: url, maxPixel: pixelWidth)
            // One bounded retry: a dropped or timed-out download shouldn't leave a blank tile
            // for the life of the view. Cancellation (scrolled away) ends it immediately.
            if loaded == nil, !Task.isCancelled {
                try? await Task.sleep(for: TMDBArtworkRetry.delay)
                guard !Task.isCancelled else { return }
                loaded = await TMDBImageLoader.shared.image(for: url, maxPixel: pixelWidth)
            }
            guard !Task.isCancelled, let loaded else { return }
            withAnimation(.easeOut(duration: 0.2)) { image = loaded; loadedKey = requestKey }
        }
    }
}

/// Library artwork resolved only from a verified TMDB provider ID. The resulting
/// image always uses the shared TMDB loader/cache; absent IDs remain placeholders.
struct TMDBMediaArtworkView: View {
    let item: MediaItem
    let service: LibraryService
    let wide: Bool
    var enabled = true
    var cornerRadius: CGFloat = 14
    var fitPosterFallback = false
    var backdropSize: TMDBImage.Size = .backdrop
    var targetPixelWidth: CGFloat? = nil
    @State private var paths: TMDBArtworkPaths?
    @State private var episodeStillPath: String?
    @State private var loadedIdentity: String?
    private var identity: String {
        "\(item.kind.rawValue):\(item.id):\(service.artworkAccountScope)"
    }

    private var kind: TrendingKind? {
        switch item.kind { case .movie: .movie; case .series: .tv; default: nil }
    }
    private var path: String? {
        if item.kind == .episode { return episodeStillPath }
        return wide ? paths?.backdropPath ?? paths?.posterPath : paths?.posterPath
    }
    private var selectedSize: TMDBImage.Size {
        if item.kind == .episode { return .episodeStill }
        if wide { return paths?.backdropPath == nil ? .posterLarge : backdropSize }
        return .posterGrid
    }

    var body: some View {
        Group {
            if loadedIdentity == identity, let path {
                if wide, fitPosterFallback, paths?.backdropPath == nil {
                    GeometryReader { geometry in
                        ZStack {
                            TMDBImageView(path: path, size: .posterLarge, targetPixelWidth: targetPixelWidth, cornerRadius: 0)
                                .frame(width: geometry.size.width, height: geometry.size.height)
                                .blur(radius: 22).scaleEffect(1.12)
                            LinearGradient(colors: [.black.opacity(0.3), .black.opacity(0.58)],
                                           startPoint: .top, endPoint: .bottom)
                            TMDBImageView(path: path, size: .posterLarge, targetPixelWidth: targetPixelWidth, cornerRadius: 0, fitImage: true)
                                .frame(width: min(geometry.size.width * 0.72, 360),
                                       height: geometry.size.height * 0.9)
                        }
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()
                    }
                } else {
                    TMDBImageView(path: path, size: selectedSize,
                                  targetPixelWidth: targetPixelWidth, cornerRadius: cornerRadius)
                }
            } else {
                // The kind icon appears only once a lookup has settled with no artwork; while a
                // lookup is still running the tile stays a quiet gradient, so loading never looks
                // like missing artwork.
                LinearGradient(colors: [KyroTheme.surface.opacity(0.92), KyroTheme.background], startPoint: .top, endPoint: .bottom)
                    .overlay {
                        if loadedIdentity == identity {
                            Image(systemName: item.kind.icon).foregroundStyle(KyroTheme.textSecondary.opacity(0.3))
                        }
                    }
            }
        }
        .task(id: "\(identity):\(item.tmdbID ?? 0):\(enabled)") {
            guard enabled else { return }
            if loadedIdentity != identity {
                paths = nil
                episodeStillPath = nil
            }
            if item.kind == .episode {
                guard let seriesID = item.seriesID,
                      let seasonNumber = item.seasonNumber, seasonNumber >= 0,
                      let episodeNumber = item.episodeNumber, episodeNumber > 0 else {
                    loadedIdentity = identity; return
                }
                var still = await stillLookup(seriesID: seriesID, season: seasonNumber, episode: episodeNumber)
                if still == .failed, !Task.isCancelled {
                    try? await Task.sleep(for: TMDBArtworkRetry.delay)
                    guard !Task.isCancelled else { return }
                    still = await stillLookup(seriesID: seriesID, season: seasonNumber, episode: episodeNumber)
                }
                guard !Task.isCancelled else { return }
                if case .found(let path) = still { episodeStillPath = path }
                loadedIdentity = identity
                return
            }
            guard let kind, let id = await service.tmdbID(for: item) else {
                if !Task.isCancelled { loadedIdentity = identity }
                return
            }
            guard !Task.isCancelled else { return }
            var resolved = await TMDBArtworkCatalog.shared.paths(kind: kind, id: id)
            if resolved == nil, !Task.isCancelled {
                try? await Task.sleep(for: TMDBArtworkRetry.delay)
                guard !Task.isCancelled else { return }
                resolved = await TMDBArtworkCatalog.shared.paths(kind: kind, id: id)
            }
            guard !Task.isCancelled else { return }
            if let resolved { paths = resolved }
            loadedIdentity = identity
        }
    }

    /// The parent series' TMDB ID comes from one cached server lookup per series, and the still
    /// from one TMDB request per season, shared by every episode card on screen.
    private func stillLookup(seriesID: String, season: Int, episode: Int) async -> TMDBArtworkCatalog.StillLookup {
        guard let seriesTMDBID = await service.seriesTMDBID(for: seriesID) else { return .failed }
        return await TMDBArtworkCatalog.shared.episodeStillLookup(
            seriesID: seriesTMDBID, seasonNumber: season, episodeNumber: episode)
    }
}

/// The details hero for TMDB artwork: a small blurred image appears first, then cross-fades to
/// the sharp one. Library and discovery details both render through `DetailHeroComposition`.
struct TrendingHeroView: View {
    let backdropPath: String?
    let posterPath: String?
    var topInset: CGFloat = 0
    @State private var placeholder: UIImage?
    @State private var sharp: UIImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let sharpURL = TMDBImage.url(path: backdropPath, size: .backdropOriginal)
            ?? TMDBImage.url(path: posterPath, size: .posterLarge)
        let placeholderURL = TMDBImage.url(path: backdropPath, size: .backdropSmall)
            ?? TMDBImage.url(path: posterPath, size: .posterSmall)
        GeometryReader { geometry in
            let pixelWidth = TMDBImage.renderedPixelWidth(width: geometry.size.width,
                                                          height: geometry.size.height,
                                                          scale: displayScale)
            let sharpPixelWidth = min(TMDBImage.Size.backdropOriginal.maxPixel, pixelWidth)
            DetailHeroComposition(sharp: sharp, placeholder: placeholder, size: geometry.size, topInset: topInset)
                .task(id: sharpURL.map { TMDBImageRequestKey(url: $0, maxPixel: sharpPixelWidth) }) {
                    if let sharpURL, let cached = TMDBImageLoader.shared.cached(sharpURL, maxPixel: sharpPixelWidth) {
                        sharp = cached; return
                    }
                    if let placeholderURL, placeholderURL != sharpURL {
                        let small = await TMDBImageLoader.shared.image(for: placeholderURL, maxPixel: 300)
                        guard !Task.isCancelled else { return }
                        placeholder = small
                    }
                    guard let sharpURL else { return }
                    let big = await TMDBImageLoader.shared.image(for: sharpURL, maxPixel: sharpPixelWidth)
                    guard !Task.isCancelled else { return }
                    withAnimation(reduceMotion ? nil : KyroTheme.Motion.artworkFade) { sharp = big }
                }
        }
        .accessibilityHidden(true)
    }
}

/// The one hero composition: a blurred copy of the artwork fills the whole hero, and the sharp
/// artwork sits on top at `TMDBHeroLayout.artworkFrame`, fading into the blur toward the title.
/// The image keeps its aspect ratio; landscape art is cropped only within the layout's bound.
struct DetailHeroComposition: View {
    let sharp: UIImage?
    let placeholder: UIImage?
    let size: CGSize
    let topInset: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [KyroTheme.burgundy.opacity(0.65), KyroTheme.background],
                           startPoint: .top, endPoint: .bottom)
            if let fill = sharp ?? placeholder {
                Image(uiImage: fill).resizable().scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .blur(radius: 28).scaleEffect(1.15)
                    .overlay(KyroTheme.background.opacity(0.3))
            }
            if let sharp, sharp.size.width > 0, sharp.size.height > 0 {
                let aspect = sharp.size.width / sharp.size.height
                let frame = TMDBHeroLayout.artworkFrame(imageAspect: aspect, container: size, topInset: topInset)
                if aspect >= 1 {
                    Image(uiImage: sharp).resizable().scaledToFill()
                        .frame(width: frame.width, height: frame.height)
                        .clipped()
                        .mask(LinearGradient(stops: [.init(color: .black, location: 0),
                                                     .init(color: .black, location: 0.6),
                                                     .init(color: .clear, location: 1)],
                                             startPoint: .top, endPoint: .bottom))
                        .transition(.opacity)
                } else {
                    Image(uiImage: sharp).resizable().scaledToFit()
                        .frame(width: frame.width, height: frame.height)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
                        .offset(x: frame.minX, y: frame.minY)
                        .transition(.opacity)
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }
}
