import SwiftUI

/// Details for a title from a trending row. It opens at once from TMDB's own metadata; whether the
/// title is on the active server is checked separately and never delays the page. A movie confirmed
/// by exact TMDB ID gets Play here. A confirmed series is shown as the existing series/episode screen,
/// swapped in place when the match lands, so there is no second step to open it.
struct TrendingDetailView: View {
    let title: TrendingTitle
    let service: LibraryService

    @Environment(\.dismiss) private var dismiss
    @Environment(PlaybackCoordinator.self) private var playback
    @State private var availability: TrendingAvailability
    /// The session the current settled answer was made on, so a recheck never flashes "checking".
    @State private var answeredScope: String?
    @State private var attempt = 0
    @State private var isPreparing = false
    @State private var playError: String?

    init(title: TrendingTitle, service: LibraryService) {
        self.title = title
        self.service = service
        // A title already checked on this session opens directly in its final state, with no
        // loading frame. Otherwise it opens pending and the check runs after the page is on screen.
        let known = service.knownTrendingAvailability(for: title)
        _availability = State(initialValue: known ?? .pending)
        _answeredScope = State(initialValue: known == nil ? nil : service.artworkScope)
    }

    private var presentation: TrendingPresentation {
        TrendingPresentation.resolve(kind: title.kind, availability: availability, currentScope: service.artworkScope)
    }

    var body: some View {
        let presentation = self.presentation
        // A ZStack, not a Group: modifiers on a Group attach to each branch separately, which would
        // restart the availability task and the animation every time the screen swaps.
        ZStack {
            switch presentation {
            case .library(let item):
                // The existing series screen for the confirmed library item, in place. Its own Back
                // returns to Home. The match is session-scoped: if the session changes, this view
                // falls back to TMDB details on the next render.
                MediaDetailView(item: item, service: service)
            case .trending:
                trendingContent
            }
        }
        // No transition on the swap: cross-fading two full-screen heroes is the flicker. A series
        // checked ahead of the tap (see HomeView) never swaps at all.
        // Reruns on a server or account switch (new scope), a library refresh, or a retry, and
        // cancels with the view. A confirmed match on this session stays on screen while it is
        // rechecked; only a definite answer or a new session replaces it.
        .task(id: "\(service.artworkScope)|\(title.id)|\(attempt)|\(service.trendingGeneration)") {
            if TrendingPresentation.needsPendingReset(current: availability, answeredScope: answeredScope,
                                                      currentScope: service.artworkScope) {
                availability = .pending
                answeredScope = nil
            }
            let result = await service.trendingAvailability(for: title)
            guard !Task.isCancelled else { return }
            availability = TrendingPresentation.settle(current: availability, result: result,
                                                       currentScope: service.artworkScope)
            switch availability {
            case .available, .unavailable: answeredScope = service.artworkScope
            case .pending, .ambiguous, .failed: answeredScope = nil
            }
        }
    }

    private var trendingContent: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    hero(width: geometry.size.width, topInset: geometry.safeAreaInsets.top)
                    VStack(alignment: .leading, spacing: 24) {
                        availabilitySection
                        synopsis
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
    }

    private func hero(width: CGFloat, topInset: CGFloat) -> some View {
        let height = max(380, min(500, width * 1.05)) + topInset
        return ZStack(alignment: .bottomLeading) {
            TrendingHeroView(backdropPath: title.backdropPath, posterPath: title.posterPath)
                .frame(width: width, height: height)
                .clipped()
            LinearGradient(
                stops: [.init(color: KyroTheme.background.opacity(0.06), location: 0),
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
                    if let year = title.year { Text(String(year)) }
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
                Text("More than one item in your library has this title's ID, so Kyro won't guess which to play.")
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
        Button(action: action) { actionLabel(text, icon: icon) }
    }

    private func actionLabel(_ text: String, icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.headline.weight(.bold))
            Text(text).font(.headline.weight(.semibold))
        }
        .foregroundStyle(KyroTheme.textPrimary)
        .frame(maxWidth: .infinity)
        .frame(height: 54)
        .background(KyroTheme.accent, in: Capsule())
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
            let source = try await service.playbackSource(for: confirmed.item)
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
                Text("Released \(year)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(KyroTheme.textSecondary)
            }
        }
    }
}
