import SwiftUI

/// Focus poster card for Movies / TV / episode rows on Apple TV.
struct HayReelPosterCard: View {
    let title: String
    var subtitle: String?
    var badge: String?
    var accentHex: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                ZStack(alignment: .topTrailing) {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(posterGradient)
                        .frame(width: HayReelTheme.posterWidth, height: HayReelTheme.posterHeight)
                        .overlay {
                            Image(systemName: "film")
                                .font(.largeTitle)
                                .foregroundStyle(HayReelTheme.textPrimary.opacity(0.35))
                        }
                    if let badge {
                        Text(badge)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(HayReelTheme.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(HayReelTheme.live.opacity(0.92), in: Capsule())
                            .padding(12)
                    }
                }
                Text(title)
                    .font(.headline)
                    .foregroundStyle(HayReelTheme.textPrimary)
                    .lineLimit(2)
                    .frame(width: HayReelTheme.posterWidth, alignment: .leading)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(HayReelTheme.textSecondary)
                        .lineLimit(1)
                        .frame(width: HayReelTheme.posterWidth, alignment: .leading)
                }
            }
        }
        .buttonStyle(.card)
    }

    private var posterGradient: LinearGradient {
        let color = Self.color(from: accentHex) ?? HayReelTheme.accent
        return LinearGradient(
            colors: [color.opacity(0.85), HayReelTheme.surface],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private static func color(from hex: String?) -> Color? {
        guard let hex, hex.hasPrefix("#"), hex.count == 7 else { return nil }
        let raw = hex.dropFirst()
        guard let value = UInt64(raw, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xFF) / 255
        let g = Double((value >> 8) & 0xFF) / 255
        let b = Double(value & 0xFF) / 255
        return Color(red: r, green: g, blue: b)
    }
}

struct HayReelLibraryShelf<Content: View>: View {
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

struct HayReelCollectionCard: View {
    let title: String
    var subtitle: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(HayReelTheme.surfaceElevated)
                        .frame(width: HayReelTheme.shelfCardWidth, height: 160)
                    Image(systemName: "square.stack.fill")
                        .font(.largeTitle)
                        .foregroundStyle(HayReelTheme.accent.opacity(0.7))
                }
                Text(title)
                    .font(.headline)
                    .foregroundStyle(HayReelTheme.textPrimary)
                    .lineLimit(2)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(HayReelTheme.textSecondary)
                        .lineLimit(2)
                }
            }
            .frame(width: HayReelTheme.shelfCardWidth, alignment: .leading)
        }
        .buttonStyle(.card)
    }
}
