import SwiftUI
import KyroXProfiles

/// What the provider picker can show. Only `.server` cards backed by an available adapter and
/// `.liveTV` lead anywhere; planned providers explain themselves and never show a sign-in form.
enum ProviderCard: Identifiable, CaseIterable {
    case silo, jellyfin, plex, emby, liveTV

    var id: Self { self }
    var title: String {
        switch self {
        case .silo: "Silo"
        case .jellyfin: "Jellyfin"
        case .plex: "Plex"
        case .emby: "Emby"
        case .liveTV: "IPTV / Live TV"
        }
    }
    var detail: String {
        switch self {
        case .silo: "Your Silo media server"
        case .jellyfin: "Standalone Jellyfin server"
        case .plex: "Plex Media Server"
        case .emby: "Emby server"
        case .liveTV: "M3U playlists and Xtream Codes"
        }
    }
    var symbol: String {
        switch self {
        case .silo: "square.stack.3d.up.fill"
        case .jellyfin: "play.square.stack.fill"
        case .plex: "chevron.right.2"
        case .emby: "play.rectangle.on.rectangle.fill"
        case .liveTV: "dot.radiowaves.left.and.right"
        }
    }
    var server: MediaServerProvider? {
        switch self {
        case .silo: .silo
        case .jellyfin: .jellyfin
        case .plex: .plex
        case .emby: .emby
        case .liveTV: nil
        }
    }
    var isAvailable: Bool { server?.isAvailable ?? true }
}

struct ProviderSelectionView: View {
    @Bindable var model: AppViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var plannedNotice: ProviderCard?

    var body: some View {
        NavigationStack {
            ZStack {
                KyroXBackdrop()
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        KyroWordmark(height: 40).padding(.top, 8)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Add a media source").font(.largeTitle.bold()).foregroundStyle(KyroTheme.textPrimary)
                            Text("Connect as many servers as you like, including several of the same kind.")
                                .font(.subheadline).foregroundStyle(KyroTheme.textSecondary)
                        }
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)],
                                  spacing: 14) {
                            ForEach(ProviderCard.allCases) { card in
                                if let provider = card.server, card.isAvailable {
                                    NavigationLink {
                                        if provider.newConnectionUsesNativeAPI {
                                            NativeSiloConnectView(model: model, onConnected: { model.selectedTab = .home; dismiss() })
                                        } else {
                                            ServerConnectView(model: model, provider: provider) { model.selectedTab = .home; dismiss() }
                                        }
                                    } label: { ProviderCardView(card: card) }
                                    .buttonStyle(.plain)
                                } else if card == .liveTV {
                                    Button {
                                        model.selectedTab = .live
                                        dismiss()
                                    } label: { ProviderCardView(card: card) }
                                    .buttonStyle(.plain)
                                } else {
                                    Button { plannedNotice = card } label: { ProviderCardView(card: card) }
                                        .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 20).padding(.bottom, 32)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(model.hasConnections ? "Done" : "Not Now") { dismiss() }
                }
            }
            .alert(item: $plannedNotice) { card in
                Alert(title: Text("\(card.title) is planned"),
                      message: Text("\(card.title) support is not available in this version of HayReel yet."),
                      dismissButton: .default(Text("OK")))
            }
        }
    }
}

struct ProviderCardView: View {
    let card: ProviderCard

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: card.symbol)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(card.isAvailable ? KyroTheme.highlight : KyroTheme.textSecondary)
                    .frame(width: 48, height: 48)
                    .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
                Spacer()
                if !card.isAvailable {
                    Text("PLANNED").font(.caption2.bold()).tracking(1)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(.white.opacity(0.1), in: Capsule())
                        .foregroundStyle(KyroTheme.textSecondary)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(card.title).font(.title3.bold()).foregroundStyle(KyroTheme.textPrimary)
                Text(card.detail).font(.caption).foregroundStyle(KyroTheme.textSecondary)
                    .lineLimit(2).multilineTextAlignment(.leading)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .background(KyroTheme.surface.opacity(card.isAvailable ? 1 : 0.55), in: RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius))
        .overlay(RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius).stroke(KyroTheme.surfaceBorder))
        .opacity(card.isAvailable ? 1 : 0.7)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(card.title). \(card.detail)\(card.isAvailable ? "" : ". Planned, not available yet")")
    }
}

