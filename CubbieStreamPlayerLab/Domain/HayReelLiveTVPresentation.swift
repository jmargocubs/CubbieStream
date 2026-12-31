import Foundation

/// Live TV guide / tune chrome helpers for HayReel.
/// Behavior-only presentation rules — no Silo or fork UI code.
enum HayReelLiveTVPresentation {
    /// User-visible notice after a live tune attempt.
    enum TuneNotice: Equatable, Sendable {
        case failoverInProgress(String)
        case failed(String)

        var text: String {
            switch self {
            case .failoverInProgress(let text), .failed(let text): return text
            }
        }

        var isFailure: Bool {
            if case .failed = self { return true }
            return false
        }

        /// Classifies coordinator `pictureInPictureMessage` for Live TV banners and player chrome.
        static func classify(_ message: String?) -> TuneNotice? {
            let trimmed = message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !trimmed.isEmpty else { return nil }
            if trimmed.localizedCaseInsensitiveContains("Trying next stream") {
                return .failoverInProgress(trimmed)
            }
            return .failed(trimmed)
        }
    }

    /// Minutes (or hours) left on a current programme, e.g. "12 min left".
    static func remainingText(for program: EPGProgram, at now: Date) -> String {
        remainingText(end: program.endDate, at: now)
    }

    static func remainingText(end: Date, at now: Date) -> String {
        let minutes = max(0, Int((end.timeIntervalSince(now) / 60).rounded(.up)))
        if minutes < 60 { return "\(minutes) min left" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours) hr left" : "\(hours) hr \(rest) min left"
    }

    /// Compact Now caption for channel-column / quick-tune rails.
    static func nowCaption(title: String, remaining: String?) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return remaining ?? "" }
        guard let remaining, !remaining.isEmpty else { return trimmed }
        return "\(trimmed) · \(remaining)"
    }

    /// Next playable channel after `current` in route order (guide / favorites / list).
    static func nextPlayableChannel(after current: IPTVChannel, in channels: [IPTVChannel]) -> IPTVChannel? {
        guard let index = channels.firstIndex(where: {
            $0.id == current.id && $0.providerID == current.providerID
        }) else {
            return channels.first {
                $0.streamURL != nil
                    && ($0.id != current.id || $0.providerID != current.providerID)
            }
        }
        return channels.suffix(from: index + 1).first { $0.streamURL != nil }
    }

    static func failedTuneBannerTitle(channelName: String?) -> String {
        let name = channelName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if name.isEmpty { return "Couldn't play this channel" }
        return "Couldn't play \(name)"
    }
}
