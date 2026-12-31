import SwiftUI

struct LiveTVClassicDock: View {
    @Binding var selection: LiveTVMode
    var usesAccessoryGlass = false

    var body: some View {
        HStack(spacing: 2) {
            ForEach(LiveTVMode.allCases) { destination in
                let active = destination == selection
                Button { selection = destination } label: {
                    VStack(spacing: 2) {
                        Image(systemName: destination.icon(selected: active)).font(.system(size: 16, weight: .semibold))
                        Text(destination.rawValue).font(.system(size: 10, weight: active ? .semibold : .medium))
                            .lineLimit(1).minimumScaleFactor(0.72)
                    }
                    .foregroundStyle(active ? IPTVPalette.highlight : IPTVPalette.textSecondary)
                    .frame(maxWidth: 65, minHeight: 44)
                    .background { if active { Capsule().fill(IPTVPalette.highlight.opacity(0.16)) } }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(destination.rawValue)
                .accessibilityIdentifier("iptv.destination.\(destination.rawValue.lowercased())")
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .background {
            if !usesAccessoryGlass {
                Capsule().fill(.ultraThinMaterial)
                    .overlay(Capsule().strokeBorder(HayReelColor.outline, lineWidth: 1))
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Live TV navigation")
    }
}
