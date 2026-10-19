import SwiftUI
import UIKit

struct MediaDetailView: View {
    let item: MediaItem
    let service: LibraryService
    var requiredSessionScope: String? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(PlaybackCoordinator.self) private var playback
    @State private var seasons: [MediaItem] = []
    @State private var episodes: [MediaItem] = []
    @State private var selectedSeasonID: String?
    @State private var isLoadingEpisodes = false
    @State private var isPreparingPlayback = false
    @State private var detailError: String?
    @State private var nextEpisode: MediaItem?

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    hero(width: geometry.size.width, topInset: geometry.safeAreaInsets.top)
                    VStack(alignment: .leading, spacing: 24) {
                        synopsis
                        metadata
                        castSection
                        if item.kind == .series, let next = nextEpisode ?? service.nextUpEpisode(for: item) {
                            nextEpisodeCard(next)
                        }
                        if item.kind == .series { episodeSection }
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, 22)
                    .padding(.bottom, 36)
                }
            }
            .scrollIndicators(.hidden)
            .ignoresSafeArea(edges: .top)
            .overlay(alignment: .topLeading) {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(KyroTheme.textPrimary)
                        .frame(width: 42, height: 42)
                        .background(KyroTheme.background.opacity(0.55), in: Circle())
                }
                .accessibilityLabel("Back")
                .padding(.leading, 18)
                .padding(.top, geometry.safeAreaInsets.top + 10)
            }
        }
        .background(KyroTheme.background)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: item.id) {
            if item.kind == .series {
                async let next = service.fetchNextUpEpisode(for: item)
                await loadSeasons()
                nextEpisode = try? await next
            }
        }
    }

    private func hero(width: CGFloat, topInset: CGFloat) -> some View {
        let height = max(470, min(560, width * 1.18)) + topInset
        return ZStack(alignment: .bottomLeading) {
            HeroArtworkView(item: item, service: service)
                .frame(width: width, height: height)
                .clipped()
            LinearGradient(
                stops: [.init(color: KyroTheme.background.opacity(0.06), location: 0),
                        .init(color: KyroTheme.background.opacity(0.08), location: 0.38),
                        .init(color: KyroTheme.background.opacity(0.72), location: 0.72),
                        .init(color: KyroTheme.background, location: 1)],
                startPoint: .top, endPoint: .bottom
            )
            VStack(alignment: .leading, spacing: 12) {
                Text(item.title)
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .tracking(-0.6)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    if let year = item.year { Text(String(year)) }
                    if let minutes = item.runtimeMinutes { Text("\(minutes) min") }
                    if item.kind == .series { Text("TV Series") }
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(KyroTheme.textSecondary)
                if !item.genres.isEmpty {
                    Text(item.genres.prefix(3).joined(separator: "  ·  "))
                        .font(.subheadline)
                        .foregroundStyle(KyroTheme.textSecondary)
                        .lineLimit(2)
                }
                if item.kind == .movie || item.kind == .episode || !episodes.isEmpty || nextEpisode != nil || service.nextUpEpisode(for: item) != nil {
                    Button {
                        let playable = item.kind == .series
                            ? (nextEpisode ?? service.nextUpEpisode(for: item) ?? episodes.first(where: { !$0.isPlayed }) ?? episodes[0])
                            : item
                        Task { await startPlayback(playable) }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: isPreparingPlayback ? "hourglass" : "play.fill")
                                .font(.headline.weight(.bold))
                            Text(isPreparingPlayback ? "Preparing…" : item.kind == .movie ? "Play Movie" : "Play Episode")
                                .font(.headline.weight(.semibold))
                        }
                        .foregroundStyle(KyroTheme.textPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 54)
                        .background(KyroTheme.accent, in: Capsule())
                    }
                    .disabled(isPreparingPlayback)
                    .padding(.top, 8)
                }
                if let detailError {
                    Text(detailError)
                        .font(.caption)
                        .foregroundStyle(KyroTheme.textPrimary)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.red.opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
                }
            }
            .foregroundStyle(KyroTheme.textPrimary)
            .padding(.horizontal, 22)
            .padding(.bottom, 28)
        }
        .frame(width: width, height: height)
    }

    private var synopsis: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("About").font(.title3.weight(.bold))
            Text(item.overview?.isEmpty == false ? item.overview! : "No synopsis available.")
                .font(.body)
                .foregroundStyle(KyroTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let year = item.year {
                Text("Released \(year)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(KyroTheme.textSecondary)
            }
        }
    }

    private var metadata: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Details").font(.title3.weight(.bold))
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: 14) {
                detailValue("Year", item.year.map(String.init))
                detailValue("Rating", item.rating.map { String(format: "%.1f / 10", $0) })
                detailValue("Runtime", item.runtimeMinutes.map { "\($0) min" })
                detailValue("Genres", item.genres.isEmpty ? nil : item.genres.prefix(2).joined(separator: " · "))
            }
        }
    }

    @ViewBuilder private func detailValue(_ label: String, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Text(label.uppercased()).font(.caption2.weight(.bold)).foregroundStyle(KyroTheme.textSecondary)
                Text(value).font(.subheadline.weight(.medium)).foregroundStyle(KyroTheme.textPrimary)
            }
        }
    }

    @ViewBuilder private var castSection: some View {
        if !item.cast.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Cast").font(.title3.weight(.bold))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(item.cast) { member in
                            VStack(alignment: .leading, spacing: 6) {
                                ArtworkView(item: MediaItem(id: member.id, title: member.name, subtitle: "", kind: .movie, imageURL: member.imageURL, accent: "purple"), service: service)
                                    .frame(width: 82, height: 108).clipped()
                                Text(member.name).font(.caption.weight(.semibold)).lineLimit(2)
                                if let role = member.role { Text(role).font(.caption2).foregroundStyle(KyroTheme.textSecondary).lineLimit(1) }
                            }
                            .frame(width: 82, alignment: .leading)
                        }
                    }
                }
            }
        }
    }

    private func nextEpisodeCard(_ episode: MediaItem) -> some View {
        Button { Task { await startPlayback(episode) } } label: {
            HStack(spacing: 14) {
                ArtworkView(item: episode, service: service, wide: true, targetPixelWidth: 240)
                    .frame(width: 112, height: 72).clipped()
                VStack(alignment: .leading, spacing: 5) {
                    Text("NEXT EPISODE").font(.caption.bold()).tracking(1).foregroundStyle(KyroTheme.highlight)
                    Text(episode.title).font(.subheadline.bold()).lineLimit(2)
                    Text(episode.subtitle).font(.caption).foregroundStyle(KyroTheme.textSecondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "play.fill").foregroundStyle(KyroTheme.textPrimary)
            }
            .padding(12)
            .background(KyroTheme.surface.opacity(0.4), in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    private var episodeSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Episodes").font(.title3.weight(.bold))
                Spacer()
                if seasons.count > 1 {
                    Menu {
                        ForEach(seasons) { season in
                            Button(season.title) { Task { await loadEpisodes(for: season) } }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(seasons.first(where: { $0.id == selectedSeasonID })?.title ?? "Season")
                            Image(systemName: "chevron.down").font(.caption.weight(.bold))
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(KyroTheme.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(KyroTheme.surface, in: Capsule())
                    }
                }
            }
            if isLoadingEpisodes {
                ProgressView("Loading episodes…").tint(KyroTheme.textPrimary)
            } else if episodes.isEmpty {
                Text("No episodes available.").foregroundStyle(KyroTheme.textSecondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(episodes) { episode in
                            Button { Task { await startPlayback(episode) } } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    ArtworkView(item: episode, service: service, wide: true, targetPixelWidth: 440)
                                        .frame(width: 220, height: 124)
                                        .clipped()
                                    Text(episode.subtitle).font(.caption.weight(.medium)).foregroundStyle(KyroTheme.textSecondary)
                                    HStack {
                                        Text(episode.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                                        if episode.isPlayed { Image(systemName: "checkmark.circle.fill").foregroundStyle(KyroTheme.highlight) }
                                    }
                                    if let overview = episode.overview, !overview.isEmpty {
                                        Text(overview)
                                            .font(.caption)
                                            .foregroundStyle(KyroTheme.textSecondary)
                                            .lineLimit(3)
                                    }
                                }
                                .frame(width: 220, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .contentMargins(.trailing, 22)
            }
        }
    }

    @MainActor private func loadSeasons() async {
        isLoadingEpisodes = true
        defer { isLoadingEpisodes = false }
        do {
            seasons = try await service.seasons(for: item)
            if let first = seasons.first { await loadEpisodes(for: first) }
        } catch { detailError = error.localizedDescription }
    }

    @MainActor private func loadEpisodes(for season: MediaItem) async {
        selectedSeasonID = season.id
        isLoadingEpisodes = true
        defer { isLoadingEpisodes = false }
        do { episodes = try await service.episodes(for: item, season: season) }
        catch { detailError = error.localizedDescription; episodes = [] }
    }

    @MainActor private func startPlayback(_ playableItem: MediaItem) async {
        guard requiredSessionScope == nil || requiredSessionScope == service.artworkScope else { return }
        if playback.isCurrent(itemID: playableItem.id) {
            playback.expand()
            return
        }
        isPreparingPlayback = true
        detailError = nil
        defer { isPreparingPlayback = false }
        do {
            let source = try await service.playbackSource(for: playableItem)
            guard requiredSessionScope == nil || requiredSessionScope == service.artworkScope else { return }
            playback.start(source: source, itemID: playableItem.id, title: playableItem.title, item: playableItem)
        }
        catch { detailError = error.localizedDescription }
    }
}

private struct HeroArtworkView: View {
    let item: MediaItem
    let service: LibraryService
    @State private var image: UIImage?
    @State private var loadedKey: ArtworkRequestKey?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct HeroRequest: Hashable {
        let backdrop: ArtworkRequestKey?
        let poster: ArtworkRequestKey?
    }

    var body: some View {
        let request = HeroRequest(
            backdrop: ArtworkDecoding.requestKey(at: item.backdropURL, service: service, targetPixelWidth: 1200),
            poster: ArtworkDecoding.requestKey(at: ArtworkPriority.preferred(wide: false, for: item),
                                               service: service, targetPixelWidth: ArtworkPriority.posterPixelWidth))
        let cachedBackdrop = ArtworkDecoding.cachedImage(for: request.backdrop)
        let cachedPoster = ArtworkDecoding.cachedImage(for: request.poster)
        let visibleImage = cachedBackdrop ?? cachedPoster ??
            (loadedKey != nil && (loadedKey == request.backdrop || loadedKey == request.poster) ? image : nil)
        let isPosterFallback = request.poster != request.backdrop && cachedBackdrop == nil &&
            (cachedPoster != nil || (loadedKey == request.poster && image != nil))
        GeometryReader { geometry in
            ZStack {
                LinearGradient(colors: [KyroTheme.burgundy.opacity(0.65), KyroTheme.background], startPoint: .top, endPoint: .bottom)
                if let visibleImage {
                    // The id makes a poster-to-backdrop swap a cross-fade. The
                    // fade only runs when the task animates a download below.
                    Image(uiImage: visibleImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .blur(radius: isPosterFallback ? 24 : 0)
                        .scaleEffect(isPosterFallback ? 1.12 : 1)
                        .id(ObjectIdentifier(visibleImage))
                        .transition(.opacity)
                } else {
                    Image(systemName: item.kind.icon)
                        .font(.system(size: 70))
                        .foregroundStyle(KyroTheme.textSecondary.opacity(0.3))
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .task(id: request) {
#if DEBUG || ARTWORK_DIAGNOSTICS
            let startedAt = ProcessInfo.processInfo.systemUptime
            logHero("hero-start", "backdrop=\(request.backdrop == nil ? "none" : "yes") poster=\(request.poster == nil ? "none" : "yes")")
#endif
            if let backdropKey = request.backdrop {
                if let cached = ArtworkDecoding.cachedImage(for: backdropKey) {
#if DEBUG || ARTWORK_DIAGNOSTICS
                    logHero("hero-success", "source=cache stage=backdrop \(heroDetail(backdropKey)) ms=0")
#endif
                    image = cached; loadedKey = backdropKey
                    return
                }
#if DEBUG || ARTWORK_DIAGNOSTICS
                logHero("hero-wait", "stage=backdrop \(heroDetail(backdropKey)) raw=\(service.artworkAvailability(for: backdropKey.url))")
#endif
                if let backdrop = await ArtworkDecoding.image(for: backdropKey, service: service),
                   !Task.isCancelled {
#if DEBUG || ARTWORK_DIAGNOSTICS
                    logHero("hero-success", "source=download stage=backdrop \(heroDetail(backdropKey)) ms=\(ArtworkDiagnostics.milliseconds(since: startedAt))")
#endif
                    reveal { image = backdrop; loadedKey = backdropKey }
                    return
                }
                guard !Task.isCancelled else {
#if DEBUG || ARTWORK_DIAGNOSTICS
                    logHero("hero-cancelled", "stage=backdrop \(heroDetail(backdropKey)) ms=\(ArtworkDiagnostics.milliseconds(since: startedAt))")
#endif
                    return
                }
            }
            guard let posterKey = request.poster, posterKey != request.backdrop else {
#if DEBUG || ARTWORK_DIAGNOSTICS
                logHero("hero-missing", "reason=\(request.backdrop == nil ? "no-urls" : "backdrop-failed-no-poster") ms=\(ArtworkDiagnostics.milliseconds(since: startedAt))")
#endif
                return
            }
            if let cached = ArtworkDecoding.cachedImage(for: posterKey) {
#if DEBUG || ARTWORK_DIAGNOSTICS
                logHero("hero-success", "source=cache stage=poster after=\(request.backdrop == nil ? "no-backdrop" : "backdrop-failed") \(heroDetail(posterKey)) ms=\(ArtworkDiagnostics.milliseconds(since: startedAt))")
#endif
                image = cached; loadedKey = posterKey
                return
            }
#if DEBUG || ARTWORK_DIAGNOSTICS
            logHero("hero-fallback", "to=poster after=\(request.backdrop == nil ? "no-backdrop" : "backdrop-failed") \(heroDetail(posterKey)) raw=\(service.artworkAvailability(for: posterKey.url)) ms=\(ArtworkDiagnostics.milliseconds(since: startedAt))")
#endif
            let poster = await ArtworkDecoding.image(for: posterKey, service: service)
            guard !Task.isCancelled else {
#if DEBUG || ARTWORK_DIAGNOSTICS
                logHero("hero-cancelled", "stage=poster \(heroDetail(posterKey)) ms=\(ArtworkDiagnostics.milliseconds(since: startedAt))")
#endif
                return
            }
            guard let poster else {
#if DEBUG || ARTWORK_DIAGNOSTICS
                logHero("hero-missing", "reason=poster-failed \(heroDetail(posterKey)) ms=\(ArtworkDiagnostics.milliseconds(since: startedAt))")
#endif
                return
            }
#if DEBUG || ARTWORK_DIAGNOSTICS
            logHero("hero-success", "source=download stage=poster after=\(request.backdrop == nil ? "no-backdrop" : "backdrop-failed") \(heroDetail(posterKey)) ms=\(ArtworkDiagnostics.milliseconds(since: startedAt))")
#endif
            reveal { image = poster; loadedKey = posterKey }
        }
    }

    /// Newly downloaded artwork fades in; Reduce Motion and cache hits do not.
    private func reveal(_ update: () -> Void) {
        let fade = ArtworkReveal.fades(isNewDownload: true, reduceMotion: reduceMotion)
        withAnimation(fade ? KyroTheme.Motion.artworkFade : nil, update)
    }

#if DEBUG || ARTWORK_DIAGNOSTICS
    private func logHero(_ event: String, _ detail: String) {
        let has = ArtworkDiagnostics.availableArt(primary: item.imageURL != nil, thumb: item.thumbURL != nil,
                                                  backdrop: item.backdropURL != nil)
        ArtworkDiagnostics.record("\(event) media=\(ArtworkDiagnostics.media(item.id)) kind=\(item.kind.rawValue) has=\(has) \(detail)")
    }

    private func heroDetail(_ key: ArtworkRequestKey) -> String {
        "asset=\(ArtworkDiagnostics.asset(key.url)) art=\(ArtworkDiagnostics.kind(key.url)) width=\(key.pixelWidth)"
    }
#endif
}
