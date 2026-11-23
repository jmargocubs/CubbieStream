import Foundation

@main
struct KyroThemeTests {
    static func main() {
        // The shared selection reads the process's standard defaults. For this unbundled host
        // binary that domain is named after the executable, so a stored choice from an earlier
        // run (or another tool) must not leak into the unconfigured-default checks below.
        UserDefaults.standard.removeObject(forKey: "kyro.appearance.theme")
        precondition(KyroTheme.Hex.background == 0x0D0A14)
        precondition(KyroTheme.Hex.surface == 0x26152F)
        precondition(KyroTheme.Hex.accent == 0x6D417F)
        precondition(KyroTheme.Hex.highlight == 0xC6A1E8)
        precondition(KyroTheme.Hex.burgundy == 0x8E3659)
        precondition(KyroTheme.Hex.textPrimary == 0xF5F0FC)
        precondition(KyroTheme.Hex.textSecondary == 0xA99CB7)

        // A suite distinct from the executable's own standard domain, so writes here never
        // become the shared selection of the next run.
        let suite = "com.cubbiestream.kyrox.tests.theme-selection"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let selection = KyroThemeSelection(defaults: defaults)
        precondition(selection.selectedTheme == .blackOrchid, "Unconfigured users retain Black Orchid")
        selection.selectedTheme = .oceanTeal
        precondition(defaults.string(forKey: "kyro.appearance.theme") == KyroThemeID.oceanTeal.rawValue)
        precondition(KyroThemeSelection(defaults: defaults).selectedTheme == .oceanTeal,
                     "Theme selection survives recreation")

        precondition(KyroThemeID.allCases.count == 6)
        for theme in KyroThemeID.allCases {
            let palette = KyroThemePalette.forTheme(theme)
            precondition(palette.navigation == palette.background)
            precondition(palette.button == palette.accent)
            precondition(palette.playerControl == palette.progress)
            precondition(contrast(palette.textPrimary, palette.background) >= 4.5,
                         "Primary text must meet WCAG AA on \(theme.title)")
            precondition(contrast(palette.textSecondary, palette.background) >= 4.5,
                         "Secondary text must meet WCAG AA on \(theme.title)")
            precondition(contrast(palette.highlight, palette.background) >= 4.5,
                         "Accent text must meet WCAG AA on \(theme.title)")
        }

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
