import SwiftUI

/// Settings hub for HayReel Understory preferences and cue preview.
struct HayReelUnderstoryHubView: View {
    @Bindable var store: HayReelUnderstoryStore
    @State private var previewTime: TimeInterval = 90

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: HayReelMetrics.largePadding) {
                header
                enableCard
                densitySection
                styleSection
                languageSection
                spoilerSection
                previewSection
                if let message = store.statusMessage, !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(HayReelColor.secondaryText)
                }
            }
            .padding(.horizontal, HayReelMetrics.padding)
            .padding(.top, HayReelMetrics.smallPadding)
            .padding(.bottom, HayReelMetrics.largePadding)
        }
        .background(HayReelColor.background.ignoresSafeArea())
        .navigationTitle("Understory")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(HayReelColor.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .onAppear {
            if store.session == nil {
                store.loadPreviewSample()
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("UNDERSTORY")
                .font(.caption.bold())
                .tracking(1.2)
                .foregroundStyle(HayReelColor.secondaryText)
            Text("AI-style story captions")
                .font(.hayHeadline)
                .foregroundStyle(HayReelColor.onSurface)
            Text("Contextual cards during playback. On-device cues use title metadata today; a remote AI provider can replace them later.")
                .font(.caption)
                .foregroundStyle(HayReelColor.secondaryText)
        }
    }

    private var enableCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: Binding(
                get: { store.preferences.isEnabled },
                set: { store.setEnabled($0) }
            )) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Show Understory while watching")
                        .font(.haySubheadline)
                        .foregroundStyle(HayReelColor.onSurface)
                    Text(store.preferences.isEnabled ? "Cards appear over video" : "Off")
                        .font(.caption)
                        .foregroundStyle(HayReelColor.secondaryText)
                }
            }
            .tint(HayReelColor.onSurface)

            Toggle(isOn: Binding(
                get: { store.preferences.showDuringControlsHidden },
                set: { value in store.updatePreferences { $0.showDuringControlsHidden = value } }
            )) {
                Text("Keep cards visible when controls hide")
                    .font(.subheadline)
                    .foregroundStyle(HayReelColor.onSurface)
            }
            .tint(HayReelColor.onSurface)
            .disabled(!store.preferences.isEnabled)
        }
        .padding(HayReelMetrics.padding)
        .background(HayReelColor.surface, in: RoundedRectangle(cornerRadius: HayReelMetrics.cornerRadius))
    }

    private var densitySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("DENSITY")
            HStack(spacing: 8) {
                ForEach(HayReelUnderstoryDensity.allCases) { density in
                    choiceChip(
                        title: density.title,
                        detail: density.detail,
                        selected: store.preferences.density == density
                    ) {
                        store.updatePreferences { $0.density = density }
                    }
                }
            }
        }
    }

    private var styleSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("STYLE")
            HStack(spacing: 8) {
                ForEach(HayReelUnderstoryStyle.allCases) { style in
                    choiceChip(
                        title: style.title,
                        detail: nil,
                        systemImage: style.systemImage,
                        selected: store.preferences.style == style
                    ) {
                        store.updatePreferences { $0.style = style }
                    }
                }
            }
        }
    }

    private var languageSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("LANGUAGE")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(HayReelUnderstoryLanguage.allCases) { language in
                        choiceChip(
                            title: language.title,
                            detail: nil,
                            selected: store.preferences.language == language
                        ) {
                            store.updatePreferences { $0.language = language }
                        }
                    }
                }
            }
        }
    }

    private var spoilerSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("SPOILERS")
            Toggle(isOn: Binding(
                get: { store.preferences.spoilerSafe },
                set: { value in store.updatePreferences { $0.spoilerSafe = value } }
            )) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Spoiler-safe mode")
                        .font(.haySubheadline)
                        .foregroundStyle(HayReelColor.onSurface)
                    Text(store.preferences.spoilerSafe
                         ? "Hides plot-revealing cards"
                         : "Full synopsis cards may appear")
                        .font(.caption)
                        .foregroundStyle(HayReelColor.secondaryText)
                }
            }
            .tint(HayReelColor.onSurface)
            .padding(HayReelMetrics.padding)
            .background(HayReelColor.surface, in: RoundedRectangle(cornerRadius: HayReelMetrics.cornerRadius))
        }
    }

    private var previewSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("PREVIEW")
            HStack {
                Text(store.session?.title ?? "Sample")
                    .font(.haySubheadline)
                    .foregroundStyle(HayReelColor.onSurface)
                Spacer()
                Text("\(store.visibleCueCount) visible · \(store.cueCount) total")
                    .font(.caption)
                    .foregroundStyle(HayReelColor.secondaryText)
            }

            if let session = store.session, session.durationSeconds > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Scrub preview")
                            .font(.caption)
                            .foregroundStyle(HayReelColor.secondaryText)
                        Spacer()
                        Text(formatClock(previewTime))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(HayReelColor.onSurface)
                    }
                    Slider(
                        value: $previewTime,
                        in: 0...max(60, session.durationSeconds * 0.35),
                        step: 5
                    )
                    .tint(HayReelColor.onSurface)
                }
            }

            let cue = store.cue(at: previewTime)
                ?? store.session.flatMap {
                    HayReelUnderstoryPresentation.visibleCues(in: $0, preferences: store.preferences).first
                }

            if let cue {
                HayReelUnderstoryCard(cue: cue, style: store.preferences.style)
            } else {
                Text("Enable Understory to preview cards.")
                    .font(.caption)
                    .foregroundStyle(HayReelColor.secondaryText)
            }

            Button("Reload sample cues") {
                store.loadPreviewSample()
                previewTime = 90
            }
            .buttonStyle(.bordered)
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.caption.bold())
            .tracking(1.1)
            .foregroundStyle(HayReelColor.secondaryText)
    }

    private func choiceChip(
        title: String,
        detail: String?,
        systemImage: String? = nil,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    if let systemImage {
                        Image(systemName: systemImage)
                            .font(.caption)
                    }
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                }
                if let detail {
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(selected ? HayReelColor.onSurface.opacity(0.8) : HayReelColor.secondaryText)
                }
            }
            .foregroundStyle(selected ? HayReelColor.onSurface : HayReelColor.secondaryText)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                selected ? HayReelColor.surfaceElevated : HayReelColor.surface,
                in: RoundedRectangle(cornerRadius: 12)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(selected ? HayReelColor.outline : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func formatClock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let m = total / 60
        let s = total % 60
        return String(format: "%d:%02d", m, s)
    }
}

