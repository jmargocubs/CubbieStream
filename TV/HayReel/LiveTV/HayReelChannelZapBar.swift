import SwiftUI

struct HayReelChannelZapBar: View {
    let channel: IPTVChannel?
    let program: EPGProgram?
    var isFavorite: Bool = false
    let onPrevious: () -> Void
    let onTune: () -> Void
    let onNext: () -> Void
    let onFavorite: () -> Void

    var body: some View {
        HStack(spacing: 24) {
            Button(action: onPrevious) {
                Label("Prev", systemImage: "chevron.up")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.bordered)

            Button(action: onTune) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(channel?.name ?? "No channel")
                        .font(.headline)
                        .foregroundStyle(HayReelTheme.textPrimary)
                    if let program {
                        Text(
                            HayReelLiveTVPresentation.nowCaption(
                                title: program.title,
                                remaining: HayReelLiveTVPresentation.remainingText(for: program, at: .now)
                            )
                        )
                        .font(.subheadline)
                        .foregroundStyle(HayReelTheme.textSecondary)
                        .lineLimit(1)
                    } else {
                        Text("Select a channel to tune")
                            .font(.subheadline)
                            .foregroundStyle(HayReelTheme.textSecondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
            }
            .buttonStyle(.plain)

            Button(action: onFavorite) {
                Image(systemName: isFavorite ? "star.fill" : "star")
                    .foregroundStyle(isFavorite ? HayReelTheme.highlight : HayReelTheme.textPrimary)
            }
            .buttonStyle(.bordered)

            Button(action: onNext) {
                Label("Next", systemImage: "chevron.down")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.bordered)
        }
    }
}
