import SwiftUI

// Adapted from Silo (AGPL-3.0-or-later), Copyright (C) 2026 Silo Media L.L.C. and contributors.
// Only the "More Like This" header in `RelatedTitlesSection` is donor-derived (jmargocubs/Kyro @ ae62d49,
// iosApp/iosApp/Screens/Detail/Phone/PhoneSimilarRail.swift; modified 2026-11-23).

/// Details for a title from a trending row. It opens at once from TMDB's own metadata; whether the
/// title is on the active server is checked separately and never delays the page. A movie confirmed
/// by exact TMDB ID gets Play here. A confirmed series asks Home to navigate to its library detail.
struct TrendingDetailView: View {
    let title: TrendingTitle
    let service: LibraryService
    let onConfirmedSeries: (MediaItem) -> Void

    @Environment(PlaybackCoordinator.self) private var playback
    @State private var availability: TrendingAvailability
    /// The session the current settled answer was made on, so a recheck never flashes "checking".
    @State private var answeredScope: String?
    @State private var attempt = 0
    @State private var isPreparing = false
    @State private var playError: String?
    @State private var titleCredits = TMDBTitleCredits.empty
    @State private var showsNavigationBar = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(title: TrendingTitle, service: LibraryService, onConfirmedSeries: @escaping (MediaItem) -> Void = { _ in }) {
        self.title = title
        self.service = service
        self.onConfirmedSeries = onConfirmedSeries
        // A title already checked on this session opens directly in its final state, with no
        // loading frame. Otherwise it opens pending and the check runs after the page is on screen.
        let known = service.knownTrendingAvailability(for: title)
        _availability = State(initialValue: known ?? .pending)
        _answeredScope = State(initialValue: known == nil ? nil : service.artworkScope)
    }

    var body: some View {
        trendingContent
        // The trending destination remains stable while checking. Once a series is confirmed,
        // Home replaces the navigation selection with the library item destination.
        // Reruns on a server or account switch (new scope), a library refresh, or a retry, and
        // cancels with the view. A confirmed match on this session stays on screen while it is
        // rechecked; only a definite answer or a new session replaces it.
        .task(id: "\(service.artworkScope)|\(title.id)|\(attempt)|\(service.trendingGeneration)") {
            if TrendingPresentation.needsPendingReset(current: availability, answeredScope: answeredScope,
                                                      currentScope: service.artworkScope) {
                availability = .pending
                answeredScope = nil
            }
            let result = await service.trendingAvailability(for: title,
                                                            origin: AvailabilityCheckOrigin.presentedTitle)
            guard !Task.isCancelled else { return }
            availability = TrendingPresentation.settle(current: availability, result: result,
                                                       currentScope: service.artworkScope)
            switch availability {
            case .available:
                answeredScope = service.artworkScope
                if let destination = HomeNavigation.confirmedSeries(for: title, availability: availability,
                                                                    currentScope: service.artworkScope) {
                    if case .confirmedSeries(let item, _) = destination { onConfirmedSeries(item) }
                }
            case .unavailable: answeredScope = service.artworkScope
            case .pending, .ambiguous, .failed: answeredScope = nil
            }
        }
    }

