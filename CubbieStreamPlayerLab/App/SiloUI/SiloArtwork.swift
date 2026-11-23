import SwiftUI
import UIKit

// Adapted from Silo (AGPL-3.0-or-later), Copyright (C) 2026 Silo Media L.L.C. and contributors.
// Donor: jmargocubs/Kyro @ ae62d49f8ecb7d4cd4f8ba7a76d98e15b46bf0ca
//   iosApp/iosApp/Components/Images/AsyncImageView.swift   (placeholderStyle .artwork: elevated fill +
//                                                         media-type symbol, fade-in on arrival)
//   iosApp/iosApp/Components/Images/DefaultArtwork.swift   (placeholder symbol per media type)
//   iosApp/iosApp/Screens/Home/Feed/HomeFeedKit.swift      (HomeStillCard.art: backdrop, else poster)
// Modified for Kyro X (2026-11-23): Silo's thumbhash/URL-string image pipeline is replaced by Kyro X's
// own loaders — `ArtworkDecoding` (authenticated server artwork via `LibraryService`), the TMDB
// artwork catalog, and a small public-URL loader for IPTV VOD. Candidate order lives in the
// provider-neutral `SiloArtworkPlan` (Domain/SiloArtworkPlan.swift).

/// Where artwork bytes come from. Server artwork is always fetched through the signed-in
/// `LibraryService` (which attaches credentials and scopes caches to the session); IPTV VOD artwork is
/// a plain public URL and never goes near the media-server pipeline.
@MainActor
enum SiloArtworkLoader {
    case library(LibraryService)
    case publicURL
    case homeProvider(UnifiedLibraryRuntime, UnifiedProviderID)

    static func home(_ runtime: UnifiedLibraryRuntime, item: UnifiedLibraryItem) -> Self {
        guard let provider = runtime.displayAvailability(for: item)?.providerID else { return .publicURL }
        return provider.rawValue.hasPrefix("xtream:") ? .publicURL : .homeProvider(runtime, provider)
    }

    var scope: String {
        switch self {
        case .library(let service): service.artworkScope
        case .publicURL: "public"
        case .homeProvider(let runtime, let provider): "home|\(provider.rawValue)|\(runtime.catalogGeneration)"
        }
    }

    var service: LibraryService? {
        if case .library(let service) = self { return service }
        return nil
    }

    func image(at url: URL, width: CGFloat) async -> UIImage? {
        switch self {
        case .library(let service):
            await ArtworkDecoding.image(at: url, service: service, targetPixelWidth: width)
        case .publicURL:
            await SiloPublicImageLoader.shared.image(at: url, maxPixel: width)
        case .homeProvider(let runtime, let provider):
            if let data = await runtime.homeArtworkData(at: url, providerID: provider), !Task.isCancelled {
                await Task.detached(priority: .userInitiated) {
                    ArtworkDecoding.decode(data: data, targetPixelWidth: Int(width))
                }.value
            } else { nil }
        }
    }
}

/// Silo's artwork placeholder: an elevated fill with a faint media-type mark.
struct SiloArtworkPlaceholder: View {
    var symbol: String?
    var body: some View {
        SiloColor.surfaceElevated
            .overlay {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 26, weight: .regular))
                        .foregroundStyle(SiloColor.onSurface.opacity(0.22))
                }
            }
            .accessibilityHidden(true)
    }
}

/// Loads the first candidate URL that yields an image. While loading it shows a quiet fill; once
/// every candidate has failed it shows `placeholderSymbol`.
struct SiloURLArtwork: View {
    let candidates: [URL]
    let loader: SiloArtworkLoader
    var targetPixelWidth: CGFloat = 480
    var placeholderSymbol: String? = nil
    var contentMode: ContentMode = .fill

    @State private var image: UIImage?
    @State private var loadedIdentity: String?
    @State private var settledIdentity: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var identity: String {
        loader.scope + "|" + candidates.map(\.absoluteString).joined(separator: "|") + "|\(Int(targetPixelWidth))"
    }

    /// A decoded server image already in memory renders on the first frame, so recycled cells
    /// never flash a placeholder.
    private var cachedFirst: UIImage? {
        guard let service = loader.service, let first = candidates.first else { return nil }
        return ArtworkDecoding.cachedImage(for: ArtworkDecoding.requestKey(at: first, service: service,
                                                                          targetPixelWidth: targetPixelWidth))
    }

    var body: some View {
        ZStack {
            if let shown = loadedIdentity == identity ? image : cachedFirst {
                Image(uiImage: shown).resizable().aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
            } else {
                SiloArtworkPlaceholder(symbol: settledIdentity == identity ? placeholderSymbol : nil)
            }
        }
        .clipped()
        .task(id: identity) {
            if loadedIdentity != identity { image = nil }
            for url in candidates {
                let loaded = await loader.image(at: url, width: targetPixelWidth)
                guard !Task.isCancelled else { return }
                if let loaded {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: SiloMetrics.slowDuration)) {
                        image = loaded
                        loadedIdentity = identity
                    }
                    return
                }
            }
            settledIdentity = identity
        }
    }
}

