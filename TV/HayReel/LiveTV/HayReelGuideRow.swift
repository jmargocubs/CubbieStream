import SwiftUI

struct HayReelGuideRow: View {
    let channel: IPTVChannel
    let programs: [EPGProgram]
    let timeline: IPTVGuideTimeline
    let now: Date
    let isFocused: Bool
    /// Programme id currently inspected in the guide programme dock (nil = channel NOW dock).
    var selectedProgramID: String? = nil
    let onSelectProgram: (EPGProgram) -> Void
    let onTune: () -> Void
    let onFocus: () -> Void
    let onToggleFavorite: () -> Void

    var body: some View {
        ZStack(alignment: .leading) {
            Rectangle()
                .fill(isFocused ? HayReelTheme.surfaceElevated.opacity(0.55) : Color.clear)
                .frame(width: timeline.width, height: HayReelTheme.guideRowHeight)

            ForEach(IPTVGuideCell.cells(for: programs, in: timeline)) { cell in
                programButton(cell)
                    .offset(x: cell.x)
            }

            if timeline.interval.contains(now) {
                Rectangle()
                    .fill(HayReelTheme.live.opacity(0.85))
                    .frame(width: 2, height: HayReelTheme.guideRowHeight)
                    .offset(x: timeline.x(for: now))
            }
        }
        .frame(width: timeline.width, height: HayReelTheme.guideRowHeight, alignment: .leading)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(HayReelTheme.border.opacity(0.35))
                .frame(height: 1)
        }
    }

    private func programButton(_ cell: IPTVGuideCell) -> some View {
        let state = IPTVGuideProgramState(cell.program, at: now)
        let cue = HayReelLiveTVPresentation.guideNowCue(programs: programs, at: now)
        let badge = HayReelLiveTVPresentation.scheduleBadge(for: cell.program, cue: cue)
        let isSelected = selectedProgramID == cell.program.id
        return Button {
            onFocus()
            onSelectProgram(cell.program)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                if let badge {
                    Text(badge)
                        .font(.caption2.weight(.heavy))
                        .tracking(0.6)
                        .foregroundStyle(HayReelTheme.accent)
                }
                Text(cell.program.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(HayReelTheme.textPrimary)
                    .lineLimit(1)
                if state == .current, let then = cue.thenCaption {
                    Text(then)
                        .font(.caption2)
                        .foregroundStyle(HayReelTheme.textSecondary)
                        .lineLimit(1)
                } else {
                    Text(IPTVGuideProgramText.status(state, program: cell.program, now: now))
                        .font(.caption2)
                        .foregroundStyle(state == .current ? HayReelTheme.live : HayReelTheme.textSecondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(width: max(48, cell.width - 4), height: HayReelTheme.guideRowHeight - 8, alignment: .leading)
            .background(
                cellBackground(state),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isSelected
                            ? HayReelTheme.accent
                            : (state == .current
                                ? HayReelTheme.live.opacity(0.8)
                                : (badge != nil ? HayReelTheme.accent.opacity(0.7) : HayReelTheme.border.opacity(0.4))),
                        lineWidth: isSelected ? 2 : 1
                    )
            }
        }
        .buttonStyle(.card)
        .focusedValue(\.hayReelFocusedChannelID, channel.id)
        .contextMenu {
            Button(action: onTune) { Label("Watch Channel", systemImage: "play.fill") }
            Button {
                onFocus()
                onSelectProgram(cell.program)
            } label: {
                Label("Programme Details", systemImage: "info.circle")
            }
            Button(action: onToggleFavorite) { Label("Favorite", systemImage: "star") }
        }
    }

    private func cellBackground(_ state: IPTVGuideProgramState) -> Color {
        switch state {
        case .past: HayReelTheme.surface.opacity(0.45)
        case .current: HayReelTheme.secondary.opacity(0.55)
        case .upcoming: HayReelTheme.surface
        }
    }
}