/// Address, test, sign-in and naming for one Silo or Jellyfin server. A new `LibraryService` is
/// used for the attempt, so a failed sign-in never disturbs the library already in use.
struct ServerConnectView: View {
    let model: AppViewModel
    let provider: MediaServerProvider
    var existing: SavedConnection?
    let onConnected: () -> Void

    @State private var name = ""
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var service: LibraryService?
    @State private var probe: MediaServerAdapterFactory.ProbeResult?
    @State private var probeError: String?
    @State private var isTesting = false
    @State private var isSigningIn = false
    @State private var quickConnectAttempt: UUID?
    @State private var quickConnectCode: String?

    // Emby Connect & Local Discovery states
    enum EmbyConnectMode: String, CaseIterable, Identifiable {
        case manual = "Direct Server"
        case embyConnect = "Emby Connect"
        var id: Self { self }
    }
    @State private var embyMode: EmbyConnectMode = .manual
    @State private var isDiscoveringLAN = false
    @State private var discoveredServers: [DiscoveredEmbyServer] = []
    @State private var embyConnectUser = ""
    @State private var embyConnectPassword = ""
    @State private var embyConnectServers: [EmbyConnectServer] = []
    @State private var embyConnectUserId: String?
    @State private var isConnectingEmbyConnect = false
    @State private var embyConnectError: String?

