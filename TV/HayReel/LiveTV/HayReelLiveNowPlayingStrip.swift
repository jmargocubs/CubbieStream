import SwiftUI

/// Sticky NOW PLAYING chrome while browsing Live TV with a minimized live session.
/// Fresh tvOS focus UI over shared `HayReelLiveTVPresentation` strip helpers.
struct HayReelLiveNowPlayingStrip: View {
    @Environment(HayReelSession.self) private var session
    let now: Date

    var body: some View {
        if let channel = session.activeLiveChannel {
            strip(for: channel)
        }
    }

    private func strip(for channel: IPTVChannel) -> some View {
        let programs = session.liveProgramSurface?.programs(for: channel)
            ?? session.programs(for: channel)
        let cue = HayReelLiveTVPresentation.guideNowCue(programs: programs, at: now)
        let program = cue.current
            ?? session.liveSurfaceCurrentProgram(for: channel, at: now)
            ?? session.currentProgram(for: channel, at: now)
        let remaining = program.map { HayReelLiveTVPresentation.remainingText(for: $0, at: now) }
        let subtitle = HayReelLiveTVPresentation.nowPlayingStripSubtitle(
            programTitle: program?.title,
            remaining: remaining
        )
        let upNext = cue.upNextCaption
            ?? HayReelLiveTVPresentation.upNextCaption(
                for: HayReelLiveTVPresentation.upNextProgram(
                    after: program, in: programs, at: now))
        let then = cue.thenCaption
        return HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text(HayReelLiveTVPresentation.nowPlayingStripEyebrow)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(HayReelTheme.live)
                Text(channel.name)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(HayReelTheme.textPrimary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(HayReelTheme.textSecondary)
                    .lineLimit(1)
                if let upNext {
                    Text(upNext)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(HayReelTheme.accent)
                        .lineLimit(1)
                }
                if let then {
                    Text(then)
                        .font(.caption)
                        .foregroundStyle(HayReelTheme.textSecondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                session.reopenLivePlayback()
            } label: {
                Label("Return", systemImage: "arrow.up.left.and.arrow.down.right")
                    .font(.headline)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.card)

            Button {
                session.openLiveTVGuide(channelID: channel.id, jumpToNow: true)
            } label: {
                Label("Guide", systemImage: "list.bullet.rectangle")
                    .font(.headline)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.card)

            Button {
                session.player.togglePlayPause()
            } label: {
                Label(
                    session.player.isPlaying ? "Pause" : "Play",
                    systemImage: session.player.isPlaying ? "pause.fill" : "play.fill"
                )
                .font(.headline)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            }
            .buttonStyle(.card)

            Button {
                session.dismissPlayback()
            } label: {
                Label("Stop", systemImage: "stop.fill")
                    .font(.headline)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.bordered)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 18)
        .background(HayReelTheme.surfaceElevated.opacity(0.96), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(HayReelTheme.live.opacity(0.55), lineWidth: 1.5)
        }
        .accessibilityLabel(
            HayReelLiveTVPresentation.nowPlayingStripAccessibilityLabel(
                channelName: channel.name,
                programTitle: program?.title,
                remaining: remaining,
                upNextCaption: upNext,
                thenCaption: then,
                isPlaying: session.player.isPlaying
            )
        )
        .focusSection()
    }
}
