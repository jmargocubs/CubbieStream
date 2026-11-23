import SwiftUI
import KyroXProfiles

/// Kyro X entry point. Local profiles come first; a media server is optional and can be added
/// at any time. Silo, Jellyfin and IPTV are all providers, and none of them gates launch.
struct KyroXRootView: View {
    @State private var profiles = ProfileSession()
    @State private var model = AppViewModel()

    var body: some View {
        Group {
#if DEBUG
            if KyroFixtureMode.isEnabled {
                CubbieStreamRootView(model: model)
            } else {
                content
            }
#else
            content
#endif
        }
        .environment(profiles)
        .tint(KyroTheme.highlight)
        .preferredColorScheme(.dark)
        .task {
            model.onAuthenticated = { [profiles] connection, user in
                Task { await profiles.linkActiveProfile(to: connection, remoteUserID: user.id) }
            }
            await profiles.load()
        }
    }

    @ViewBuilder private var content: some View {
        switch profiles.phase {
        case .loading:
            KyroStartupView()
        case .needsFirstProfile:
            FirstRunView()
        case .choosingProfile:
            ProfilePickerView()
        case .ready:
            CubbieStreamRootView(model: model)
                .id(profiles.activeProfile?.id.description ?? "none")
        case .storageUnavailable(let message):
            VStack(spacing: 16) {
                KyroWordmark()
                Text(message).multilineTextAlignment(.center).foregroundStyle(KyroTheme.textSecondary)
                Button("Try Again") { Task { await profiles.load() } }.buttonStyle(.borderedProminent)
            }
            .padding(32).frame(maxWidth: .infinity, maxHeight: .infinity).background(KyroTheme.background)
        }
    }
}

// MARK: - First run

struct FirstRunView: View {
    @Environment(ProfileSession.self) private var profiles
    @State private var started = false

    var body: some View {
        ZStack {
            KyroXBackdrop()
            if started {
                ScrollView {
                    ProfileEditorForm(title: "Create your profile",
                                      subtitle: "Profiles stay on this device. You can add a media server next, or later in Settings.",
                                      confirmTitle: "Create Profile") { draft in
                        await profiles.create(name: draft.name, isChild: draft.isChild,
                                              avatar: draft.avatar, pin: draft.pin)
                    }
                    .padding(.horizontal, 22).padding(.vertical, 40)
                }
                .transition(.opacity)
            } else {
                VStack(spacing: 22) {
                    Spacer()
                    KyroWordmark(height: 64)
                    Text("Your movies, shows and live TV from the servers you choose.")
                        .font(.title3).multilineTextAlignment(.center)
                        .foregroundStyle(KyroTheme.textSecondary).padding(.horizontal, 32)
                    Spacer()
                    Button { withAnimation(KyroTheme.Motion.reveal) { started = true } } label: {
                        Text("Get Started").font(.headline).frame(maxWidth: .infinity).padding(16)
                            .background(KyroTheme.accent, in: RoundedRectangle(cornerRadius: 14))
                            .foregroundStyle(KyroTheme.textPrimary)
                    }
                    .padding(.horizontal, 28).padding(.bottom, 40)
                    .accessibilityIdentifier("firstRun.getStarted")
                }
            }
        }
    }
}

// MARK: - Who's watching

struct ProfilePickerView: View {
    @Environment(ProfileSession.self) private var profiles
    @State private var pinTarget: ProfileSummary?
    @State private var isAdding = false

    var body: some View {
        ZStack {
            KyroXBackdrop()
            ScrollView {
                VStack(spacing: 28) {
                    KyroWordmark(height: 44).padding(.top, 48)
                    Text("Who's watching?").font(.title.bold()).foregroundStyle(KyroTheme.textPrimary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 20)], spacing: 24) {
                        ForEach(profiles.profiles) { profile in
                            Button {
                                if profile.hasPIN { pinTarget = profile }
                                else { Task { await profiles.select(profile) } }
                            } label: { ProfileTileView(profile: profile) }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(profile.name)\(profile.hasPIN ? ", PIN protected" : "")")
                        }
                        Button { isAdding = true } label: {
                            VStack(spacing: 10) {
                                Image(systemName: "plus").font(.system(size: 34, weight: .semibold))
                                    .frame(width: 96, height: 96)
                                    .background(KyroTheme.surface, in: RoundedRectangle(cornerRadius: 24))
                                    .overlay(RoundedRectangle(cornerRadius: 24).stroke(KyroTheme.surfaceBorder))
                                Text("Add Profile").font(.subheadline).foregroundStyle(KyroTheme.textSecondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 24)
                    if let error = profiles.errorMessage, pinTarget == nil {
                        Text(error).font(.footnote).foregroundStyle(.red)
                    }
                }
            }
        }
        .sheet(item: $pinTarget) { profile in
            PINEntrySheet(profile: profile)
                .presentationDetents([.medium])
        }
        .sheet(isPresented: $isAdding) {
            ScrollView {
                ProfileEditorForm(title: "Add a profile", subtitle: nil, confirmTitle: "Create Profile") { draft in
                    let created = await profiles.create(name: draft.name, isChild: draft.isChild,
                                                        avatar: draft.avatar, pin: draft.pin)
                    if created { isAdding = false }
                    return created
                }
                .padding(22)
            }
            .background(KyroTheme.background)
        }
    }
}

struct ProfileTileView: View {
    let profile: ProfileSummary
    var size: CGFloat = 96