    private var serverURL: URL? { MediaServerAdapterFactory.normalizedServerURL(address) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(existing == nil ? "Connect to \(provider.displayName)" : "Sign in to \(existing!.displayName)")
                    .font(.title.bold()).foregroundStyle(KyroTheme.textPrimary)

                if provider == .emby && existing == nil {
                    Picker("Mode", selection: $embyMode) {
                        ForEach(EmbyConnectMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                if provider == .emby && embyMode == .embyConnect && existing == nil {
                    embyConnectView
                } else {
                    manualConnectView
                }
            }
            .padding(20)
        }
        .background(KyroXBackdrop())
        .navigationBarTitleDisplayMode(.inline)
        .task(id: quickConnectAttempt) {
            guard let attempt = quickConnectAttempt else { return }
            await quickConnect(id: attempt)
        }
        .onDisappear {
            quickConnectAttempt = nil
            quickConnectCode = nil
        }
        .onAppear {
            if let existing, address.isEmpty {
                name = existing.displayName
                address = existing.serverURL
            }
        }
    }

    @ViewBuilder
    private var manualConnectView: some View {
        if provider == .emby && existing == nil {
            Button {
                Task {
                    isDiscoveringLAN = true
                    defer { isDiscoveringLAN = false }
                    discoveredServers = await EmbyDiscoveryService.discover()
                }
            } label: {
                Label(isDiscoveringLAN ? "Searching local network…" : "Scan Local Network", systemImage: "antenna.radiowaves.left.and.right")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(isDiscoveringLAN)

            if !discoveredServers.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Discovered Servers").font(.caption.bold()).foregroundStyle(KyroTheme.textSecondary)
                    ForEach(discoveredServers) { server in
                        Button {
                            address = server.address
                            if name.isEmpty { name = server.name }
                            Task { await test() }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(server.name).font(.subheadline.bold()).foregroundStyle(KyroTheme.textPrimary)
                                    Text(server.address).font(.caption).foregroundStyle(KyroTheme.textSecondary)
                                }
                                Spacer()
                                Image(systemName: "arrow.right.circle.fill").foregroundStyle(KyroTheme.highlight)
                            }
                            .padding(10)
                            .background(KyroTheme.surface, in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }

        field("Connection name", text: $name, prompt: provider.displayName)
        field("Server address", text: $address, prompt: "https://media.example.com")
            .keyboardType(.URL).textContentType(.URL)
            .disabled(existing != nil || quickConnectAttempt != nil || (provider == .jellyfin && isSigningIn))
        Text("Include the port or path if your server uses one, for example https://host:8096 or https://host/emby.")
            .font(.caption).foregroundStyle(KyroTheme.textSecondary)
        Button { Task { await test() } } label: {
            Label(isTesting ? "Testing…" : "Test Connection", systemImage: "network")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .disabled(serverURL == nil || isTesting)
        if let probe {
            VStack(alignment: .leading, spacing: 4) {
                Label("Reached \(probe.serverName ?? "server")", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                if let product = probe.productName ?? probe.version {
                    Text([probe.productName, probe.version.map { "version \($0)" }].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(KyroTheme.textSecondary)
                        .accessibilityLabel(product)
                }
                if let warning = probe.warning {
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote).foregroundStyle(.orange)
                }
            }
        }
        if let probeError { Text(probeError).font(.footnote).foregroundStyle(.red) }
        field("Username", text: $username, prompt: "Username")
            .textContentType(.username)
        SecureField("Password", text: $password)
            .textContentType(.password)
            .padding(14).background(KyroTheme.surface, in: RoundedRectangle(cornerRadius: 12))
        if let error = service?.errorMessage {
            Text(error).font(.footnote).foregroundStyle(.red)
        }
        Button { Task { await signIn() } } label: {
            HStack {
                Spacer()
                if isSigningIn { ProgressView().tint(KyroTheme.textPrimary) }
                Text(isSigningIn ? "Connecting…" : "Sign In")
                Spacer()
            }
            .font(.headline).foregroundStyle(KyroTheme.textPrimary)
            .padding(16).background(KyroTheme.accent, in: RoundedRectangle(cornerRadius: 14))
        }
        .disabled(serverURL == nil || username.isEmpty || isSigningIn || quickConnectAttempt != nil)
        .accessibilityIdentifier("connect.signIn")
        if provider == .jellyfin {
            quickConnectControls
        }
    }

    @ViewBuilder
    private var embyConnectView: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Sign in with your Emby Connect account to browse your available servers.")
                .font(.subheadline).foregroundStyle(KyroTheme.textSecondary)
            field("Emby Connect Email or Username", text: $embyConnectUser, prompt: "user@example.com")
                .textContentType(.username)
            SecureField("Password", text: $embyConnectPassword)
                .textContentType(.password)
                .padding(14).background(KyroTheme.surface, in: RoundedRectangle(cornerRadius: 12))
            if let embyConnectError {
                Text(embyConnectError).font(.footnote).foregroundStyle(.red)
            }
            Button { Task { await loginEmbyConnect() } } label: {
                HStack {
                    Spacer()
                    if isConnectingEmbyConnect { ProgressView().tint(KyroTheme.textPrimary) }
                    Text(isConnectingEmbyConnect ? "Connecting to Emby Connect…" : "Find My Servers")
                    Spacer()
                }
                .font(.headline).foregroundStyle(KyroTheme.textPrimary)
                .padding(16).background(KyroTheme.accent, in: RoundedRectangle(cornerRadius: 14))
            }
            .disabled(embyConnectUser.isEmpty || embyConnectPassword.isEmpty || isConnectingEmbyConnect)

            if !embyConnectServers.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Select a Server").font(.headline).foregroundStyle(KyroTheme.textPrimary)
                    ForEach(embyConnectServers) { server in
                        Button { Task { await selectEmbyConnectServer(server) } } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(server.name).font(.subheadline.bold()).foregroundStyle(KyroTheme.textPrimary)
                                    Text(server.localAddress ?? server.url ?? "Server").font(.caption).foregroundStyle(KyroTheme.textSecondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(KyroTheme.textSecondary)
                            }
                            .padding(12)
                            .background(KyroTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                        .disabled(isConnectingEmbyConnect)
                    }
                }
                .padding(.top, 10)
            }
        }
    }

    private func loginEmbyConnect() async {
        isConnectingEmbyConnect = true
        embyConnectError = nil
        defer { isConnectingEmbyConnect = false }
        do {
            let connectService = EmbyConnectService()
            let result = try await connectService.authenticate(nameOrEmail: embyConnectUser, rawPassword: embyConnectPassword)
            embyConnectUserId = result.connectUserId
            embyConnectServers = result.servers
            if result.servers.isEmpty {
                embyConnectError = "No servers found for this Emby Connect account."
            }
        } catch {
            embyConnectError = error.localizedDescription
        }
    }

    private func selectEmbyConnectServer(_ server: EmbyConnectServer) async {
        guard let connectUserId = embyConnectUserId,
              let store = model.connectionStore else { return }
        isConnectingEmbyConnect = true
        embyConnectError = nil
        defer { isConnectingEmbyConnect = false }
        do {
            let connectService = EmbyConnectService()
            let (targetURL, token, userID) = try await connectService.exchangeServerToken(server: server, connectUserId: connectUserId)
            let adapter = EmbyMediaServerAdapter()
            let session = MediaServerSession(serverURL: targetURL, userID: userID, userName: embyConnectUser, credential: token)
            let stored = try adapter.storedCredential(for: session)
            _ = try store.saveSession(stored, provider: .emby, connectionID: nil,
                                      displayName: server.name, serverURL: targetURL.absoluteString,
                                      serverID: server.systemId, userID: userID)
            let attempt = AppViewModel.makeService(provider: .emby, store: store)
            model.adopt(attempt)
            Task { await attempt.restoreSavedSessionIfNeeded() }
            onConnected()
        } catch {
            embyConnectError = error.localizedDescription
        }
    }

    private var quickConnectControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            if quickConnectAttempt != nil {
                if let quickConnectCode {
                    Text("Approve this code in Quick Connect on another device already signed into this Jellyfin server.")
                        .font(.footnote).foregroundStyle(KyroTheme.textSecondary)
                    Text(quickConnectCode).font(.title.monospacedDigit().bold())
                        .accessibilityIdentifier("connect.quickConnectCode")
                } else {
                    ProgressView("Requesting a Quick Connect code…")
                }
                Button("Cancel Quick Connect") {
                    quickConnectAttempt = nil
                    quickConnectCode = nil
                }
                .buttonStyle(.bordered)
            } else {
                Button("Sign In with Quick Connect") {
                    quickConnectCode = nil
                    quickConnectAttempt = UUID()
                }
                .buttonStyle(.bordered)
                .disabled(serverURL == nil || isSigningIn)
                .accessibilityIdentifier("connect.quickConnect")
            }
        }
    }

