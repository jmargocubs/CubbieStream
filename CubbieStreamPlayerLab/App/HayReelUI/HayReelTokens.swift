import SwiftUI

// HayReel chrome: original monochrome OLED tokens for the universal client.
// Product intent: content carries color; chrome stays near-black, light text, soft glass.
// Temporary Silo* aliases below keep unreplaced screens compiling until later clean-room rounds.

/// Near-black surfaces and light foregrounds for HayReel chrome.
enum HayReelColor {
    static let background = Color.black
    static let surface = Color(red: 9 / 255, green: 9 / 255, blue: 11 / 255)
    static let surfaceVariant = Color(red: 18 / 255, green: 20 / 255, blue: 26 / 255)
    static let surfaceElevated = Color(red: 26 / 255, green: 29 / 255, blue: 36 / 255)
    static let onSurface = Color(red: 242 / 255, green: 242 / 255, blue: 242 / 255)
    static let secondaryText = onSurface.opacity(0.62)
    static let outline = Color.white.opacity(0.14)
    static let chromeRestingFill = Color.white.opacity(0.08)
    static let chromeRestingBorder = Color.white.opacity(0.11)
    static let skeleton = Color.white.opacity(0.10)
    static let error = Color(red: 196 / 255, green: 48 / 255, blue: 64 / 255)
    static let warning = Color(red: 1, green: 186 / 255, blue: 73 / 255)
}

/// Shared spacing, radii, card sizes, and motion for HayReel screens.
enum HayReelMetrics {
    static let cornerRadius: CGFloat = 10
    static let smallCornerRadius: CGFloat = 7
    static let cardCornerRadius: CGFloat = 16
    static let topBarIconHitSize: CGFloat = 44
    static let topBarIconSpacing: CGFloat = 4
    static let spacing: CGFloat = 14
    static let padding: CGFloat = 18
    static let smallPadding: CGFloat = 10
    static let largePadding: CGFloat = 28
    static let safePadding: CGFloat = 18
    static let posterCardWidth: CGFloat = 120
    static let posterCardHeight: CGFloat = 180
    static let thumbnailCardWidth: CGFloat = 168
    static let thumbnailCardHeight: CGFloat = 94
    static let fastDuration: Double = 0.14
    static let normalDuration: Double = 0.22
    static let slowDuration: Double = 0.34
    static let springAnimation = Animation.spring(response: 0.38, dampingFraction: 0.86)
}

extension Font {
    static let hayTitle = Font.title3.bold()
    static let hayHeadline = Font.headline
    static let haySubheadline = Font.subheadline.bold()
    static let hayBody = Font.body
    static let hayCaption = Font.caption
    static let haySmall = Font.caption2

    // Migration aliases for screens still calling the old font names.
    static let siloTitle = hayTitle
    static let siloHeadline = hayHeadline
    static let siloSubheadline = haySubheadline
    static let siloBody = hayBody
    static let siloCaption = hayCaption
    static let siloSmall = haySmall
}

extension View {
    func hayScaledFont(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design? = nil,
                       relativeTo textStyle: Font.TextStyle) -> some View {
        modifier(HayReelScaledSystemFont(size: size, weight: weight, design: design, textStyle: textStyle))
    }

    func siloScaledFont(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design? = nil,
                        relativeTo textStyle: Font.TextStyle) -> some View {
        hayScaledFont(size: size, weight: weight, design: design, relativeTo: textStyle)
    }

    func hayGlassCapsule() -> some View { modifier(HayReelGlassCapsule()) }
    func siloGlassCapsule() -> some View { hayGlassCapsule() }
}

private struct HayReelScaledSystemFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let weight: Font.Weight
    private let design: Font.Design?

    init(size: CGFloat, weight: Font.Weight, design: Font.Design?, textStyle: Font.TextStyle) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: textStyle)
        self.weight = weight
        self.design = design
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight, design: design))
    }
}

/// Thin 0...1 progress track for resume cards and episode rails.
struct HayReelProgressBar: View {
    let value: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.22)).frame(height: 3)
                Capsule().fill(HayReelColor.onSurface)
                    .frame(width: geo.size.width * min(max(value, 0), 1), height: 3)
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }
}

struct HayReelGlassCapsule: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(HayReelColor.chromeRestingBorder, lineWidth: 1))
    }
}

struct HayReelPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(Color.black)
            .padding(.horizontal, 20).padding(.vertical, 13)
            .frame(maxWidth: .infinity)
            .background(Capsule().fill(Color.white.opacity(configuration.isPressed ? 0.82 : 1)))
    }
}

struct HayReelSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(HayReelColor.onSurface)
            .padding(.horizontal, 20).padding(.vertical, 13)
            .frame(maxWidth: .infinity)
            .background(Capsule().fill(Color.white.opacity(configuration.isPressed ? 0.16 : 0.09)))
    }
}

typealias SiloColor = HayReelColor
typealias SiloMetrics = HayReelMetrics
typealias SiloProgressBar = HayReelProgressBar
typealias SiloGlassCapsule = HayReelGlassCapsule
typealias SiloPrimaryButtonStyle = HayReelPrimaryButtonStyle
typealias SiloSecondaryButtonStyle = HayReelSecondaryButtonStyle
