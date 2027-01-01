import SwiftUI

/// Premium Silo server setup. One Connect action signs in and, when the account
/// has a single profile without a PIN, connects it immediately. Success is shown
/// in place, then the flow lands on Home on its own — catalog indexing continues
/// in the background and never holds this screen hostage.
struct NativeSiloConnectView: View {
    let model: AppViewModel
    var onConnected: (() -> Void)? = nil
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
    @State private var busyLabel = "Connecting…"
    @State private var serverVerified = false
    @State private var pairingClient: SiloNativeDevicePairingClient?
    @State private var devicePairing: SiloNativeDevicePairingClient.Pairing?
    @State private var pairingTask: Task<Void, Never>?
    @State private var pairingGeneration = UUID()
    @State private var connectedProfileName: String?
    @FocusState private var focusedField: Field?

    private enum Field { case address, username, password, pin }

    private var url: URL? { MediaServerAdapterFactory.normalizedServerURL(address) }
    private var selectedProfileObject: SiloNativeCollectionsClient.Profile? {
        profiles.first { $0.id == selectedProfile }
    }
    private var canConnect: Bool {
        !busy && url != nil && !username.trimmingCharacters(in: .whitespaces).isEmpty && !password.isEmpty
    }

    var body: some View {
        ZStack {
            KyroXBackdrop()
            if let connectedProfileName {
                successView(profileName: connectedProfileName)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        header
                        if let devicePairing {
                            devicePairingCard(devicePairing)
                        } else if login == nil {
                            credentialsCard
                        } else {
                            profileCard
                        }
                        if let error {
                            Label(error, systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote)
                                .foregroundStyle(HayReelColor.error)
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(HayReelColor.error.opacity(0.12),
                                            in: RoundedRectangle(cornerRadius: 14))
                        }
                        Text("Your password stays on this device. HayReel connects directly to your server — nothing passes through a middleman.")
                            .font(.caption)
                            .foregroundStyle(KyroTheme.textSecondary)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 24)
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .navigationTitle("Silo Server")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: connectedProfileName)
        .animation(.easeInOut(duration: 0.25), value: login != nil)
        .onDisappear { cancelDevicePairing() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            KyroWordmark(height: 34)
            Text(login == nil ? "Connect your Silo server" : "Who's watching?")
                .font(.largeTitle.bold())
                .foregroundStyle(KyroTheme.textPrimary)
            Text(login == nil
                 ? "Bring your movies, shows, and live TV into HayReel."
                 : "Choose the household profile for this device.")
                .font(.subheadline)
                .foregroundStyle(KyroTheme.textSecondary)
        }
    }

