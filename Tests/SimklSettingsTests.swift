import Foundation

@main
struct SimklSettingsTests {
    @MainActor
    static func main() {
        let suite = "kyro.tests.simkl.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let fresh = SimklSettings(defaults: defaults, clientID: nil)
        precondition(!fresh.discoveryListsEnabled, "Simkl discovery is off by default")
        precondition(fresh.account == .notConnected)
        precondition(fresh.availability == .requiresAppRegistration)
        precondition(!fresh.showsDiscoveryLists)

        // Turning the preference on without an app registration still shows nothing.
        fresh.discoveryListsEnabled = true
        precondition(!fresh.showsDiscoveryLists)
        precondition(SimklSettings(defaults: defaults, clientID: nil).discoveryListsEnabled, "Preference persists")

        let registered = SimklSettings(defaults: defaults, clientID: "client-id")
        precondition(registered.availability == .available && registered.showsDiscoveryLists)
        registered.discoveryListsEnabled = false
        precondition(!registered.showsDiscoveryLists)
        precondition(SimklSettings(defaults: defaults, clientID: "").availability == .requiresAppRegistration)
        precondition(!SimklClientConfiguration.isRegistered, "No Simkl app is registered in this build")
        print("SimklSettingsTests passed")
    }
}
