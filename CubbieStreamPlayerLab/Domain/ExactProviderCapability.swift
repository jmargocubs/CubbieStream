import Foundation

/// Verdict on whether the active server honors the exact provider-ID filter used by
/// `exactProviderLookup`. Distinct states keep a failed request from being remembered
/// as an unsupported server.
enum ExactProviderCapability: Equatable, Sendable {
    /// No settled answer yet: the control query still has to run.
    case unknown
    /// A known-positive control item came back exactly, so exact queries are honored.
    case supported
    /// A known-positive control item did not come back exactly, so the filter is ignored.
    case unsupported
}

/// Capability verdicts for one server, user, and library-kind scope. Only settled answers are
/// recorded: a control query that did not answer leaves the state unknown, so a timeout, an
/// offline server, or any other transient failure is retried instead of being remembered as
/// "unsupported". Unsupported verdicts expire after a bounded revalidation window, so a server
/// update that adds the filter takes effect without a session reset.
struct ExactProviderCapabilityStore {
    /// Unsupported verdicts older than this are revalidated by the next control run.
    static let revalidationLifetime: TimeInterval = 30 * 60

    private var verdicts: [String: (state: ExactProviderCapability, recordedAt: Date)] = [:]

    /// The settled verdict for `key`, or `unknown` when none is established or an unsupported
    /// verdict has aged past its revalidation window.
    func state(forKey key: String, now: Date = Date()) -> ExactProviderCapability {
        guard let verdict = verdicts[key] else { return .unknown }
        if verdict.state == .unsupported,
           now.timeIntervalSince(verdict.recordedAt) >= Self.revalidationLifetime {
            return .unknown
        }
        return verdict.state
    }

    /// Records a settled verdict. Recording `unknown` forgets any stale verdict, so a failed
    /// control can never mask a previously verified server.
    mutating func record(_ state: ExactProviderCapability, forKey key: String, now: Date = Date()) {
        switch state {
        case .supported, .unsupported: verdicts[key] = (state, now)
        case .unknown: verdicts[key] = nil
        }
    }

    mutating func removeAll() {
        verdicts.removeAll()
    }
}