struct HayReelUnderstoryCard: View {
    let cue: HayReelUnderstoryCue
    var style: HayReelUnderstoryStyle = .storyCard

    var body: some View {
        switch style {
        case .captionStrip:
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: cue.kind.systemImage)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(HayReelColor.onSurface)
                VStack(alignment: .leading, spacing: 2) {
                    Text(cue.headline.uppercased())
                        .font(.caption2.weight(.bold))
                        .tracking(0.8)
                        .foregroundStyle(HayReelColor.secondaryText)
                    Text(cue.body)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.black.opacity(0.55), in: Capsule())
        case .storyCard:
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: cue.kind.systemImage)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(HayReelColor.onSurface)
                    Text(cue.kind.title.uppercased())
                        .font(.caption2.weight(.bold))
                        .tracking(1.0)
                        .foregroundStyle(HayReelColor.secondaryText)
                    if cue.isSpoiler {
                        Text("SPOILER")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.35), in: Capsule())
                            .foregroundStyle(.white)
                    }
                    Spacer(minLength: 0)
                }
                Text(cue.headline)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Text(cue.body)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.82))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 16)
                    .fill(Color.black.opacity(0.62))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16)
                            .stroke(Color.white.opacity(0.14), lineWidth: 1)
                    )
            )
        }
    }
}

/// Compact player overlay that shows the active Understory cue.
struct HayReelUnderstoryPlayerChrome: View {
    @Bindable var store: HayReelUnderstoryStore
    var currentTime: TimeInterval
    var controlsVisible: Bool

    var body: some View {
        Group {
            if store.preferences.isEnabled,
               store.preferences.showDuringControlsHidden || controlsVisible,
               let cue = store.cue(at: currentTime) {
                HayReelUnderstoryCard(cue: cue, style: store.preferences.style)
                    .padding(.horizontal, 16)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: store.cue(at: currentTime)?.id)
    }
}
