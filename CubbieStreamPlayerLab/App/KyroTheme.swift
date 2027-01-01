import SwiftUI
import Observation

enum KyroThemeID: String, CaseIterable, Identifiable {
    case blackOrchid, midnightAurora, obsidianAmber, crimsonNoir, oceanTeal, phantomSilver

    var id: String { rawValue }
    var title: String {
        switch self {
        case .blackOrchid: "Black Orchid"
        case .midnightAurora: "Midnight Aurora"
        case .obsidianAmber: "Obsidian Amber"
        case .crimsonNoir: "Crimson Noir"
        case .oceanTeal: "Ocean Teal"
        case .phantomSilver: "Phantom Silver"
        }
    }
}

/// Semantic palette shared by app surfaces and custom controls.
struct KyroThemePalette {
    let background: UInt32
    let surface: UInt32
    let accent: UInt32
    let highlight: UInt32
    let secondaryAccent: UInt32
    let border: UInt32
    let textPrimary: UInt32
    let textSecondary: UInt32
    let button: UInt32
    let navigation: UInt32
    let progress: UInt32
    let playerControl: UInt32

    static func forTheme(_ theme: KyroThemeID) -> Self {
        switch theme {
        case .blackOrchid:
            .init(background: 0x0D0A14, surface: 0x26152F, accent: 0x6D417F,
                  highlight: 0xC6A1E8, secondaryAccent: 0x8E3659, border: 0xC6A1E8,
                  textPrimary: 0xF5F0FC, textSecondary: 0xA99CB7, button: 0x6D417F,
                  navigation: 0x0D0A14, progress: 0xC6A1E8, playerControl: 0xC6A1E8)
        case .midnightAurora:
            .init(background: 0x080D1B, surface: 0x111C35, accent: 0x365BCE,
                  highlight: 0x79A7FF, secondaryAccent: 0x876BFF, border: 0x79A7FF,
                  textPrimary: 0xF2F6FF, textSecondary: 0xAAB8D4, button: 0x365BCE,
                  navigation: 0x080D1B, progress: 0x79A7FF, playerControl: 0x79A7FF)
        case .obsidianAmber:
            .init(background: 0x100D08, surface: 0x241B10, accent: 0x8E5B1B,
                  highlight: 0xF2BE62, secondaryAccent: 0xC9852A, border: 0xF2BE62,
                  textPrimary: 0xFFF8EC, textSecondary: 0xC5B59B, button: 0x8E5B1B,
                  navigation: 0x100D08, progress: 0xF2BE62, playerControl: 0xF2BE62)
        case .crimsonNoir:
            .init(background: 0x10090C, surface: 0x271218, accent: 0x8C263B,
                  highlight: 0xF06A7C, secondaryAccent: 0xB53B4D, border: 0xF06A7C,
                  textPrimary: 0xFFF2F3, textSecondary: 0xC7A5AA, button: 0x8C263B,
                  navigation: 0x10090C, progress: 0xF06A7C, playerControl: 0xF06A7C)
        case .oceanTeal:
            .init(background: 0x071110, surface: 0x102321, accent: 0x17665F,
                  highlight: 0x55D5C5, secondaryAccent: 0x2A9D91, border: 0x55D5C5,
                  textPrimary: 0xEFFBF9, textSecondary: 0xA2C6C1, button: 0x17665F,
                  navigation: 0x071110, progress: 0x55D5C5, playerControl: 0x55D5C5)
        case .phantomSilver:
            .init(background: 0x0D0F12, surface: 0x1D2229, accent: 0x48515D,
                  highlight: 0xD6DFEA, secondaryAccent: 0x8995A4, border: 0xD6DFEA,
                  textPrimary: 0xF7F9FC, textSecondary: 0xB0BAC7, button: 0x48515D,
                  navigation: 0x0D0F12, progress: 0xD6DFEA, playerControl: 0xD6DFEA)
        }
    }
}

@Observable
final class KyroThemeSelection {
    static let shared = KyroThemeSelection()
    private static let preferenceKey = "kyro.appearance.theme"
    private let defaults: UserDefaults

    var selectedTheme: KyroThemeID {
        didSet { defaults.set(selectedTheme.rawValue, forKey: Self.preferenceKey) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.string(forKey: Self.preferenceKey).flatMap(KyroThemeID.init(rawValue:))
        selectedTheme = stored ?? .blackOrchid
    }

    var palette: KyroThemePalette { .forTheme(selectedTheme) }
}

/// Compatibility facade keeps existing views on the same centralized semantic palette.
enum KyroTheme {
    static var palette: KyroThemePalette { KyroThemeSelection.shared.palette }
    enum Hex {
        static var background: UInt32 { KyroTheme.palette.background }
        static var surface: UInt32 { KyroTheme.palette.surface }
        static var accent: UInt32 { KyroTheme.palette.accent }
        static var highlight: UInt32 { KyroTheme.palette.highlight }
        static var burgundy: UInt32 { KyroTheme.palette.secondaryAccent }
        static var textPrimary: UInt32 { KyroTheme.palette.textPrimary }
        static var textSecondary: UInt32 { KyroTheme.palette.textSecondary }
    }

    static func color(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255,
              green: Double((hex >> 8) & 0xFF) / 255,
              blue: Double(hex & 0xFF) / 255)
    }

    // Screens share HayReel’s dark chrome. The selected theme still supplies accent,
    // highlight, and burgundy (buttons, wordmark, player). Hex values stay for tests.
    static var background: Color { HayReelColor.background }
    static var surface: Color { HayReelColor.surface }
    static var accent: Color { color(Hex.accent) }
    static var highlight: Color { color(Hex.highlight) }
    static var burgundy: Color { color(Hex.burgundy) }
    static var textPrimary: Color { HayReelColor.onSurface }
    static var textSecondary: Color { HayReelColor.secondaryText }
    static var surfaceBorder: Color { HayReelColor.outline }

    enum TypeScale {
        static let wordmark = Font.system(.title2, design: .rounded, weight: .semibold)
        static let section = Font.system(.title2, design: .default, weight: .semibold)
        static let eyebrow = Font.system(.caption, design: .default, weight: .semibold)
    }

    enum Motion {
        static var reveal: Animation { HayReelMetrics.Motion.reveal }
        static var selection: Animation { HayReelMetrics.Motion.selection }
        static var artworkFade: Animation { HayReelMetrics.Motion.artwork }
    }
}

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

/// HayReel wordmark. Rendered as text so the brand never depends on a stale asset.
struct KyroWordmark: View {
    var height: CGFloat = 52
    @ScaledMetric(relativeTo: .title2) private var scale: CGFloat = 1
    var body: some View {
        let size = height * min(scale, 1.4)
        HStack(spacing: 0) {
            Text("Hay").foregroundStyle(KyroTheme.textPrimary)
            Text("Reel").foregroundStyle(KyroTheme.highlight)
        }
        .font(.system(size: size * 0.82, weight: .heavy, design: .rounded).italic())
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("HayReel")
        .accessibilityAddTraits(.isHeader)
    }
}

struct KyroStartupView: View {
    var body: some View {
        ZStack {
            KyroTheme.background
            RadialGradient(colors: [KyroTheme.accent.opacity(0.28), .clear], center: .init(x: 0.76, y: 0.36), startRadius: 4, endRadius: 280)
            RadialGradient(colors: [KyroTheme.burgundy.opacity(0.16), .clear], center: .init(x: 0.2, y: 0.72), startRadius: 4, endRadius: 300)
            KyroWordmark()
        }
        .ignoresSafeArea().accessibilityElement(children: .ignore).accessibilityLabel("HayReel. Loading")
    }
}
