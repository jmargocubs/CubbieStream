import SwiftUI

struct NativeSiloConnectView: View {
    let model: AppViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var pin = ""
    @State private var login: SiloNativeCollectionsClient.Login?
    @State private var profiles: [SiloNativeCollectionsClient.Profile] = []
    @State private var selectedProfile = ""
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        Form {
            Section("Native Silo server") {
                TextField("Server URL", text: $address).textInputAutocapitalization(.never)
                    .keyboardType(.URL).textContentType(.URL)
                TextField("Username", text: $username).textContentType(.username)
                SecureField("Password", text: $password).textContentType(.password)
                Button(busy ? "Signing in…" : "Sign In") { Task { await signIn() } }
                    .disabled(busy || username.isEmpty || password.isEmpty || url == nil)
            }
            if let login {
                Section("Household profile") {
                    Picker("Profile", selection: $selectedProfile) {
                        ForEach(profiles, id: \.id) { profile in
                            Text(profile.name).tag(profile.id)
                        }
                    }
                    if profiles.first(where: { $0.id == selectedProfile })?.hasPIN == true {
                        SecureField("Profile PIN", text: $pin).keyboardType(.numberPad)
                    }
                    Button(busy ? "Connecting…" : "Connect Profile") {
                        Task { await connect(login) }
                    }
                    .disabled(busy || selectedProfile.isEmpty ||
                              (profiles.first(where: { $0.id == selectedProfile })?.hasPIN == true && pin.isEmpty))
                }
            }
            if let error { Section { Text(error).foregroundStyle(.red) } }
        }
        .navigationTitle("Native Silo")
    }

    private var url: URL? { MediaServerAdapterFactory.normalizedServerURL(address) }

    private func signIn() async {
        guard let url else { return }
        busy = true; error = nil
        defer { busy = false }
        do {
            let result = try await model.nativeSilo.signIn(url: url, username: username, password: password)
            login = result.0; profiles = result.1; selectedProfile = profiles.first?.id ?? ""
            password = ""
            if profiles.isEmpty { error = "No profiles are available for this account." }
        } catch { self.error = "Sign-in failed: \(error.localizedDescription)" }
    }

    private func connect(_ login: SiloNativeCollectionsClient.Login) async {
        guard let url, let profile = profiles.first(where: { $0.id == selectedProfile }) else { return }
        busy = true; error = nil
        defer { busy = false }
        do {
            try await model.nativeSilo.select(url: url, login: login, profile: profile, pin: pin)
            pin = ""
            try await model.restoreNativeSilo()
            dismiss()
        } catch { self.error = "Could not connect profile: \(error.localizedDescription)" }
    }
}
