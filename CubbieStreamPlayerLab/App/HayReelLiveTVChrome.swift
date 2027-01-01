import SwiftUI

/// Theme aliases used across Live TV. Screens read these, not a second palette.
enum IPTVPalette {
    static var background: Color { KyroTheme.background }
    static var surface: Color { KyroTheme.surface }
    static var accent: Color { KyroTheme.accent }
    static var highlight: Color { KyroTheme.highlight }
    static var textPrimary: Color { KyroTheme.textPrimary }
    static var textSecondary: Color { KyroTheme.textSecondary }
    static var burgundy: Color { KyroTheme.burgundy }
}

/// Channel search field. Focus and `isActive` stay aligned, including the value at first appearance.
struct HayReelLiveTVChannelSearchField: View {
    @Binding var text: String
    @Binding var isActive: Bool
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(IPTVPalette.textSecondary)
                    .accessibilityHidden(true)
                TextField("Search channels", text: $text)
                    .focused($focused)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .foregroundStyle(IPTVPalette.textPrimary)
                    .accessibilityIdentifier("liveTVChannelSearch")
                if !text.isEmpty {
                    Button {
                        text = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(IPTVPalette.textSecondary)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, text.isEmpty ? 12 : 0)
            .frame(maxWidth: .infinity, minHeight: 44)
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(IPTVPalette.textSecondary.opacity(0.45), lineWidth: 1)
            }
            if isActive {
                Button("Cancel") {
                    text = ""
                    isActive = false
                }
                .buttonStyle(.plain)
                .foregroundStyle(IPTVPalette.textPrimary)
                .fixedSize()
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 44)
        .background(IPTVPalette.background)
        .onChange(of: isActive, initial: true) { _, active in
            if focused != active { focused = active }
        }
        .onChange(of: focused) { _, value in
            if isActive != value { isActive = value }
        }
    }
}
