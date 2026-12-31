import SwiftUI

/// HayReel tvOS visual tokens. Focus-first surfaces for the living room.
enum HayReelTheme {
    static let background = Color(red: 0.05, green: 0.04, blue: 0.08)
    static let surface = Color(red: 0.12, green: 0.09, blue: 0.16)
    static let surfaceElevated = Color(red: 0.16, green: 0.12, blue: 0.22)
    static let accent = Color(red: 0.78, green: 0.63, blue: 0.91)
    static let highlight = Color(red: 0.85, green: 0.72, blue: 0.98)
    static let secondary = Color(red: 0.56, green: 0.22, blue: 0.35)
    static let textPrimary = Color(red: 0.96, green: 0.94, blue: 0.99)
    static let textSecondary = Color(red: 0.66, green: 0.61, blue: 0.72)
    static let live = Color(red: 0.92, green: 0.28, blue: 0.32)
    static let border = Color(red: 0.78, green: 0.63, blue: 0.91).opacity(0.35)

    static let guideRowHeight: CGFloat = 72
    static let guideChannelWidth: CGFloat = 220
    static let guidePointsPerMinute: CGFloat = 6
    static let shelfCardWidth: CGFloat = 360
    static let shelfCardHeight: CGFloat = 200
    static let posterWidth: CGFloat = 200
    static let posterHeight: CGFloat = 300
}

struct HayReelBackdrop: View {
    var body: some View {
        LinearGradient(
            colors: [
                HayReelTheme.background,
                Color(red: 0.08, green: 0.05, blue: 0.14),
                HayReelTheme.background
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .ignoresSafeArea()
    }
}

struct HayReelSectionHeader: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.title2.weight(.bold))
                .foregroundStyle(HayReelTheme.textPrimary)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(HayReelTheme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
