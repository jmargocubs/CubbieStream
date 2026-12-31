import SwiftUI

struct HayReelSportsShelf<Content: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(title: title, subtitle: subtitle)
            ScrollView(.horizontal) {
                HStack(spacing: 24) {
                    content
                }
                .padding(.vertical, 8)
            }
            .focusSection()
        }
    }
}

/// Visual body for Sports event cards. Use inside `Button` or `NavigationLink` labels.
struct HayReelSportsEventCardLabel: View {
    let league: String
    let title: String
    let detail: String
    var badge: String?
    /// Live Now confidence / stream evidence line (optional).
    var matchLine: String? = nil
    var matchEmphasis: Bool = false
    var isSelected: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(league)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(HayReelTheme.accent)
                Spacer()
                if let badge {
                    Text(badge)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(badge == "LIVE" ? HayReelTheme.live : HayReelTheme.textSecondary)
                }
            }
            Text(title)
                .font(.headline)
                .foregroundStyle(HayReelTheme.textPrimary)
                .lineLimit(2)
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(HayReelTheme.textSecondary)
                .lineLimit(2)
            if let matchLine {
                Text(matchLine)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(matchEmphasis ? HayReelTheme.live : HayReelTheme.textSecondary)
                    .lineLimit(1)
            }
        }
        .padding(24)
        .frame(width: HayReelTheme.shelfCardWidth, height: HayReelTheme.shelfCardHeight, alignment: .topLeading)
        .background(
            isSelected ? HayReelTheme.surfaceElevated : HayReelTheme.surface,
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
    }
}

struct HayReelSportsEventCard: View {
    let league: String
    let title: String
    let detail: String
    var badge: String?
    /// Live Now confidence / stream evidence line (optional).
    var matchLine: String? = nil
    var matchEmphasis: Bool = false
    var isSelected: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HayReelSportsEventCardLabel(
                league: league,
                title: title,
                detail: detail,
                badge: badge,
                matchLine: matchLine,
                matchEmphasis: matchEmphasis,
                isSelected: isSelected
            )
        }
        .buttonStyle(.card)
    }
}
