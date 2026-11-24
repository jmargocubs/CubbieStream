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
    case publicAccount(String)
    case homeProvider(UnifiedLibraryRuntime, UnifiedProviderID, permitsSnapshotCache: Bool)
    case unavailable

    static func home(_ runtime: UnifiedLibraryRuntime, item: UnifiedLibraryItem,
                     snapshotNativeProvider: UnifiedProviderID?) -> Self {
        guard let provider = runtime.displayAvailability(for: item)?.providerID else { return .unavailable }
        return .homeProvider(runtime, provider, permitsSnapshotCache: provider == snapshotNativeProvider)
    }

    static func unified(_ runtime: UnifiedLibraryRuntime, providerID: UnifiedProviderID?,
                        expectedScope: String? = nil) -> Self {
        guard let providerID else { return .unavailable }
        if let expectedScope, runtime.homeArtworkScope(for: providerID) != expectedScope { return .unavailable }
        return .homeProvider(runtime, providerID, permitsSnapshotCache: false)
    }

    var scope: String {
        switch self {
        case .library(let service): service.artworkAccountScope
        case .publicURL: "public"
        case .publicAccount(let id): id
        case .homeProvider(let runtime, let provider, let permitsSnapshotCache):
            permitsSnapshotCache ? provider.rawValue : runtime.homeArtworkScope(for: provider)
        case .unavailable: "unavailable"
        }
    }

    func scoped(to item: MediaItem) -> Self {
        guard case .publicURL = self, let vod = IPTVVODItemID.parse(item.id) else { return self }
        return .publicAccount(UnifiedProviderMapping.iptvID(providerID: vod.providerID).rawValue)
    }

    var service: LibraryService? {
        if case .library(let service) = self { return service }
        return nil
    }

    func key(at url: URL, width: CGFloat) -> ArtworkRequestKey? {
        let pixels = ArtworkDecoding.pixelWidth(width)
        switch self {
        case .unavailable:
            return nil
        case .library(let service):
            return ArtworkDecoding.requestKey(at: url, service: service, targetPixelWidth: width)
        case .publicURL, .publicAccount:
            return ArtworkRequestKey(scope: scope, url: url, pixelWidth: pixels)
        case .homeProvider(let runtime, let provider, let permitsSnapshotCache):
            if provider.rawValue.hasPrefix("xtream:") {
                return ArtworkRequestKey(scope: scope, url: url, pixelWidth: pixels)
            }
            let width = ArtworkDecoding.cardPixelWidth(width)
            if permitsSnapshotCache, ArtworkRequestKey.cachedSiloAsset(url) != nil {
                return ArtworkRequestKey(scope: provider.rawValue, url: url, pixelWidth: width)
            }
            return runtime.homeArtworkKey(at: url, providerID: provider, pixelWidth: width)
        }
    }

    func image(for key: ArtworkRequestKey, lane: ArtworkFetchLane = ArtworkFetchLane(visible: true)) async -> UIImage? {
        switch self {
        case .unavailable:
            return nil
        case .library(let service):
            return await ArtworkDecoding.image(for: key, service: service, lane: lane)
        case .publicURL, .publicAccount:
            return await ArtworkDecoding.publicImage(for: key, lane: lane)
        case .homeProvider(let runtime, let provider, let permitsSnapshotCache):
            if permitsSnapshotCache, ArtworkRequestKey.cachedSiloAsset(key.url) != nil, key.scope == provider.rawValue {
                return await ArtworkDecoding.image(for: key, lane: lane) { _ in nil }
            }
            if provider.rawValue.hasPrefix("xtream:") { return await ArtworkDecoding.publicImage(for: key, lane: lane) }
            let result = await ArtworkDecoding.image(for: key, lane: lane) {
                await runtime.homeArtworkData(at: $0, providerID: provider, scope: key.scope)
            }
            return runtime.homeArtworkScope(for: provider) == key.scope ? result : nil
        }
    }

    func warm(_ item: MediaItem, style: SiloArtworkStyle, width: CGFloat) async {
        guard let url = SiloArtworkPlan.candidates(for: item, style: style).first,
              let key = scoped(to: item).key(at: url, width: width),
              ArtworkDecoding.cachedVariant(for: key)?.sufficient != true,
              await ArtworkPrefetchBudget.shared.acquire() else { return }
        _ = await scoped(to: item).image(for: key, lane: ArtworkFetchLane(visible: false))
        await ArtworkPrefetchBudget.shared.release()
    }

    func image(at url: URL, width: CGFloat) async -> UIImage? {
        guard let key = key(at: url, width: width) else { return nil }
        return await image(for: key)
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
    var retentionID: String? = nil

    @State private var image: UIImage?
    @State private var loadedKey: ArtworkRequestKey?
    @State private var decodedKey: ArtworkRequestKey?
    @State private var loadedMedia: String?
    @State private var settledKeys: [ArtworkRequestKey]?
    @State private var visibleKey: ArtworkRequestKey?
    @State private var isVisible = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Remember which decoded asset was painted, not the bitmap itself. Recreated
    // cells can reuse it without creating a second image cache or bypassing eviction.
    private final class PresentedKey {
        let key: ArtworkRequestKey
        init(_ key: ArtworkRequestKey) { self.key = key }
    }
    private static let presentations: NSCache<NSString, PresentedKey> = {
        let cache = NSCache<NSString, PresentedKey>()
        cache.countLimit = 800
        return cache
    }()

    var body: some View {
        let keys = candidates.compactMap { loader.key(at: $0, width: targetPixelWidth) }
        let request = ArtworkPresentationIdentity(media: retentionID, candidates: keys)
        let retained = loadedKey.flatMap { key in
            request.retains(key, for: loadedMedia) ? image.map { (decodedKey ?? key, $0) } : nil
        }
        let cached = keys.lazy.compactMap { key in
            ArtworkDecoding.cachedVariant(for: key).map { ($0.key, $0.image) }
        }.first
        let previous = retentionID.flatMap { Self.presentations.object(forKey: $0 as NSString)?.key }
            .flatMap { request.retains($0, for: retentionID) ? ArtworkDecoding.cachedVariant(for: $0) : nil }
        // Favor the current primary once it is decoded, otherwise hold the last
        // paint until the task confirms a replacement (not merely another URL).
        let primary = keys.first.flatMap { key in cached?.0.sourceID == key.sourceID ? cached : nil }
        let shown = primary ?? retained ?? previous.map { ($0.key, $0.image) } ?? cached
        ZStack {
            if let shown {
                Image(uiImage: shown.1).resizable().aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
            } else {
                SiloArtworkPlaceholder(symbol: settledKeys == keys ? placeholderSymbol : nil)
            }
        }
        .clipped()
        .onAppear {
            isVisible = true
            if let key = shown?.0 { ArtworkDecoding.retainVisible(key); visibleKey = key }
        }
        .onDisappear {
            isVisible = false
            if let key = visibleKey { ArtworkDecoding.releaseVisible(key) }
            visibleKey = nil
        }
        .onChange(of: shown?.0, initial: true) { _, presented in
            if isVisible, visibleKey != presented {
                if let key = visibleKey { ArtworkDecoding.releaseVisible(key) }
                if let presented { ArtworkDecoding.retainVisible(presented) }
                visibleKey = presented
            }
            if let retentionID, let presented {
                Self.presentations.setObject(PresentedKey(presented), forKey: retentionID as NSString)
            }
        }
#if DEBUG || ARTWORK_DIAGNOSTICS
        .onChange(of: shown?.0, initial: true) { _, presented in
            ArtworkDiagnostics.recordFlash("silo-present media=\(ArtworkDiagnostics.token(retentionID ?? "")) asset=\(presented.map { String($0.sourceID.prefix(12)) } ?? "-") width=\(presented?.pixelWidth ?? 0) source=\(retained != nil ? "state" : cached != nil ? "decoded" : "placeholder")")
        }
#endif
        .task(id: request) {
            if let loadedKey, !request.retains(loadedKey, for: loadedMedia) { image = nil; self.loadedKey = nil }
            for key in keys {
                if key == loadedKey, image != nil { return }
                let variant = ArtworkDecoding.cachedVariant(for: key)
                let loaded: UIImage?
                if let variant, variant.sufficient { loaded = variant.image }
                else { loaded = await loader.image(for: key) }
                guard !Task.isCancelled else {
#if DEBUG || ARTWORK_DIAGNOSTICS
                    ArtworkDiagnostics.recordFlash("silo-cancel asset=\(ArtworkDiagnostics.asset(key.url))")
#endif
                    return
                }
                if let loaded {
                    withAnimation(reduceMotion || variant != nil ? nil : .easeOut(duration: SiloMetrics.slowDuration)) {
                        image = loaded
                        loadedKey = key
                        decodedKey = variant?.sufficient == true ? variant?.key : key
                        loadedMedia = retentionID
                    }
                    return
                }
            }
            settledKeys = keys
        }
    }
}

