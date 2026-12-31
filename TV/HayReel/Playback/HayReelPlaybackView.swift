import SwiftUI

/// Playback shell for Live TV / Sports tunes. AetherEngine session wiring is the
/// next playback round; this surface already owns the route, chrome, and zap.
struct HayReelPlaybackView: View {
    @Environment(HayReelSession.self) private var session
    let route: HayReelPlaybackRoute

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 28) {
                Spacer()
                Image(systemName: "play.rectangle.fill")
                    .font(.system(size: 72))
                    .foregroundStyle(HayReelTheme.accent)
                Text(title)
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(HayReelTheme.textPrimary)
                Text(subtitle)
                    .font(.title3)
                    .foregroundStyle(HayReelTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 80)
                if session.usingPreviewCatalog {
                    Text("Preview stream URL — AetherEngine playback connects in the next round.")
                        .font(.callout)
                        .foregroundStyle(HayReelTheme.textSecondary)
                }
                Spacer()
                controls
            }
            .padding(48)
        }
        .onExitCommand {
            session.dismissPlayback()
        }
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
            return session.sportsEvents.first { $0.id == eventID }?.title
                ?? "Sports event"
        }
    }

    private var controls: some View {
        HStack(spacing: 28) {
            Button {
                session.zap(offset: -1)
            } label: {
                Label("Previous", systemImage: "chevron.up")
            }
            .buttonStyle(.bordered)

            Button {
                session.dismissPlayback()
            } label: {
                Label("Close", systemImage: "xmark")
            }
            .buttonStyle(.borderedProminent)

            Button {
                session.zap(offset: 1)
            } label: {
                Label("Next", systemImage: "chevron.down")
            }
            .buttonStyle(.bordered)
        }
        .focusSection()
    }
}
