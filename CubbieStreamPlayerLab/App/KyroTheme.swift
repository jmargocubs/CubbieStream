import SwiftUI

/// Provisional Black Orchid identity. Keep visual decisions here so the brand can be replaced cleanly.
enum KyroTheme {
    enum Hex {
        static let background: UInt32 = 0x0D0A14
        static let surface: UInt32 = 0x26152F
        static let accent: UInt32 = 0x6D417F
        static let highlight: UInt32 = 0xC6A1E8
        static let burgundy: UInt32 = 0x8E3659
        static let textPrimary: UInt32 = 0xF5F0FC
        static let textSecondary: UInt32 = 0xA99CB7
    }

    static func color(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255,
              green: Double((hex >> 8) & 0xFF) / 255,
              blue: Double(hex & 0xFF) / 255)
    }

    static let background = color(Hex.background)
    static let surface = color(Hex.surface)
    static let accent = color(Hex.accent)
    static let highlight = color(Hex.highlight)
    static let burgundy = color(Hex.burgundy)
    static let textPrimary = color(Hex.textPrimary)
    static let textSecondary = color(Hex.textSecondary)
    static let surfaceBorder = highlight.opacity(0.14)

    enum TypeScale {
        static let wordmark = Font.system(.title2, design: .rounded, weight: .semibold)
        static let section = Font.system(.title2, design: .default, weight: .semibold)
        static let eyebrow = Font.system(.caption, design: .default, weight: .semibold)
    }

    enum Motion {
        static let reveal = Animation.easeOut(duration: 0.32)
        static let selection = Animation.easeInOut(duration: 0.2)
        static let artworkFade = Animation.easeOut(duration: ArtworkReveal.duration)
    }
}

/// Native vector mark. Its geometry stays independent of font metrics and scales with Dynamic Type.
struct KyroMonogram: View {
    var size: CGFloat = 46
    @ScaledMetric(relativeTo: .title2) private var scale: CGFloat = 1

    var body: some View {
        let dimension = size * scale
        Path { path in
            path.move(to: CGPoint(x: 0.23 * dimension, y: 0.14 * dimension))
            path.addLine(to: CGPoint(x: 0.23 * dimension, y: 0.86 * dimension))
            path.move(to: CGPoint(x: 0.76 * dimension, y: 0.16 * dimension))
            path.addLine(to: CGPoint(x: 0.27 * dimension, y: 0.53 * dimension))
            path.addLine(to: CGPoint(x: 0.77 * dimension, y: 0.84 * dimension))
        }
        .stroke(KyroTheme.highlight, style: StrokeStyle(lineWidth: dimension * 0.105, lineCap: .round, lineJoin: .round))
        .frame(width: dimension, height: dimension)
        .accessibilityHidden(true)
    }
}

struct KyroWordmark: View {
    var showsMonogram = true

    var body: some View {
        HStack(spacing: 14) {
            if showsMonogram { KyroMonogram() }
            Text("KYRO")
                .font(KyroTheme.TypeScale.wordmark)
                .tracking(5)
                .foregroundStyle(KyroTheme.textPrimary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Kyro")
    }
}

struct KyroStartupView: View {
    var body: some View {
        ZStack {
            KyroTheme.background
            RadialGradient(colors: [KyroTheme.accent.opacity(0.28), .clear],
                           center: .init(x: 0.76, y: 0.36), startRadius: 4, endRadius: 280)
            RadialGradient(colors: [KyroTheme.burgundy.opacity(0.16), .clear],
                           center: .init(x: 0.2, y: 0.72), startRadius: 4, endRadius: 300)
            KyroWordmark()
        }
        .ignoresSafeArea()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Kyro. Loading your library")
    }
}