/// Movie and series artwork uses the provider's available images directly. TMDB is only a
/// fallback when the provider supplied no artwork, avoiding a metadata and image request for
/// every visible card. Episodes use the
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

    private var identity: String { "\(loader.scoped(to: item).scope)|\(item.kind.rawValue)|\(item.id)|\(style)" }
    private var lookupID: String { "\(identity)|\(item.tmdbID ?? 0)|\(ArtworkDecoding.pixelWidth(targetPixelWidth))" }
    private var tmdbKind: TrendingKind? {
        switch item.kind { case .movie: .movie; case .series: .tv; default: nil }
    }
    // Xtream-only libraries have no authenticated media-server artwork service, but their
    // catalog can still carry an exact TMDB ID. Do not depend on the active server for it.
    private var usesTMDB: Bool {
        tmdbKind != nil && (item.tmdbID != nil || loader.service != nil)
            && SiloArtworkPlan.candidates(for: item, style: style, seriesFallback: seriesFallback).isEmpty
    }

    var body: some View {
        Group {
            if usesTMDB, settledIdentity == identity, let tmdbPath {
                TMDBImageView(path: tmdbPath, size: style.tmdbSize,
                              targetPixelWidth: targetPixelWidth, cornerRadius: 0)
            } else {
                SiloURLArtwork(candidates: SiloArtworkPlan.candidates(for: item, style: style, seriesFallback: seriesFallback),
                               loader: loader.scoped(to: item), targetPixelWidth: targetPixelWidth,
                               placeholderSymbol: SiloArtworkPlan.placeholderSymbol(for: item.kind),
                               retentionID: identity)
            }
        }
        .task(id: lookupID) {
            guard usesTMDB, let tmdbKind else { return }
            if settledIdentity != identity { tmdbPath = nil }
            let id: Int?
            if let exact = item.tmdbID, exact > 0 { id = exact }
            else if let service = loader.service { id = await service.tmdbID(for: item) }
            else { id = nil }
            guard let id else {
                return
            }
            var paths = await TMDBArtworkCatalog.shared.paths(kind: tmdbKind, id: id)
            if paths == nil, !Task.isCancelled {
                try? await Task.sleep(for: TMDBArtworkRetry.delay)
                guard !Task.isCancelled else { return }
                paths = await TMDBArtworkCatalog.shared.paths(kind: tmdbKind, id: id)
            }
            guard !Task.isCancelled,
                  let path = style == .poster ? paths?.posterPath : paths?.backdropPath,
                  let url = TMDBImage.url(path: path, size: style.tmdbSize),
                  await TMDBImageLoader.shared.image(for: url,
                    maxPixel: min(style.tmdbSize.maxPixel, targetPixelWidth)) != nil,
                  !Task.isCancelled else { return }
            // Switch away from provider artwork only when the replacement is ready.
            tmdbPath = path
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
