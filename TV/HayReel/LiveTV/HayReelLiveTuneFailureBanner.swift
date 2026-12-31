import SwiftUI

/// Failed-tune recovery banner for Live TV browse modes (Retry / Try next / Dismiss).
/// Fresh focus UI over shared `HayReelLiveTVPresentation` notice helpers.
struct HayReelLiveTuneFailureBanner: View {
    @Environment(HayReelSession.self) private var session

    private var notice: HayReelLiveTVPresentation.TuneNotice? {
        session.liveTuneNotice
    }

    private var channelName: String? {
        session.liveTuneFailedChannelID.flatMap { session.channel(id: $0)?.name }
    }

    var body: some View {
        if let notice, notice.isFailure {
            VStack(alignment: .leading, spacing: 14) {
                Text(HayReelLiveTVPresentation.failedTuneBannerTitle(channelName: channelName))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(HayReelTheme.textPrimary)
                Text(notice.text)
                    .font(.body)
                    .foregroundStyle(HayReelTheme.textSecondary)
                    .lineLimit(3)
                HStack(spacing: 16) {
                    Button {
                        session.retryFailedLiveTune()
                    } label: {
                        Label("Retry", systemImage: "arrow.clockwise")
                            .font(.headline)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.card)

                    Button {
                        _ = session.tryNextLiveChannelAfterFailure()
                    } label: {
                        Label("Try next", systemImage: "forward.fill")
                            .font(.headline)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.card)

                    Button {
                        session.clearLiveTuneNotice()
                    } label: {
                        Label("Dismiss", systemImage: "xmark")
                            .font(.headline)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(HayReelTheme.surface.opacity(0.96), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(HayReelTheme.live.opacity(0.7), lineWidth: 1.5)
            }
            .padding(.horizontal, 60)
            .padding(.vertical, 8)
            .focusSection()
        }
    }
}
