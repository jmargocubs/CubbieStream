import SwiftUI

/// Focus-first channel-number keypad for Apple TV Live TV.
/// Digits build a buffer; exact unique matches auto-tune after settle.
struct HayReelChannelNumberPadView: View {
    let channels: [IPTVChannel]
    var onTune: (IPTVChannel) -> Void
    var onClose: () -> Void

    @State private var digits = ""
    @State private var settleTask: Task<Void, Never>?
    @FocusState private var focusedDigit: String?

    private var entry: HayReelLiveTVPresentation.ChannelNumberEntry {
        HayReelLiveTVPresentation.channelNumberEntry(digits: digits, in: channels)
    }

    var body: some View {
        VStack(spacing: 28) {
            VStack(spacing: 10) {
                Text("CHANNEL")
                    .font(.caption.weight(.heavy))
                    .tracking(1.2)
                    .foregroundStyle(HayReelTheme.accent)
                Text(entry.displayDigits)
                    .font(.system(size: 72, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(HayReelTheme.textPrimary)
                    .accessibilityIdentifier("hayreel.live.channelPad.digits")
                Text(entry.statusLine)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(HayReelTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .frame(maxWidth: 520)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(entry.accessibilityLabel)

            digitGrid

            HStack(spacing: 20) {
                Button("Clear") {
                    clearDigits()
                }
                .buttonStyle(.bordered)

                Button("Backspace") {
                    digits = HayReelLiveTVPresentation.deleteChannelNumberDigit(buffer: digits)
                    scheduleSettleIfNeeded()
                }
                .buttonStyle(.bordered)
                .disabled(digits.isEmpty)

                Button("Tune") {
                    tuneMatched()
                }
                .buttonStyle(.borderedProminent)
                .disabled(entry.match.channel == nil)
                .tint(HayReelTheme.live)

                Button("Close", role: .cancel) {
                    settleTask?.cancel()
                    onClose()
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(40)
        .frame(maxWidth: 640)
        .background(HayReelTheme.surface.opacity(0.96), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .stroke(HayReelTheme.border, lineWidth: 1)
        )
        .accessibilityIdentifier("hayreel.live.channelPad")
        .onAppear {
            focusedDigit = "1"
        }
        .onDisappear {
            settleTask?.cancel()
        }
    }

    private var digitGrid: some View {
        let rows: [[String]] = [
            ["1", "2", "3"],
            ["4", "5", "6"],
            ["7", "8", "9"],
            ["0"],
        ]
        return VStack(spacing: 16) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 16) {
                    ForEach(row, id: \.self) { digit in
                        Button {
                            appendDigit(digit)
                        } label: {
                            Text(digit)
                                .font(.title.weight(.bold))
                                .monospacedDigit()
                                .frame(width: 88, height: 72)
                        }
                        .buttonStyle(.card)
                        .focused($focusedDigit, equals: digit)
                        .accessibilityLabel("Digit \(digit)")
                        .accessibilityIdentifier("hayreel.live.channelPad.digit.\(digit)")
                    }
                }
            }
        }
        .focusSection()
    }

    private func appendDigit(_ digit: String) {
        let next = HayReelLiveTVPresentation.appendChannelNumberDigit(buffer: digits, digit: digit)
        guard next != digits || !digit.isEmpty else { return }
        digits = next
        scheduleSettleIfNeeded()
    }

    private func clearDigits() {
        settleTask?.cancel()
        digits = ""
    }

    private func scheduleSettleIfNeeded() {
        settleTask?.cancel()
        let snapshot = digits
        let match = HayReelLiveTVPresentation.matchChannelNumber(snapshot, in: channels)
        guard match.shouldAutoTune else { return }
        settleTask = Task { @MainActor in
            let delay = HayReelLiveTVPresentation.channelNumberSettleSeconds
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, digits == snapshot else { return }
            tuneMatched()
        }
    }

    private func tuneMatched() {
        settleTask?.cancel()
        let match = HayReelLiveTVPresentation.matchChannelNumber(digits, in: channels)
        guard let channel = match.channel else { return }
        onTune(channel)
        onClose()
    }
}

/// Dimmed full-screen host for the channel-number pad.
struct HayReelChannelNumberPadOverlay: View {
    let channels: [IPTVChannel]
    var onTune: (IPTVChannel) -> Void
    var onClose: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()
                .onTapGesture(perform: onClose)
            HayReelChannelNumberPadView(
                channels: channels,
                onTune: onTune,
                onClose: onClose
            )
        }
    }
}