    private func quickConnect(id: UUID) async {
        guard quickConnectAttempt == id, !Task.isCancelled else { return }
        defer {
            if quickConnectAttempt == id {
                quickConnectAttempt = nil
                quickConnectCode = nil
            }
        }
        guard let serverURL = connectionServerURL,
              let attempt = model.makeConnectService(provider: .jellyfin, reauthenticating: existing) else { return }
        service = attempt
        attempt.serverURL = serverURL
        attempt.pendingConnectionName = name
        await attempt.loginJellyfinQuickConnect(shouldCommit: { quickConnectAttempt == id }) { code in
            if quickConnectAttempt == id { quickConnectCode = code }
        }
        guard quickConnectAttempt == id, !Task.isCancelled, attempt.isAuthenticated else { return }
        password = ""
        model.adopt(attempt)
        onConnected()
    }

    // Reauthentication must not rewrite an existing connection's exact endpoint (including
    // a trailing slash saved by an older build).
    private var connectionServerURL: URL? {
        if provider == .jellyfin, let existing { return URL(string: existing.serverURL) }
        return serverURL
    }

    private func field(_ title: String, text: Binding<String>, prompt: String) -> some View {
        TextField(title, text: text, prompt: Text(prompt))
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .padding(14).background(KyroTheme.surface, in: RoundedRectangle(cornerRadius: 12))
    }

    private func test() async {
        guard let serverURL else { return }
        isTesting = true
        probe = nil
        probeError = nil
        defer { isTesting = false }
        do {
            probe = try await MediaServerAdapterFactory.probe(provider: provider, serverURL: serverURL)
        } catch {
            probeError = "Could not reach the server: \(error.localizedDescription)"
        }
    }

    private func signIn() async {
        let existingAttempt = provider == .jellyfin ? nil : service
        guard quickConnectAttempt == nil, !isSigningIn, let serverURL = connectionServerURL,
              let attempt = existingAttempt ?? model.makeConnectService(provider: provider, reauthenticating: existing)
        else { return }
        service = attempt
        isSigningIn = true
        defer { isSigningIn = false }
        attempt.serverURL = serverURL
        attempt.pendingConnectionName = name
        await attempt.login(username: username, password: password)
        guard attempt.isAuthenticated else { return }
        password = ""
        model.adopt(attempt)
        onConnected()
    }
}

/// Shown in server tabs when no media server is signed in. Live TV and Settings still work.
struct SourceRequiredView: View {
    let model: AppViewModel
    let tab: AppTab
    @State private var reauthenticating: SavedConnection?

