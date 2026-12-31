import SwiftUI

/// Full-screen Live TV / Sports playback for Apple TV.
/// Owns chrome and zap; stream decode runs through `HayReelPlayerController` (AetherEngine).
struct HayReelPlaybackView: View {
    @Environment(HayReelSession.self) private var session
    let route: HayReelPlaybackRoute

    @State private var chromeVisible = true
    @State private var hideChromeTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            playerSurface

            LinearGradient(
                colors: [.black.opacity(0.55), .clear, .black.opacity(0.7)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
            .opacity(chromeVisible ? 1 : 0)
            .allowsHitTesting(false)

            if chromeVisible {
                VStack(spacing: 0) {
                    topBar
                    Spacer()
                    statusBanner
                    controls
                }
                .padding(48)
                .transition(.opacity)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .onAppear {
            startRoute(route)
            revealChrome()
        }
        .onChange(of: route.id) { _, _ in
            startRoute(route)
            revealChrome()
        }
        .onExitCommand {
            if chromeVisible {
                session.dismissPlayback()
            } else {
                revealChrome()
            }
        }
        .onPlayPauseCommand {
            session.player.togglePlayPause()
            revealChrome()
        }
        .focusable()
        .onMoveCommand { direction in
            revealChrome()
            switch direction {
            case .up:
                session.zap(offset: -1)
            case .down:
                session.zap(offset: 1)
            default:
                break
            }
        }
    }

    private var topBar: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(HayReelTheme.textPrimary)
                Text(subtitle)
                    .font(.title3)
                    .foregroundStyle(HayReelTheme.textSecondary)
                    .lineLimit(2)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                Text("LIVE")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(HayReelTheme.live)
                if !session.player.engineVersion.isEmpty {
                    Text("Aether \(session.player.engineVersion)")
                        .font(.caption2)
                        .foregroundStyle(HayReelTheme.textSecondary)
                }
            }
        }
    }

    private var statusBanner: some View {
        Group {
            if session.player.isBusy || hasFailure {
                Text(session.player.statusText)
                    .font(.headline)
                    .foregroundStyle(hasFailure ? HayReelTheme.live : HayReelTheme.textPrimary)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 14)
                    .background(HayReelTheme.surface.opacity(0.92), in: Capsule())
                    .padding(.bottom, 20)
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 28) {
            Button {
                session.zap(offset: -1)
                revealChrome()
            } label: {
                Label("Previous", systemImage: "chevron.up")
            }
            .buttonStyle(.bordered)

            Button {
                session.player.togglePlayPause()
                revealChrome()
            } label: {
                Label(
                    session.player.isPlaying ? "Pause" : "Play",
                    systemImage: session.player.isPlaying ? "pause.fill" : "play.fill"
                )
            }
            .buttonStyle(.borderedProminent)

            Button {
                session.dismissPlayback()
            } label: {
                Label("Close", systemImage: "xmark")
            }
            .buttonStyle(.bordered)

            Button {
                session.zap(offset: 1)
                revealChrome()
            } label: {
                Label("Next", systemImage: "chevron.down")
            }
            .buttonStyle(.bordered)
        }
        .focusSection()
    }

    @ViewBuilder
    private var playerSurface: some View {
        let _ = session.player.surfaceGeneration
        session.player.surface
    }

    private var title: String {
        switch route {
        case .live(let channelID):
            return session.channel(id: channelID)?.name ?? "Live TV"
        case .sports(_, let channelID):
            return session.channel(id: channelID)?.name ?? "Sports"
        }
    }

    private var subtitle: String {
        switch route {
        case .live(let channelID):
            if let channel = session.channel(id: channelID),
               let program = session.currentProgram(for: channel) {
                return program.title
            }
            return "Live channel"
        case .sports(let eventID, _):
            return session.sportsEvent(id: eventID)?.title
                ?? session.feedGame(id: eventID)?.title
                ?? "Sports event"
        }
    }

    private var hasFailure: Bool {
        if case .failed = session.player.phase { return true }
        return false
    }

    private func startRoute(_ route: HayReelPlaybackRoute) {
        let channelID: String
        switch route {
        case .live(let id):
            channelID = id
        case .sports(_, let id):
            channelID = id
        }
        guard let channel = session.channel(id: channelID) else {
            session.player.fail("Channel not found.")
            return
        }
        guard let url = channel.streamURL else {
            session.player.fail("This channel has no playable stream.")
            return
        }
        // Preview catalog uses a finite public HLS sample; treat real IPTV as live.
        let isLive = !session.usingPreviewCatalog
        session.player.play(url: url, isLive: isLive)
    }

    private func revealChrome() {
        withAnimation(.easeInOut(duration: 0.2)) {
            chromeVisible = true
        }
        hideChromeTask?.cancel()
        hideChromeTask = Task {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            if session.player.isPlaying {
                withAnimation(.easeInOut(duration: 0.25)) {
                    chromeVisible = false
                }
            }
        }
    }
}
