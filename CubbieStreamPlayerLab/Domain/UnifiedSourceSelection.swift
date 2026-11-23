import Foundation
import Observation

enum UnifiedSourceMode: String, Codable, CaseIterable, Sendable { case ask, preferred, smartAuto }
enum UnifiedSourcePriority: String, Codable, CaseIterable, Sendable { case quality, compatibility, dataSaving }

extension UnifiedSourceMode {
    var title: String {
        switch self {
        case .ask: "Ask Every Time"
        case .preferred: "Preferred Source"
        case .smartAuto: "Smart Auto"
        }
    }
}

struct UnifiedSourceReliability: Codable, Hashable, Sendable {
    var successfulStarts: Int = 0
    var failedStarts: Int = 0
    var medianStartupMilliseconds: Int?
}

struct UnifiedSourcePreferences: Codable, Equatable, Sendable {
    var mode: UnifiedSourceMode = .smartAuto
    var priority: UnifiedSourcePriority = .quality
    var preferredProviderID: UnifiedProviderID?
    var fallbackProviderID: UnifiedProviderID?
    var allowsFallback = true
    var reliabilityByProvider: [UnifiedProviderID: UnifiedSourceReliability] = [:]
}

protocol UnifiedSourcePreferenceStorage: Sendable {
    func load() -> UnifiedSourcePreferences
    func save(_ preferences: UnifiedSourcePreferences)
}

final class UserDefaultsUnifiedSourcePreferenceStorage: UnifiedSourcePreferenceStorage, @unchecked Sendable {
    private let defaults: UserDefaults
    private let key: String
    private let lock = NSLock()
    init(defaults: UserDefaults = .standard, key: String = "kyrox.unifiedSourcePreferences.v1") { self.defaults = defaults; self.key = key }
    func load() -> UnifiedSourcePreferences {
        lock.lock(); defer { lock.unlock() }
        guard let data = defaults.data(forKey: key), let value = try? JSONDecoder().decode(UnifiedSourcePreferences.self, from: data) else { return UnifiedSourcePreferences() }
        return value
    }
    func save(_ preferences: UnifiedSourcePreferences) {
        lock.lock(); defer { lock.unlock() }
        if let data = try? JSONEncoder().encode(preferences) { defaults.set(data, forKey: key) }
    }
}

struct UnifiedSourceScore: Equatable, Sendable { let providerID: UnifiedProviderID; let score: Int; let reasons: [String] }
enum UnifiedSourceDecision: Equatable, Sendable {
    case ask([UnifiedSourceScore])
    case selected(UnifiedSourceScore, alternatives: [UnifiedSourceScore])
    case preferredUnavailable(UnifiedProviderID, manualAlternatives: [UnifiedSourceScore])
}

enum UnifiedSourceSelectionPolicy {
    /// A per-attempt choice: the caller passes it into one playback resolution and does not save it.
    static func manualOverride(providerID: UnifiedProviderID, among candidates: [UnifiedAvailability]) -> UnifiedAvailability? {
        candidates.first { $0.providerID == providerID && $0.isPlayable }
    }

    static func decide(among candidates: [UnifiedAvailability], preferences: UnifiedSourcePreferences) -> UnifiedSourceDecision? {
        let playable = candidates.filter(\.isPlayable)
        guard !playable.isEmpty else { return nil }
        var scores: [UnifiedSourceScore] = []
        for candidate in playable {
            var score = 0, reasons: [String] = []
            if candidate.providerID == preferences.preferredProviderID { score += 12; reasons.append("preferred source") }
            let quality = candidate.quality?.height
            let bitrate = candidate.quality?.bitrate
            switch preferences.priority {
            case .quality:
                if let quality { score += min(40, max(0, quality / 30)); reasons.append("reported \(quality)p") }
                if let bitrate { score += min(12, Int(bitrate / 2_000_000)); reasons.append("reported bitrate") }
            case .compatibility:
                if candidate.compatibility?.directPlay == true { score += 35; reasons.append("reported direct play") }
                else if candidate.compatibility?.directPlay == false { score -= 8; reasons.append("transcode indicated") }
                if let codecs = candidate.compatibility?.codecs, !codecs.isEmpty { score += 3; reasons.append("reported codecs") }
            case .dataSaving:
                if let bytes = candidate.dataCost?.estimatedBytes, bytes > 0 { score += max(-30, 30 - Int(min(60, bytes / 500_000_000))); reasons.append("reported size") }
                if let bitrate { score += max(-20, 20 - Int(min(40, bitrate / 1_000_000))); reasons.append("reported bitrate") }
            }
            if let history = preferences.reliabilityByProvider[candidate.providerID] {
                let attempts = history.successfulStarts + history.failedStarts
                if attempts > 0 { score += max(-15, min(15, (history.successfulStarts - history.failedStarts) * 3)); reasons.append("start history") }
                if let startup = history.medianStartupMilliseconds { score += max(-8, 8 - startup / 1_000); reasons.append("startup history") }
            }
            scores.append(UnifiedSourceScore(providerID: candidate.providerID, score: score, reasons: reasons))
        }
        scores.sort {
            if $0.score == $1.score { return $0.providerID.rawValue < $1.providerID.rawValue }
            return $0.score > $1.score
        }
        switch preferences.mode {
        case .ask: return .ask(scores)
        case .preferred:
            if let preferred = scores.first(where: { $0.providerID == preferences.preferredProviderID }) { return .selected(preferred, alternatives: scores.filter { $0 != preferred }) }
            guard let preferredID = preferences.preferredProviderID else { return .ask(scores) }
            if preferences.allowsFallback {
                if let fallback = scores.first(where: { $0.providerID == preferences.fallbackProviderID }) ?? scores.first {
                    return .selected(fallback, alternatives: scores.filter { $0 != fallback })
                }
            }
            return .preferredUnavailable(preferredID, manualAlternatives: scores)
        case .smartAuto:
            guard let best = scores.first else { return nil }
            return .selected(best, alternatives: scores.dropFirst().map { $0 })
        }
    }

    /// Called by the integration layer after a failed attempt; it never changes a running source.
    static func fallback(afterFailedProvider failed: UnifiedProviderID, among candidates: [UnifiedAvailability], preferences: UnifiedSourcePreferences) -> UnifiedAvailability? {
        guard preferences.allowsFallback else { return nil }
        if let fallbackID = preferences.fallbackProviderID,
           fallbackID != failed,
           let fallback = candidates.first(where: { $0.providerID == fallbackID && $0.isPlayable }) { return fallback }
        return candidates.first(where: { $0.providerID != failed && $0.isPlayable })
    }
}

/// Persistence API intended for a lead-owned settings entry point; UI integration is additive.
@MainActor @Observable final class UnifiedSourceSettingsModel {
    var preferences: UnifiedSourcePreferences { didSet { storage.save(preferences) } }
    private let storage: any UnifiedSourcePreferenceStorage
    init(storage: any UnifiedSourcePreferenceStorage = UserDefaultsUnifiedSourcePreferenceStorage()) {
        self.storage = storage; self.preferences = storage.load()
    }
    func recordStart(providerID: UnifiedProviderID, succeeded: Bool, startupMilliseconds: Int? = nil) {
        var value = preferences.reliabilityByProvider[providerID] ?? UnifiedSourceReliability()
        if succeeded { value.successfulStarts += 1 } else { value.failedStarts += 1 }
        if let startupMilliseconds, startupMilliseconds >= 0 { value.medianStartupMilliseconds = startupMilliseconds }
        preferences.reliabilityByProvider[providerID] = value
    }
}
