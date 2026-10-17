import Foundation

@main
struct KyroThemeTests {
    static func main() {
        precondition(KyroTheme.Hex.background == 0x0D0A14)
        precondition(KyroTheme.Hex.surface == 0x26152F)
        precondition(KyroTheme.Hex.accent == 0x6D417F)
        precondition(KyroTheme.Hex.highlight == 0xC6A1E8)
        precondition(KyroTheme.Hex.burgundy == 0x8E3659)
        precondition(KyroTheme.Hex.textPrimary == 0xF5F0FC)
        precondition(KyroTheme.Hex.textSecondary == 0xA99CB7)

        for (foreground, background) in [
            (KyroTheme.Hex.textPrimary, KyroTheme.Hex.background),
            (KyroTheme.Hex.textSecondary, KyroTheme.Hex.background),
            (KyroTheme.Hex.highlight, KyroTheme.Hex.surface),
            (KyroTheme.Hex.textPrimary, KyroTheme.Hex.accent)
        ] {
            precondition(contrast(foreground, background) >= 4.5,
                         "Brand text must meet WCAG AA contrast")
        }
        print("Kyro theme tests passed")
    }

    private static func luminance(_ hex: UInt32) -> Double {
        let channels = [16, 8, 0].map { shift -> Double in
            let value = Double((hex >> shift) & 0xFF) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return channels[0] * 0.2126 + channels[1] * 0.7152 + channels[2] * 0.0722
    }

    private static func contrast(_ first: UInt32, _ second: UInt32) -> Double {
        let values = [luminance(first), luminance(second)].sorted()
        return (values[1] + 0.05) / (values[0] + 0.05)
    }
}
