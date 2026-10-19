import SwiftUI

/// Details for a title from a trending row. It opens at once from TMDB's own metadata; whether the
/// title is on the active server is checked separately and never delays the page. Play is enabled
/// only for a title confirmed by exact TMDB ID on the session still in use.
struct TrendingDetailView: View {
    let title: TrendingTitle
    let service: LibraryService

    @Environment(\.dismiss) private var dismiss
    @Environment(PlaybackCoordinator.self) private var playback
    @State private var availability: TrendingAvailability = .pending
    @State private var attempt = 0
    @State private var isPreparing = false
    @State private var playError: String?

    var body: some View {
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
        // Reruns on a server or account switch (new scope) or a retry, and cancels with the view.
        .task(id: "\(service.artworkScope)|\(title.id)|\(attempt)|\(service.trendingGeneration)") {
            availability = .pending
            let result = await service.trendingAvailability(for: title)
            guard !Task.isCancelled else { return }
            availability = result
        }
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
                if title.kind == .movie {
                    actionButton(isPreparing ? "Preparing…" : "Play Movie",
                                 icon: isPreparing ? "hourglass" : "play.fill") {
                        Task { await play(confirmed) }
                    }
                    .disabled(isPreparing)
                } else if confirmed.scope == service.artworkScope {
                    NavigationLink {
                        MediaDetailView(item: confirmed.item, service: service)
                    } label: {
                        actionLabel("Open Series in Your Library", icon: "tv")
                    }
                    .buttonStyle(.plain)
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
