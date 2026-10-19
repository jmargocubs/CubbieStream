import Foundation
import Observation

/// Kyro's Simkl app registration. Simkl's API rules require every request, including the
/// public trending files, to carry a registered `client_id` (plus `app-name` and
/// `app-version`), and account sign-in needs the same registration. None exists yet, so this
/// stays nil and no Simkl feature is available. Register a "Mobile, desktop & browser apps"
/// client at https://simkl.com/settings/developer/ (OAuth 2.0 authorization code with PKCE,
/// no client secret) and set the ID here to make the opt-in features reachable.
enum SimklClientConfiguration {
    static let clientID: String? = nil
    static var isRegistered: Bool { !(clientID ?? "").isEmpty }
}

/// What the user can currently do with Simkl. Account connection is separate from
/// discovery lists; neither is on by default and neither sends library data anywhere.
enum SimklAvailability: Equatable {
    case requiresAppRegistration
    case available
}

enum SimklAccountState: Equatable {
    case notConnected
}

@MainActor @Observable
final class SimklSettings {
    static let discoveryKey = "simkl.discoveryLists.enabled"

    /// Opt-in weekly "Most Watched on Simkl" lists. Off until the user turns them on.
    var discoveryListsEnabled: Bool {
        didSet { defaults.set(discoveryListsEnabled, forKey: Self.discoveryKey) }
    }
    /// Sign-in is not implemented; the state is always not connected.
    let account: SimklAccountState = .notConnected
    let availability: SimklAvailability

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard, clientID: String? = SimklClientConfiguration.clientID) {
        self.defaults = defaults
        discoveryListsEnabled = defaults.bool(forKey: Self.discoveryKey)
        availability = (clientID ?? "").isEmpty ? .requiresAppRegistration : .available
    }

    /// Home shows Simkl lists only when the user opted in and the app is registered. The
    /// default Home never depends on this.
    var showsDiscoveryLists: Bool { discoveryListsEnabled && availability == .available }
}
