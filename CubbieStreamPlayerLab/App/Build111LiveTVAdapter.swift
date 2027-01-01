import SwiftUI

enum IPTVPalette {
    static var background: Color { KyroTheme.background }
    static var surface: Color { KyroTheme.surface }
    static var accent: Color { KyroTheme.accent }
    static var highlight: Color { KyroTheme.highlight }
    static var textPrimary: Color { KyroTheme.textPrimary }
    static var textSecondary: Color { KyroTheme.textSecondary }
    static var burgundy: Color { KyroTheme.burgundy }
}

/// HayReel's inline search keeps the caller's stored query and active state; the system
/// text field owns editing and keyboard focus.
struct Build111LiveTVChannelSearchField: View {
    @Binding var text: String
    @Binding var isActive: Bool
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(IPTVPalette.textSecondary)
                .accessibilityHidden(true)
            TextField("Search channels", text: $text)
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .submitLabel(.search)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("liveTVChannelSearch")
            if !text.isEmpty {
                Button {
                    text.removeAll()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(IPTVPalette.textSecondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
            if isActive {
                Button {
                    text.removeAll()
                    isActive = false
                } label: {
                    Text("Cancel").frame(minHeight: 44)
                }
            }
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .background(IPTVPalette.background)
        .onChange(of: isActive, initial: true) { _, requested in
            guard isFocused != requested else { return }
            isFocused = requested
        }
        .onChange(of: isFocused) { _, focused in
            guard isActive != focused else { return }
            isActive = focused
        }
    }
}

// Thin presentation adapters for the Kyro-original Build 111 Home components.
// The provider/service/player models remain owned by Kyro X. No guide fetches or catalog scans
// are performed by these value adapters. Theme roles intentionally follow the user's X theme.
enum Build111LiveTVAccent {
    static var primary: Color { IPTVPalette.accent }
    static var primaryText: Color { IPTVPalette.highlight }
    static var depth: Color { IPTVPalette.burgundy }
    static var live: Color { .pink }
    static var ember: Color { .orange }
}

enum Build111LiveTVSurface {
    static var tile: Color { IPTVPalette.surface }
    static var row: Color { IPTVPalette.surface }
    static var canvas: Color { IPTVPalette.background }
    static var pastProgram: Color { IPTVPalette.surface.opacity(0.55) }
    static var upcomingProgram: Color { IPTVPalette.surface }
}

struct Build111LiveTVProgramPair {
    let current: EPGProgram?
    let next: EPGProgram?
}

enum Build111LiveTVBrowserFilters {
    case channels, favorites, category(String)
}

/// Build 111's deterministic brand fallback and gradient, without importing its Nuke image
/// sampler. Logo sampling/cache work belongs to the independent artwork workstream.
struct Build111LiveTVBrandSurface: View {
    let channel: IPTVChannel
    var angle: UnitPoint = .topTrailing

    var body: some View {
        let colors: [UInt32] = [0x010D9F, 0x0B1F6B, 0x1D4ED8, 0x0F766E,
                                0xB91C1C, 0x9A3412, 0xA30A34, 0x334155]
        let hash = channel.name.lowercased().utf8.reduce(UInt32(2_166_136_261)) { ($0 ^ UInt32($1)) &* 16_777_619 }
        let base = KyroTheme.color(colors[Int(hash % UInt32(colors.count))])
        LinearGradient(colors: [base, base.mix(with: .black, by: 0.55), KyroTheme.color(0x08080B)],
                       startPoint: angle, endPoint: UnitPoint(x: 1 - angle.x, y: 1 - angle.y))
    }
}

/// Uses the existing logo interface, not a second image loader/cache.
struct Build111LiveTVLogoMark: View {
    let channel: IPTVChannel
    let size: CGSize

    var body: some View {
        IPTVChannelArtwork(channel: channel)
            .frame(width: size.width, height: size.height)
            .accessibilityHidden(true)
    }
}

// Direct port of LiveTVInlinePlayerChrome.swift's compact action capsule (32pt visual,
// 44pt hit area). Callbacks retain the existing PlaybackCoordinator.
struct Build111LiveTVInlinePillButton: View {
    let title: String
    let symbol: String
    var tint: Color = IPTVPalette.textPrimary
    var identifier: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label { Text(title).lineLimit(1) } icon: { Image(systemName: symbol).foregroundStyle(tint) }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(IPTVPalette.textPrimary)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(Build111LiveTVSurface.row, in: Capsule())
                .overlay { Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 1) }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier ?? title)
    }
}