    var body: some View {
        ZStack {
            KyroXBackdrop()
            VStack(spacing: 18) {
                Image(systemName: "server.rack").font(.system(size: 44, weight: .semibold))
                    .foregroundStyle(KyroTheme.highlight)
                if let active = model.activeConnection {
                    Text(model.libraryService.canRetryJellyfinValidation
                         ? (model.libraryService.isLoading ? "Checking \(active.displayName)" : "Verify \(active.displayName)")
                         : "Signed out of \(active.displayName)")
                        .font(.title2.bold())
                    Text(model.libraryService.errorMessage ?? "Sign in again to see your \(tab.rawValue.lowercased()).")
                        .font(.subheadline).foregroundStyle(KyroTheme.textSecondary).multilineTextAlignment(.center)
                    if model.libraryService.canRetryJellyfinValidation {
                        Button("Retry Connection") {
                            Task { await model.retryJellyfinValidation() }
                        }
                        .buttonStyle(.bordered)
                        .disabled(model.libraryService.isLoading)
                    }
                    Button("Sign In to \(active.displayName)") { reauthenticating = active }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.jellyfinSignOutPending.contains(active.id))
                } else {
                    Text("Connect a media server").font(.title2.bold())
                    Text("Add Silo or Jellyfin to fill \(tab.rawValue). Live TV works without a server.")
                        .font(.subheadline).foregroundStyle(KyroTheme.textSecondary).multilineTextAlignment(.center)
                }
                Button("Add a Media Source") { model.isPresentingSourcePicker = true }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("sources.add")
                Button("Watch Live TV") { model.selectedTab = .live }
                    .font(.subheadline)
            }
            .padding(32)
        }
        .sheet(item: $reauthenticating) { connection in
            NavigationStack {
                ServerConnectView(model: model, provider: connection.provider, existing: connection) {
                    reauthenticating = nil
                }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { reauthenticating = nil } } }
            }
        }
    }
}

// MARK: - Settings sections

struct ProfileSettingsSection: View {
    @Environment(ProfileSession.self) private var profiles
    @State private var isEditing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("PROFILE", systemImage: "person.crop.circle")
                .font(.caption.bold()).foregroundStyle(KyroTheme.highlight)
            if let profile = profiles.activeProfile {
                HStack(spacing: 14) {
                    ProfileTileView(profile: profile, size: 56)
                    Spacer()
                    VStack(alignment: .trailing, spacing: 8) {
                        Button("Edit") { isEditing = true }.buttonStyle(.bordered)
                        Button("Switch Profile") { profiles.switchProfile() }.buttonStyle(.bordered)
                    }
                }
            }
        }
        .padding(20).frame(maxWidth: .infinity, alignment: .leading)
        .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius))
        .sheet(isPresented: $isEditing) {
            if let profile = profiles.activeProfile {
                ProfileEditSheet(profile: profile) { isEditing = false }
            }
        }
    }
}

private struct ProfileEditSheet: View {
    @Environment(ProfileSession.self) private var profiles
    let profile: ProfileSummary
    let onDone: () -> Void
    @State private var name = ""
    @State private var avatar: String?
    @State private var isChild = false
    @State private var currentPIN = ""
    @State private var newPIN = ""
    @State private var removesPIN = false
    @State private var confirmsDelete = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Profile") {
                    TextField("Name", text: $name)
                    Picker("Avatar", selection: Binding(get: { avatar ?? "" }, set: { avatar = $0.isEmpty ? nil : $0 })) {
                        ForEach(ProfileEditorForm.avatars, id: \.self) { Text($0).tag($0) }
                    }
                    Toggle("Kids profile", isOn: $isChild)
                }
                Section("PIN") {
                    if profile.hasPIN {
                        SecureField("Current PIN", text: $currentPIN).keyboardType(.numberPad)
                        Toggle("Remove PIN", isOn: $removesPIN)
                    }
                    if !removesPIN {
                        SecureField(profile.hasPIN ? "New PIN (optional)" : "Add a PIN (optional)", text: $newPIN)
                            .keyboardType(.numberPad)
                    }
                }
                if let error = profiles.errorMessage {
                    Section { Text(error).foregroundStyle(.red) }
                }
                Section {
                    Button("Delete Profile", role: .destructive) { confirmsDelete = true }
                }
            }
            .navigationTitle("Edit Profile")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: onDone) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            let pinChange: String? = removesPIN ? "" : (newPIN.isEmpty ? nil : newPIN)
                            if await profiles.edit(profile, name: name, isChild: isChild, avatar: avatar,
                                                   currentPIN: profile.hasPIN ? currentPIN : nil,
                                                   newPIN: pinChange) { onDone() }
                        }
                    }
                }
            }
            .confirmationDialog("Delete \(profile.name)?", isPresented: $confirmsDelete, titleVisibility: .visible) {
                Button("Delete Profile", role: .destructive) {
                    Task { await profiles.delete(profile); onDone() }
                }
            } message: {
                Text("Saved media servers stay on this device. Only this profile and its PIN are removed.")
            }
            .onAppear {
                name = profile.name
                avatar = profile.avatar
                isChild = profile.isChild
            }
        }
    }
}

