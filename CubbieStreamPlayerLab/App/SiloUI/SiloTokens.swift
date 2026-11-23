import SwiftUI

// Adapted from Silo (AGPL-3.0-or-later), Copyright (C) 2026 Silo Media L.L.C. and contributors.
// Donor: jmargocubs/Kyro @ ae62d49f8ecb7d4cd4f8ba7a76d98e15b46bf0ca
//   iosApp/iosApp/Theme/Colors.swift      (OLED palette, text/outline/chrome fills; brand colours NOT copied)
//   iosApp/iosApp/Theme/Typography.swift  (siloTitle/Headline/Subheadline/Body/Caption/Small, siloScaledFont)
//   iosApp/iosApp/Theme/SiloTheme.swift   (radii, spacing, card sizes, motion durations — iPhone values)
//   iosApp/iosApp/Components/ProgressBar.swift
//   iosApp/DESIGN_LANGUAGE.md             (monochrome UI, inverted pill buttons, 3-stop gradients)
// Modified for Kyro X (2026-11-23): renamed into the Kyro-local `Silo*` namespace so it never collides
// with KyroTheme; tvOS/macOS branches dropped; the Silo brand orange/blue/red, icon field and
// wordmark colours are intentionally omitted (Silo trademarks). Kyro X branding is unchanged.

/// Silo's monochrome OLED palette. Content supplies the colour; chrome is black, white and greys.
enum SiloColor {
    /// Pure black root background (#000000).
    static let background = Color.black
    /// Barely visible surface (#0A0A0A).
    static let surface = Color(red: 10 / 255, green: 10 / 255, blue: 10 / 255)
    /// Container surface (#0E0F12).
    static let surfaceVariant = Color(red: 14 / 255, green: 15 / 255, blue: 18 / 255)
    /// Elevated containers such as episode cards and chips (#15171C).
    static let surfaceElevated = Color(red: 21 / 255, green: 23 / 255, blue: 28 / 255)
    /// Primary text and primary interactive colour (#EDEDED): the UI's "accent" is its text colour.
    static let onSurface = Color(red: 237 / 255, green: 237 / 255, blue: 237 / 255)
    /// Secondary text: the primary text colour at 60%.
    static let secondaryText = onSurface.opacity(0.6)
    /// Outlines and dividers: white at 12%.
    static let outline = Color.white.opacity(0.12)
    /// Resting pill/chip fill and hairline.
    static let chromeRestingFill = Color.white.opacity(0.07)
    static let chromeRestingBorder = Color.white.opacity(0.09)
    /// Placeholder fill used by skeletons.
    static let skeleton = Color.white.opacity(0.09)
    static let error = Color(red: 176 / 255, green: 0, blue: 32 / 255)
    static let warning = Color(red: 1, green: 193 / 255, blue: 7 / 255)
}

/// Silo's iPhone design tokens.
enum SiloMetrics {
    /// Poster/card corner radius.
    static let cornerRadius: CGFloat = 8
    /// Episode thumbnail corner radius.
    static let smallCornerRadius: CGFloat = 6
    static let cardCornerRadius: CGFloat = 14
    /// Tap target for chrome-free top-bar icons.
    static let topBarIconHitSize: CGFloat = 44
    /// Gap between top-bar action items.
    static let topBarIconSpacing: CGFloat = 2
    static let spacing: CGFloat = 12
    static let padding: CGFloat = 16
    static let smallPadding: CGFloat = 8
    static let largePadding: CGFloat = 24
    /// Screen gutter.
    static let safePadding: CGFloat = 16
    /// A true 2:3 poster at Home's size; grids shrink cards to three columns but keep the shape.
    static let posterCardWidth: CGFloat = 132
    static let posterCardHeight: CGFloat = 198
    static let thumbnailCardWidth: CGFloat = 160
    static let thumbnailCardHeight: CGFloat = 90
    static let fastDuration: Double = 0.12
    static let normalDuration: Double = 0.20
    static let slowDuration: Double = 0.30
    static let springAnimation = Animation.spring(response: 0.35, dampingFraction: 0.85)
}

extension Font {
    /// Large screen titles ("Movies", "TV Shows").
    static let siloTitle = Font.title3.bold()
    /// Section headlines ("Continue Watching").
    static let siloHeadline = Font.headline
    static let siloSubheadline = Font.subheadline.bold()
    static let siloBody = Font.body
    static let siloCaption = Font.caption
    static let siloSmall = Font.caption2
}

extension View {
    /// A system font with an exact point size that still follows Dynamic Type relative to `textStyle`.
    func siloScaledFont(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design? = nil,
                        relativeTo textStyle: Font.TextStyle) -> some View {
        modifier(SiloScaledSystemFont(size: size, weight: weight, design: design, textStyle: textStyle))
    }
}

private struct SiloScaledSystemFont: ViewModifier {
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

/// A thin 0...1 watch-progress bar: white fill on a translucent track, no accent colour.
struct SiloProgressBar: View {
    let value: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2).fill(Color.white.opacity(0.2)).frame(height: 3)
                RoundedRectangle(cornerRadius: 2).fill(SiloColor.onSurface)
                    .frame(width: geo.size.width * min(max(value, 0), 1), height: 3)
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }
}

/// Glass capsule used by Silo's control chips and filter chips (`siloGlass(in: .capsule)`), drawn
/// with the system material so it reads over any artwork.
struct SiloGlassCapsule: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(SiloColor.chromeRestingBorder, lineWidth: 1))
    }
}

extension View {
    func siloGlassCapsule() -> some View { modifier(SiloGlassCapsule()) }
}

/// Silo's inverted primary button: a white capsule with dark text.
struct SiloPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(Color.black)
            .padding(.horizontal, 18).padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .background(Capsule().fill(Color.white.opacity(configuration.isPressed ? 0.8 : 1)))
    }
}

/// Silo's secondary button: a translucent capsule with light text.
struct SiloSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(SiloColor.onSurface)
            .padding(.horizontal, 18).padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .background(Capsule().fill(Color.white.opacity(configuration.isPressed ? 0.18 : 0.10)))
    }
}