    private var credentialsCard: some View {
        VStack(spacing: 16) {
            field(icon: "server.rack", title: "Server address") {
                TextField("https://silo.example.com", text: $address)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .focused($focusedField, equals: .address)
                    .onChange(of: address) { serverVerified = false; cancelDevicePairing() }
                if serverVerified {
                    Label("Server found", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                }
            }
            Button("Sign in with a code") { beginDevicePairing() }
                .buttonStyle(.borderedProminent)
                .tint(KyroTheme.accent)
                .disabled(busy || url == nil)
            Text("Enter your server address to sign in with a code. No username or password needed here.")
                .font(.caption)
                .foregroundStyle(KyroTheme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Divider()
            field(icon: "person.fill", title: "Username") {
                TextField("Username", text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textContentType(.username)
                    .focused($focusedField, equals: .username)
            }
            field(icon: "lock.fill", title: "Password") {
                SecureField("Password", text: $password)
                    .textContentType(.password)
                    .focused($focusedField, equals: .password)
                    .onSubmit { if canConnect { Task { await connect() } } }
            }
            primaryButton(title: busy ? busyLabel : "Connect", enabled: canConnect) {
                Task { await connect() }
            }
            Button {
                Task { await testConnection() }
            } label: {
                Text(serverVerified ? "Server verified" : "Test connection")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(KyroTheme.highlight)
            }
            .disabled(busy || url == nil)
        }
        .padding(20)
        .background(KyroTheme.surface.opacity(0.85), in: RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(KyroTheme.surfaceBorder))
    }

    private func devicePairingCard(_ pairing: SiloNativeDevicePairingClient.Pairing) -> some View {
        VStack(spacing: 16) {
            Text("Approve on a signed-in device").font(.headline)
            Text("Open Silo’s activation page on a device where you’re signed in. Check that the code matches before approving.")
                .font(.subheadline)
                .foregroundStyle(KyroTheme.textSecondary)
                .multilineTextAlignment(.center)
            Text(pairing.userCode)
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .monospacedDigit()
                .textSelection(.enabled)
            Link("Open activation page", destination: pairing.verificationURL)
                .foregroundStyle(KyroTheme.highlight)
            ShareLink(item: pairing.verificationURL) { Text("Share activation link") }
            ProgressView("Waiting for approval…")
            Button("Cancel pairing", role: .cancel) { cancelDevicePairing() }
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(KyroTheme.surface.opacity(0.85), in: RoundedRectangle(cornerRadius: 24))
    }

    private func beginDevicePairing() {
        guard let url, pairingTask == nil else { return }
        let client: SiloNativeDevicePairingClient
        do {
            client = try SiloNativeDevicePairingClient(baseURL: url)
        } catch {
            self.error = error.localizedDescription
            return
        }
        pairingClient = client
        let generation = UUID()
        pairingGeneration = generation
        focusedField = nil
        password = ""
        busy = true
        busyLabel = "Starting pairing…"
        error = nil
        pairingTask = Task { @MainActor in
            defer {
                if pairingGeneration == generation {
                    pairingTask = nil
                    pairingClient = nil
                    devicePairing = nil
                    busy = false
                }
            }
            do {
                let canPair = await client.isAvailable()
                guard !Task.isCancelled, pairingGeneration == generation, self.url == url else { return }
                guard canPair else {
                    self.error = "Code sign-in isn’t available at this address. Check the HTTPS Silo address or use password sign-in."
                    return
                }
                let pairing = try await client.start()
                guard !Task.isCancelled, pairingGeneration == generation else {
                    await client.cancel(pairing)
                    return
                }
                devicePairing = pairing
                let pairedLogin = try await client.collect(pairing)
                try Task.checkCancellation()
                let pairedProfiles = try await SiloNativeCollectionsClient(serverURL: url)
                    .profiles(bearer: pairedLogin.accessToken)
                guard !Task.isCancelled, pairingGeneration == generation, !pairedProfiles.isEmpty else {
                    if pairingGeneration == generation, !Task.isCancelled {
                        error = "No profiles are available for this account."
                    }
                    return
                }
                profiles = pairedProfiles
                selectedProfile = pairedProfiles.first?.id ?? ""
                pin = ""
                login = pairedLogin
            } catch {
                guard pairingGeneration == generation, !Task.isCancelled else { return }
                self.error = (error as? SiloNativeDevicePairingClient.PairingError)?.errorDescription
                    ?? "Couldn’t complete code sign-in. Try again or sign in with your password."
            }
        }
    }

    private func cancelDevicePairing() {
        guard pairingTask != nil else { return }
        let pairing = devicePairing
        let client = pairingClient
        pairingGeneration = UUID()
        pairingTask?.cancel()
        pairingTask = nil
        pairingClient = nil
        devicePairing = nil
        busy = false
        if let pairing, let client { Task { await client.cancel(pairing) } }
    }

    private var profileCard: some View {
        VStack(spacing: 14) {
            ForEach(profiles, id: \.id) { profile in
                Button {
                    selectedProfile = profile.id
                    error = nil
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: profile.hasPIN ? "lock.circle.fill" : "person.crop.circle.fill")
                            .font(.title2)
                            .foregroundStyle(KyroTheme.highlight)
                        Text(profile.name)
                            .font(.headline)
                            .foregroundStyle(KyroTheme.textPrimary)
                        Spacer()
                        if selectedProfile == profile.id {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(KyroTheme.highlight)
                        }
                    }
                    .padding(16)
                    .background(selectedProfile == profile.id
                                ? KyroTheme.accent.opacity(0.35)
                                : Color.white.opacity(0.05),
                                in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16)
                        .stroke(selectedProfile == profile.id ? KyroTheme.highlight : KyroTheme.surfaceBorder))
                }
                .buttonStyle(.plain)
                .disabled(busy)
            }
            if selectedProfileObject?.hasPIN == true {
                field(icon: "number", title: "Profile PIN") {
                    SecureField("PIN", text: $pin)
                        .keyboardType(.numberPad)
                        .focused($focusedField, equals: .pin)
                }
            }
            primaryButton(title: busy ? busyLabel : "Start watching",
                          enabled: !busy && selectedProfileObject != nil
                              && (selectedProfileObject?.hasPIN != true || !pin.isEmpty)) {
                if let login, let profile = selectedProfileObject {
                    Task { await finish(login: login, profile: profile) }
                }
            }
            Button("Use a different account") {
                login = nil; profiles = []; selectedProfile = ""; pin = ""; error = nil
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(KyroTheme.highlight)
            .disabled(busy)
        }
        .padding(20)
        .background(KyroTheme.surface.opacity(0.85), in: RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(KyroTheme.surfaceBorder))
    }

    private func successView(profileName: String) -> some View {
        VStack(spacing: 18) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 76))
                .foregroundStyle(.green)
                .symbolEffect(.bounce, value: connectedProfileName)
            Text("You're connected")
                .font(.largeTitle.bold())
                .foregroundStyle(KyroTheme.textPrimary)
            Text("Welcome back, \(profileName). Taking you home…")
                .font(.subheadline)
                .foregroundStyle(KyroTheme.textSecondary)
            ProgressView().tint(KyroTheme.highlight)
        }
        .padding(32)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Connected as \(profileName). Taking you home.")
    }

    private func field<Content: View>(icon: String, title: String,
                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(KyroTheme.textSecondary)
            content()
                .foregroundStyle(KyroTheme.textPrimary)
                .padding(14)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(KyroTheme.surfaceBorder))
        }
    }

    private func primaryButton(title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if busy { ProgressView().tint(.white) }
                Text(title).font(.headline)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(enabled ? KyroTheme.accent : KyroTheme.accent.opacity(0.35),
                        in: RoundedRectangle(cornerRadius: 16))
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private func testConnection() async {
        guard let url else { return }
        busy = true; busyLabel = "Checking server…"; error = nil
        defer { busy = false }
        if await SiloNativeAPIProbe.detect(serverURL: url) != nil {
            guard self.url == url else { return }
            serverVerified = true
        } else {
            guard self.url == url else { return }
            serverVerified = false
            error = "We couldn't find a Silo server at that address. Check the URL and try again."
        }
    }

    /// One-tap connect: verify, sign in, and auto-select the only profile when
    /// it needs no PIN. Otherwise fall through to the profile step.
    private func connect() async {
        guard let url else { return }
        focusedField = nil
        busy = true; error = nil
        defer { busy = false }
        busyLabel = "Signing in…"
        do {
            let result = try await model.nativeSilo.signIn(
                url: url, username: username.trimmingCharacters(in: .whitespaces), password: password)
            password = ""
            serverVerified = true
            login = result.0
            profiles = result.1
            selectedProfile = profiles.first?.id ?? ""
            if profiles.isEmpty {
                error = "No profiles are available for this account."
            } else if profiles.count == 1, let only = profiles.first, !only.hasPIN {
                await finish(login: result.0, profile: only)
            }
        } catch SiloNativeCollectionsError.incompatibleServer {
            self.error = "We couldn't find a Silo server at that address. Check the URL and try again."
        } catch {
            self.error = "Sign-in failed. Check your username and password, then try again."
        }
    }

    private func finish(login: SiloNativeCollectionsClient.Login,
                        profile: SiloNativeCollectionsClient.Profile) async {
        guard let url else { return }
        busy = true; busyLabel = "Connecting \(profile.name)…"; error = nil
        defer { busy = false }
        do {
            try await model.nativeSilo.select(url: url, login: login, profile: profile, pin: pin)
            pin = ""
            // Registers the provider immediately; catalog indexing runs in the
            // background, so success and navigation never wait on the library.
            try await model.restoreNativeSilo()
            model.selectedTab = .home
            withAnimation { connectedProfileName = profile.name }
            try? await Task.sleep(for: .seconds(1.1))
            if let onConnected { onConnected() } else { dismiss() }
        } catch {
            self.error = "Couldn't connect that profile. Check the PIN and try again."
        }
    }
}
