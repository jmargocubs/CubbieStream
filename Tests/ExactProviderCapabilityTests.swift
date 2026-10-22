import Foundation

@main
struct ExactProviderCapabilityTests {
    static func main() {
        unknownStateTests()
        settledRecordingTests()
        transientForgettingTests()
        scopeSeparationTests()
        revalidationWindowTests()
        resetTests()
        print("ExactProviderCapabilityTests passed")
    }

    static func unknownStateTests() {
        let store = ExactProviderCapabilityStore()
        precondition(store.state(forKey: "s1|movie") == .unknown, "A fresh scope starts unknown")
        precondition(store.state(forKey: "") == .unknown, "Any key starts unknown")
    }

    static func settledRecordingTests() {
        var store = ExactProviderCapabilityStore()
        store.record(.supported, forKey: "s1|movie", now: Date(timeIntervalSince1970: 100))
        precondition(store.state(forKey: "s1|movie", now: Date(timeIntervalSince1970: 100)) == .supported)
        precondition(store.state(forKey: "s1|movie", now: Date(timeIntervalSince1970: 100_000)) == .supported,
                     "A supported verdict does not expire with the revalidation window")
        store.record(.unsupported, forKey: "s1|movie", now: Date(timeIntervalSince1970: 101))
        precondition(store.state(forKey: "s1|movie", now: Date(timeIntervalSince1970: 101)) == .unsupported,
                     "A later settled verdict replaces the previous one")
        store.record(.unknown, forKey: "s1|movie", now: Date(timeIntervalSince1970: 102))
        precondition(store.state(forKey: "s1|movie", now: Date(timeIntervalSince1970: 102)) == .unknown,
                     "Recording unknown forgets the stale verdict")
    }

    static func transientForgettingTests() {
        var store = ExactProviderCapabilityStore()
        store.record(.unsupported, forKey: "s1|movie", now: Date(timeIntervalSince1970: 100))
        store.record(.unknown, forKey: "s1|movie", now: Date(timeIntervalSince1970: 100))
        precondition(store.state(forKey: "s1|movie", now: Date(timeIntervalSince1970: 100)) == .unknown,
                     "A control that did not answer leaves the scope re-checkable")
    }

    static func scopeSeparationTests() {
        var store = ExactProviderCapabilityStore()
        store.record(.unsupported, forKey: "server|1|user-a|movie", now: Date(timeIntervalSince1970: 100))
        store.record(.supported, forKey: "server|1|user-a|series", now: Date(timeIntervalSince1970: 100))
        precondition(store.state(forKey: "server|1|user-a|movie", now: Date(timeIntervalSince1970: 100)) == .unsupported)
        precondition(store.state(forKey: "server|1|user-a|series", now: Date(timeIntervalSince1970: 100)) == .supported,
                     "Kinds stay isolated within one scope")
        precondition(store.state(forKey: "server|1|user-b|movie", now: Date(timeIntervalSince1970: 100)) == .unknown,
                     "Another user's scope starts unknown")
        precondition(store.state(forKey: "server|2|user-a|movie", now: Date(timeIntervalSince1970: 100)) == .unknown,
                     "Another session's scope starts unknown")
        precondition(store.state(forKey: "other|1|user-a|movie", now: Date(timeIntervalSince1970: 100)) == .unknown,
                     "Another server's scope starts unknown")
    }

    static func revalidationWindowTests() {
        var store = ExactProviderCapabilityStore()
        store.record(.unsupported, forKey: "s1|movie", now: Date(timeIntervalSince1970: 0))
        precondition(store.state(forKey: "s1|movie", now: Date(timeIntervalSince1970: 0)) == .unsupported)
        precondition(store.state(forKey: "s1|movie",
                                 now: Date(timeIntervalSince1970: ExactProviderCapabilityStore.revalidationLifetime - 1))
                     == .unsupported, "An unsupported verdict holds through its revalidation window")
        precondition(store.state(forKey: "s1|movie",
                                 now: Date(timeIntervalSince1970: ExactProviderCapabilityStore.revalidationLifetime))
                     == .unknown, "An expired unsupported verdict is revalidated by the next control")
        // A supported verdict recorded later is unaffected by the window.
        store.record(.supported, forKey: "s1|movie", now: Date(timeIntervalSince1970: 100))
        precondition(store.state(forKey: "s1|movie", now: Date(timeIntervalSince1970: 100_000)) == .supported)
    }

    static func resetTests() {
        var store = ExactProviderCapabilityStore()
        store.record(.unsupported, forKey: "s1|movie", now: Date(timeIntervalSince1970: 100))
        store.record(.supported, forKey: "s1|series", now: Date(timeIntervalSince1970: 100))
        store.removeAll()
        precondition(store.state(forKey: "s1|movie", now: Date(timeIntervalSince1970: 100)) == .unknown)
        precondition(store.state(forKey: "s1|series", now: Date(timeIntervalSince1970: 100)) == .unknown,
                     "A reset clears every scope's capability verdict")
    }
}