    var body: some View {
        VStack(spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                Text(profile.avatar ?? String(profile.name.prefix(1)).uppercased())
                    .font(.system(size: size * 0.48))
                    .frame(width: size, height: size)
                    .background(
                        LinearGradient(colors: [KyroTheme.accent.opacity(0.55), KyroTheme.burgundy.opacity(0.55)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: size * 0.25))
                if profile.hasPIN {
                    Image(systemName: "lock.fill").font(.caption.bold()).padding(6)
                        .background(.black.opacity(0.6), in: Circle()).offset(x: 4, y: 4)
                }
            }
            Text(profile.name).font(.subheadline.weight(.semibold))
                .foregroundStyle(KyroTheme.textPrimary).lineLimit(1)
            if profile.isChild {
                Text("Kids").font(.caption2.bold()).foregroundStyle(KyroTheme.highlight)
            }
        }
    }
}

struct PINEntrySheet: View {
    @Environment(ProfileSession.self) private var profiles
    @Environment(\.dismiss) private var dismiss
    let profile: ProfileSummary
    @State private var pin = ""
    @State private var isChecking = false

    var body: some View {
        VStack(spacing: 20) {
            ProfileTileView(profile: profile, size: 72)
            Text("Enter PIN").font(.headline)
            SecureField("PIN", text: $pin)
                .keyboardType(.numberPad).textContentType(.oneTimeCode)
                .multilineTextAlignment(.center).font(.title2.monospacedDigit())
                .padding(12).background(KyroTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                .frame(maxWidth: 220)
                .accessibilityIdentifier("profile.pin")
            if let error = profiles.errorMessage {
                Text(error).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
            }
            Button {
                isChecking = true
                Task {
                    if await profiles.select(profile, pin: pin) { dismiss() }
                    pin = ""
                    isChecking = false
                }
            } label: {
                Text(isChecking ? "Checking…" : "Continue").frame(maxWidth: 220)
            }
            .buttonStyle(.borderedProminent)
            .disabled(pin.count < 4 || isChecking)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(KyroTheme.background)
    }
}

// MARK: - Profile editor

struct ProfileDraft {
    var name = ""
    var avatar: String? = ProfileEditorForm.avatars.first
    var isChild = false
    var pin: String?
}

struct ProfileEditorForm: View {
    static let avatars = ["🎬", "🍿", "🦊", "🐼", "🦁", "🐸", "🚀", "🎮", "⚽️", "🎧", "🌙", "🌈"]

    let title: String
    let subtitle: String?
    let confirmTitle: String
    var initial = ProfileDraft()
    /// Returns whether saving succeeded. Errors are shown from `ProfileSession.errorMessage`.
    let onSave: (ProfileDraft) async -> Bool

    @Environment(ProfileSession.self) private var profiles
    @State private var draft = ProfileDraft()
    @State private var usesPIN = false
    @State private var pin = ""
    @State private var isSaving = false
    @State private var didLoad = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.title.bold()).foregroundStyle(KyroTheme.textPrimary)
                if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(KyroTheme.textSecondary) }
            }
            TextField("Name", text: $draft.name)
                .textInputAutocapitalization(.words)
                .padding(14).background(KyroTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityIdentifier("profile.name")
            Text("AVATAR").font(KyroTheme.TypeScale.eyebrow).tracking(2).foregroundStyle(KyroTheme.highlight)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6), spacing: 10) {
                ForEach(Self.avatars, id: \.self) { emoji in
                    Button { draft.avatar = emoji } label: {
                        Text(emoji).font(.title2).frame(maxWidth: .infinity, minHeight: 48)
                            .background(KyroTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12)
                                .stroke(draft.avatar == emoji ? KyroTheme.highlight : .clear, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Avatar \(emoji)\(draft.avatar == emoji ? ", selected" : "")")
                }
            }
            Toggle("Kids profile", isOn: $draft.isChild)
            Toggle("Require a PIN", isOn: $usesPIN)
            if usesPIN {
                SecureField("4–8 digit PIN", text: $pin)
                    .keyboardType(.numberPad).textContentType(.newPassword)
                    .padding(14).background(KyroTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityIdentifier("profile.newPIN")
            }
            if let error = profiles.errorMessage {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
            Button {
                isSaving = true
                var submitted = draft
                submitted.pin = usesPIN ? pin : nil
                Task {
                    _ = await onSave(submitted)
                    isSaving = false
                }
            } label: {
                HStack {
                    Spacer()
                    if isSaving { ProgressView().tint(KyroTheme.textPrimary) }
                    Text(isSaving ? "Saving…" : confirmTitle)
                    Spacer()
                }
                .font(.headline).foregroundStyle(KyroTheme.textPrimary)
                .padding(16).background(KyroTheme.accent, in: RoundedRectangle(cornerRadius: 14))
            }
            .disabled(isSaving || draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
            .accessibilityIdentifier("profile.save")
        }
        .tint(KyroTheme.highlight)
        .onAppear {
            guard !didLoad else { return }
            didLoad = true
            draft = initial
        }
    }
}

/// Dark Kyro X backdrop shared by first-run, profile and provider screens.
struct KyroXBackdrop: View {
    var body: some View {
        ZStack {
            KyroTheme.background
            RadialGradient(colors: [KyroTheme.accent.opacity(0.26), .clear], center: .init(x: 0.8, y: 0.2),
                           startRadius: 4, endRadius: 360)
            RadialGradient(colors: [KyroTheme.burgundy.opacity(0.18), .clear], center: .init(x: 0.15, y: 0.85),
                           startRadius: 4, endRadius: 340)
        }
        .ignoresSafeArea()
    }
}