    private var trendingContent: some View {
        GeometryReader { geometry in
            let heroHeight = TMDBHeroLayout.height(width: geometry.size.width, topInset: geometry.safeAreaInsets.top)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    hero(width: geometry.size.width, topInset: geometry.safeAreaInsets.top)
                    VStack(alignment: .leading, spacing: 24) {
                        availabilitySection
                        synopsis
                        creditSection
                        RelatedTitlesSection(kind: title.kind, tmdbID: title.tmdbID,
                                             title: title.title, service: service)
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, 22)
                    .padding(.bottom, 36)
                }
            }
            .scrollIndicators(.hidden)
            .ignoresSafeArea(edges: .top)
            .kyroBottomClearance()
            .onScrollGeometryChange(for: Bool.self) { scroll in
                DetailNavigationChrome.showsBar(offset: scroll.contentOffset.y + scroll.contentInsets.top,
                                                heroHeight: heroHeight, topInset: geometry.safeAreaInsets.top)
            } action: { _, shows in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { showsNavigationBar = shows }
            }
        }
        .background(KyroTheme.background)
        .navigationTitle(showsNavigationBar ? title.title : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(KyroTheme.background, for: .navigationBar)
        .toolbarBackground(showsNavigationBar ? .visible : .hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .onAppear { TMDBArtworkCatalog.shared.seed(title) }
        .task(id: "\(title.kind.rawValue):\(title.tmdbID)") {
            guard title.tmdbID > 0 else { titleCredits = .empty; return }
            let loaded = await TMDBArtworkCatalog.shared.titleCredits(kind: title.kind, id: title.tmdbID) ?? .empty
            guard !Task.isCancelled else { return }
            titleCredits = loaded
        }
    }

    private func hero(width: CGFloat, topInset: CGFloat) -> some View {
        let height = TMDBHeroLayout.height(width: width, topInset: topInset)
        return ZStack(alignment: .bottomLeading) {
            TrendingHeroView(backdropPath: title.backdropPath, posterPath: title.posterPath,
                             topInset: topInset)
                .frame(width: width, height: height)
                .clipped()
            LinearGradient(
                stops: [.init(color: KyroTheme.background.opacity(0.42), location: 0),
                        .init(color: KyroTheme.background.opacity(0.06), location: 0.2),
                        .init(color: KyroTheme.background.opacity(0.08), location: 0.38),
                        .init(color: KyroTheme.background.opacity(0.72), location: 0.72),
                        .init(color: KyroTheme.background, location: 1)],
                startPoint: .top, endPoint: .bottom
            )
            VStack(alignment: .leading, spacing: 10) {
                Text(title.title)
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .tracking(-0.6)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    if let year = title.year { Text(DetailPresentationPolicy.year(year)) }
                    Text(title.kind == .movie ? "Movie" : "TV Series")
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(KyroTheme.textSecondary)
            }
            .foregroundStyle(KyroTheme.textPrimary)
            .padding(.horizontal, 22)
            .padding(.bottom, 24)
        }
        .frame(width: width, height: height)
    }

    // MARK: Availability

    @ViewBuilder private var availabilitySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch availability {
            case .pending:
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Checking your library…")
                        .font(.subheadline).foregroundStyle(KyroTheme.textSecondary)
                }
                .accessibilityElement(children: .combine)
            case .available(let confirmed):
                Label("In your library", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(KyroTheme.highlight)
                // Only movies reach this screen when confirmed; a confirmed series is shown as the
                // existing series screen instead (see `presentation`).
                if title.kind == .movie {
                    actionButton(isPreparing ? "Preparing…" : "Play Movie",
                                 icon: isPreparing ? "hourglass" : "play.fill") {
                        Task { await play(confirmed) }
                    }
                    .disabled(isPreparing)
                }
            case .unavailable:
                Label("Not in your library", systemImage: "xmark.circle")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(KyroTheme.textSecondary)
                Text("This title isn't on your server, so it can't be played here.")
                    .font(.caption).foregroundStyle(KyroTheme.textSecondary)
            case .ambiguous:
                Label("Can't confirm a match", systemImage: "questionmark.circle")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(KyroTheme.textSecondary)
                Text("More than one item in your library has this title's ID, so Kyro X won’t guess which to play.")
                    .font(.caption).foregroundStyle(KyroTheme.textSecondary)
            case .failed:
                Label("Couldn't check your library", systemImage: "exclamationmark.triangle")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(KyroTheme.textSecondary)
                Button { attempt += 1 } label: {
                    Label("Try again", systemImage: "arrow.clockwise")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.bordered)
            }
            if let playError {
                Text(playError)
                    .font(.caption)
                    .foregroundStyle(KyroTheme.textPrimary)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.red.opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .animation(.easeOut(duration: 0.2), value: availability)
    }

    private func actionButton(_ text: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { KyroPrimaryPill(title: text, systemImage: icon) }
            .buttonStyle(KyroPressStyle())
    }

    /// Plays the confirmed library item. The match was made on one session; if the account or
    /// server changed since, the match is void and the check starts over rather than playing.
    @MainActor private func play(_ confirmed: ConfirmedLibraryTitle) async {
        guard !isPreparing else { return }
        playError = nil
        guard confirmed.scope == service.artworkScope else { attempt += 1; return }
        if playback.isCurrent(itemID: confirmed.item.id) { playback.expand(); return }
        isPreparing = true
        defer { isPreparing = false }
        do {
            let source = try await playback.prepareSource(for: confirmed.item) {
                try await service.playbackSource(for: confirmed.item)
            }
            defer { playback.cancelSourcePreparation(itemID: confirmed.item.id) }
            guard confirmed.scope == service.artworkScope else { attempt += 1; return }
            playback.start(source: source, itemID: confirmed.item.id, title: confirmed.item.title,
                           item: confirmed.item)
        } catch {
            playError = error.localizedDescription
        }
    }

    // MARK: Metadata

    private var synopsis: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("About").font(.title3.weight(.bold))
            Text(title.overview?.isEmpty == false ? title.overview! : "No synopsis available.")
                .font(.body)
                .foregroundStyle(KyroTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let year = title.year {
                Text("Released \(DetailPresentationPolicy.year(year))")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(KyroTheme.textSecondary)
            }
        }
    }

    @ViewBuilder private var creditSection: some View {
        if titleCredits.hasFilmmakers || !titleCredits.cast.isEmpty {
            VStack(alignment: .leading, spacing: 18) {
                if titleCredits.hasFilmmakers {
                    TMDBFilmmakerCredits(credits: titleCredits, service: service)
                }
                if !titleCredits.cast.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Cast").font(.title3.weight(.bold))
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: 14) {
                                ForEach(titleCredits.cast) { member in
                                    TMDBPersonCreditButton(person: member, service: service)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

struct RelatedTitlesSection: View {
    let kind: TrendingKind
    let tmdbID: Int
    let title: String
    let service: LibraryService

    @State private var titles: [TrendingTitle] = []
    @State private var availability: [String: TrendingAvailability] = [:]
    @State private var isLoading = true
    @State private var requestFailed = false
    @State private var retry = 0

    var body: some View {
        Group {
            VStack(alignment: .leading, spacing: 12) {
                // Silo PhoneSimilarRail header ("More Like This", PhoneSectionHeader type). Adapted from Silo
                // (AGPL-3.0-or-later), Copyright (C) 2026 Silo Media L.L.C. and contributors.
                SiloDetailSectionHeader(title: "More Like This")
                if isLoading {
                    ProgressView().tint(KyroTheme.highlight).frame(maxWidth: .infinity, minHeight: 48)
                } else if requestFailed {
                    HStack {
                        Text("Couldn’t load related titles").font(.subheadline).foregroundStyle(KyroTheme.textSecondary)
                        Spacer()
                        Button("Retry") { retry += 1 }.font(.subheadline.weight(.semibold))
                    }
                } else if titles.isEmpty {
                    Text("No similar titles found").font(.subheadline).foregroundStyle(KyroTheme.textSecondary)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(titles) { candidate in
                                NavigationLink(value: HomeSelection.trending(candidate)) {
                                    relatedCard(candidate)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .contentMargins(.trailing, 2)
                }
            }
            .accessibilityIdentifier(kind == .movie ? "similar-movies-row" : "similar-shows-row")
        }
        .task(id: "\(service.artworkScope)|\(kind.rawValue)|\(tmdbID)|\(retry)") {
            titles = []
            availability = [:]
            requestFailed = false
            isLoading = true
            guard tmdbID > 0 else { isLoading = false; return }
            let scope = service.artworkScope
            let client = TMDBTrendingClient()
            async let recommendations = try? await client.relatedTitles(
                kind: kind, tmdbID: tmdbID, route: "recommendations")
            async let similar = try? await client.relatedTitles(
                kind: kind, tmdbID: tmdbID, route: "similar")
            let (recommendedTitles, similarTitles) = await (recommendations, similar)
            guard !Task.isCancelled, scope == service.artworkScope else { return }
            if recommendedTitles == nil && similarTitles == nil {
                if retry == 0 {
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled else { return }
                    retry = 1
                    return
                }
                requestFailed = true
                isLoading = false
                return
            }
            let ordered = RelatedTitleOrder.candidates(kind: kind, currentTMDBID: tmdbID,
                recommendations: recommendedTitles ?? [], similar: similarTitles ?? [])
            guard !ordered.isEmpty else { return }
            ordered.forEach { TMDBArtworkCatalog.shared.seed($0) }
            titles = ordered
            isLoading = false
            await service.warmTrendingAvailability(for: ordered)
            // These are secondary cards, not the presented title's detail check. Recording them as
            // detail used to evict the real lookup from the bounded detail history.
            for candidate in ordered {
                guard !Task.isCancelled, scope == service.artworkScope else { return }
                availability[candidate.id] = await service.trendingAvailability(
                    for: candidate, origin: AvailabilityCheckOrigin.relatedTitles)
            }
        }
    }

    private func relatedCard(_ candidate: TrendingTitle) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            TMDBImageView(path: candidate.posterPath, size: .poster, cornerRadius: 10)
                .frame(width: 132, height: 198)
                .overlay(alignment: .topTrailing) {
                    if case .available = availability[candidate.id] {
                        Image(systemName: "checkmark.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, KyroTheme.highlight)
                            .padding(7)
                            .accessibilityHidden(true)
                    }
                }
            Text(candidate.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(KyroTheme.textPrimary)
                .lineLimit(2)
                .frame(width: 132, alignment: .leading)
            Text(availabilityText(for: candidate))
                .font(.caption2.weight(.medium))
                .foregroundStyle(availabilityColor(for: candidate))
                .lineLimit(1)
                .frame(width: 132, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(candidate.title), \(availabilityText(for: candidate))")
    }

    private func availabilityText(for candidate: TrendingTitle) -> String {
        switch availability[candidate.id] ?? .pending {
        case .available: "In your library"
        case .unavailable: "Not in your library · Browse"
        case .ambiguous: "Multiple library matches · Browse"
        case .pending: "Checking your library"
        case .failed: "Availability unknown · Browse"
        }
    }

    private func availabilityColor(for candidate: TrendingTitle) -> Color {
        if case .available = availability[candidate.id] { return KyroTheme.highlight }
        return KyroTheme.textSecondary
    }
}
