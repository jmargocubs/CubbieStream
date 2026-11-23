import Foundation

@MainActor
final class UnifiedPlaybackFallbackController {
    enum Action: Equatable {
        case start(candidate: UnifiedAvailability, remainingCount: Int)
        case exhausted(lastError: String)
        case manualPrompt(reason: String)
    }

    let playable: UnifiedLibraryItem
    let preferences: UnifiedSourcePreferences
    let isManualSelection: Bool
    private(set) var triedProviderIDs: Set<UnifiedProviderID>
    private(set) var currentAvailability: UnifiedAvailability?

    init(playable: UnifiedLibraryItem,
         preferences: UnifiedSourcePreferences,
         isManualSelection: Bool = false) {
        self.playable = playable
        self.preferences = preferences
        self.isManualSelection = isManualSelection
        self.triedProviderIDs = []
    }

    /// Selects the initial availability according to policy and user preferences.
    func initialSelection(override: UnifiedProviderID? = nil) -> UnifiedAvailability? {
        if let override {
            currentAvailability = UnifiedSourceSelectionPolicy.manualOverride(providerID: override, among: playable.availability)
            if let chosen = currentAvailability { triedProviderIDs.insert(chosen.providerID) }
            return currentAvailability
        }
        guard let decision = UnifiedSourceSelectionPolicy.decide(among: playable.availability, preferences: preferences) else {
            return nil
        }
        switch decision {
        case .ask:
            return nil
        case .selected(let score, _):
            let chosen = playable.availability.first { $0.providerID == score.providerID }
            currentAvailability = chosen
            if let chosen { triedProviderIDs.insert(chosen.providerID) }
            return chosen
        case .preferredUnavailable:
            return nil
        }
    }

    /// Evaluates whether bounded startup fallback can proceed to the next eligible provider.
    func handleStartupFailure(error: String) -> Action {
        // 1. Explicit manual selections and 'Ask Every Time' mode must never be overridden silently
        if isManualSelection || preferences.mode == .ask {
            return .manualPrompt(reason: "Startup failed for manually selected source: \(error)")
        }
        // 2. User preference disallows fallback
        if !preferences.allowsFallback {
            return .exhausted(lastError: error)
        }
        // 3. Find remaining playable candidates that haven't been tried yet
        let remaining = playable.availability.filter { $0.isPlayable && !triedProviderIDs.contains($0.providerID) }
        guard !remaining.isEmpty else {
            return .exhausted(lastError: error)
        }
        let nextCandidate: UnifiedAvailability?
        if let fallbackID = preferences.fallbackProviderID,
           let explicitlyPreferredFallback = remaining.first(where: { $0.providerID == fallbackID }) {
            nextCandidate = explicitlyPreferredFallback
        } else if let decision = UnifiedSourceSelectionPolicy.decide(among: remaining, preferences: preferences) {
            switch decision {
            case .selected(let score, _):
                nextCandidate = remaining.first { $0.providerID == score.providerID }
            case .ask(let scores), .preferredUnavailable(_, let scores):
                nextCandidate = scores.first.flatMap { score in remaining.first { $0.providerID == score.providerID } }
            }
        } else {
            nextCandidate = remaining.first
        }
        guard let chosen = nextCandidate else {
            return .exhausted(lastError: error)
        }
        // 4. Mark candidate tried and advance
        triedProviderIDs.insert(chosen.providerID)
        currentAvailability = chosen
        return .start(candidate: chosen, remainingCount: remaining.count - 1)
    }
}