struct MediaSourcesSettingsSection: View {
    @Bindable var model: AppViewModel
    @Environment(ProfileSession.self) private var profiles
    @Environment(PlaybackCoordinator.self) private var playback
    @State private var renaming: SavedConnection?
    @State private var newName = ""
    @State private var removing: SavedConnection?
    @State private var reauthenticating: SavedConnection?
    @State private var linkedIDs: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("MEDIA SOURCES", systemImage: "server.rack")
                .font(.caption.bold()).foregroundStyle(KyroTheme.highlight)
            if model.connections.isEmpty {
                Text("No media servers yet. HayReel works without one; add Silo or Jellyfin to browse a library.")
                    .font(.subheadline).foregroundStyle(KyroTheme.textSecondary)
            }
            ForEach(model.connections) { connection in
                connectionRow(connection)
            }
            Button { model.isPresentingSourcePicker = true } label: {
                Label("Add Media Source", systemImage: "plus").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).tint(AppPalette.accent)
        }
        .padding(20).frame(maxWidth: .infinity, alignment: .leading)
        .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius))
        .task(id: model.connections.map(\.id)) {
            if let profile = profiles.activeProfile {
                linkedIDs = await profiles.linkedConnectionIDs(for: profile, among: model.connections)
            }
        }
        .alert("Rename connection", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Save") { if let renaming { model.rename(renaming, to: newName) }; renaming = nil }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .confirmationDialog("Remove \(removing?.displayName ?? "connection")?",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                if let removing {
                    if removing.id == model.activeConnectionID { playback.close() }
                    model.remove(removing)
                    Task { await profiles.forgetConnection(removing.id) }
                }
                removing = nil
            }
        } message: {
            Text("Its saved sign-in is deleted from this device. Profiles are not affected.")
        }
        .sheet(item: $reauthenticating) { connection in
            NavigationStack {
                ServerConnectView(model: model, provider: connection.provider, existing: connection) {
                    reauthenticating = nil
                }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { reauthenticating = nil } } }
            }
        }
    }

    private func connectionRow(_ connection: SavedConnection) -> some View {
        let isActive = connection.id == model.activeConnectionID
        let signedIn = model.isSignedIn(connection)
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isActive ? KyroTheme.highlight : KyroTheme.textSecondary)
                .font(.title3)
            VStack(alignment: .leading, spacing: 3) {
                Text(connection.displayName).font(.headline)
                Text("\(connection.provider.displayName) · \(connection.serverURL)")
                    .font(.caption).foregroundStyle(KyroTheme.textSecondary).lineLimit(1)
                HStack(spacing: 8) {
                    if !signedIn { Text("Signed out").font(.caption2.bold()).foregroundStyle(.orange) }
                    if linkedIDs.contains(connection.id), let name = profiles.activeProfile?.name {
                        Text("Linked to \(name)").font(.caption2).foregroundStyle(KyroTheme.textSecondary)
                    }
                }
            }
            Spacer()
            Menu {
                if !isActive && signedIn {
                    Button("Use This Server") { playback.close(); model.selectConnection(connection.id) }
                }
                Button(signedIn ? "Sign In Again" : "Sign In") { reauthenticating = connection }
                    .disabled(model.jellyfinSignOutPending.contains(connection.id))
                Button("Rename") { newName = connection.displayName; renaming = connection }
                if signedIn {
                    Button("Sign Out") {
                        if isActive { playback.close() }
                        model.signOut(connection)
                    }
                }
                Button("Remove", role: .destructive) { removing = connection }
            } label: {
                Image(systemName: "ellipsis.circle").font(.title3)
            }
            .accessibilityLabel("Options for \(connection.displayName)")
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard !isActive else { return }
            if signedIn { playback.close(); model.selectConnection(connection.id) }
            else if !model.jellyfinSignOutPending.contains(connection.id) { reauthenticating = connection }
        }
    }
}