/// Movie and series artwork for Silo cards and heroes: TMDB artwork first (Kyro X's established,
/// prefetched source), then the server's own images, then the placeholder. Episodes use the
/// server's own still, then the parent series' artwork (see `SiloArtworkPlan`).
struct SiloItemArtwork: View {
    let item: MediaItem
    let loader: SiloArtworkLoader
    var style: SiloArtworkStyle = .poster
    var targetPixelWidth: CGFloat = 480
    /// Wide artwork of the parent series, used when an episode has no still of its own.
    var seriesFallback: [URL] = []

    @State private var tmdbPath: String?
    @State private var settledIdentity: String?

    private var identity: String { "\(loader.scope)|\(item.kind.rawValue)|\(item.id)|\(style)" }
    private var tmdbKind: TrendingKind? {
        switch item.kind { case .movie: .movie; case .series: .tv; default: nil }
    }
    // Xtream-only libraries have no authenticated media-server artwork service, but their
    // catalog can still carry an exact TMDB ID. Do not depend on the active server for it.
    private var usesTMDB: Bool { tmdbKind != nil && (item.tmdbID != nil || loader.service != nil) }

    var body: some View {
        Group {
            if usesTMDB, settledIdentity == identity, let tmdbPath {
                TMDBImageView(path: tmdbPath, size: style.tmdbSize,
                              targetPixelWidth: targetPixelWidth, cornerRadius: 0)
            } else if !usesTMDB || settledIdentity == identity {
                SiloURLArtwork(candidates: SiloArtworkPlan.candidates(for: item, style: style, seriesFallback: seriesFallback),
                               loader: loader, targetPixelWidth: targetPixelWidth,
                               placeholderSymbol: SiloArtworkPlan.placeholderSymbol(for: item.kind))
            } else {
                SiloArtworkPlaceholder(symbol: nil)
            }
        }
        .task(id: identity) {
            guard usesTMDB, let tmdbKind else { return }
            if settledIdentity != identity { tmdbPath = nil }
            let id: Int?
            if let exact = item.tmdbID, exact > 0 { id = exact }
            else if let service = loader.service { id = await service.tmdbID(for: item) }
            else { id = nil }
            guard let id else {
                guard !Task.isCancelled else { return }
                tmdbPath = nil; settledIdentity = identity; return
            }
            var paths = await TMDBArtworkCatalog.shared.paths(kind: tmdbKind, id: id)
            if paths == nil, !Task.isCancelled {
                try? await Task.sleep(for: TMDBArtworkRetry.delay)
                guard !Task.isCancelled else { return }
                paths = await TMDBArtworkCatalog.shared.paths(kind: tmdbKind, id: id)
            }
            guard !Task.isCancelled else { return }
            tmdbPath = style == .poster ? paths?.posterPath : paths?.backdropPath
            settledIdentity = identity
        }
    }
}

extension SiloArtworkStyle {
    var tmdbSize: TMDBImage.Size {
        switch self {
        case .poster: .posterGrid
        case .still: .backdrop
        case .hero: .backdropOriginal
        }
    }
}

/// Downsampling loader for public (non-server) artwork such as IPTV VOD posters.
@MainActor
final class SiloPublicImageLoader {
    static let shared = SiloPublicImageLoader()
    private let cache = NSCache<NSString, UIImage>()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]

    init() { cache.totalCostLimit = 24 * 1024 * 1024 }

    func image(at url: URL, maxPixel: CGFloat) async -> UIImage? {
        guard url.scheme == "https" || url.scheme == "http" else { return nil }
        let key = "\(url.absoluteString)|\(Int(maxPixel))"
        if let cached = cache.object(forKey: key as NSString) { return cached }
        if let running = inFlight[key] { return await running.value }
        let task = Task<UIImage?, Never> {
            var request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 20)
            request.setValue("image/*", forHTTPHeaderField: "Accept")
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true else { return nil }
            return await Task.detached(priority: .userInitiated) {
                guard let image = UIImage(data: data) else { return nil as UIImage? }
                let scale = min(1, maxPixel / max(image.size.width * image.scale, 1))
                guard scale < 1 else { return image }
                let size = CGSize(width: image.size.width * image.scale * scale,
                                  height: image.size.height * image.scale * scale)
                return image.preparingThumbnail(of: size) ?? image
            }.value
        }
        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil
        if let result {
            let cost = Int(result.size.width * result.size.height * result.scale * result.scale * 4)
            cache.setObject(result, forKey: key as NSString, cost: cost)
        }
        return result
    }
}
