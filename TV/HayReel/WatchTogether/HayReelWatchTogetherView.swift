import SwiftUI

/// Focus-first Watch Together hub: create, join by code, lobby, host-led start.
struct HayReelWatchTogetherView: View {
    @Environment(HayReelSession.self) private var session
    @State private var joinCode = ""
    @State private var joinError: String?
    @FocusState private var joinFocused: Bool

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 28) {
                header
                if let active = session.activeWatchParty {
                    activePartyCard(active)
                }
                createSection
                joinSection
                if !session.recentWatchParties.isEmpty {
                    recentSection
                }
            }
            .padding(.horizontal, 60)
            .padding(.vertical, 40)
        }
        .background(HayReelBackdrop())
        .navigationTitle("Watch Together")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Watch Together")
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(HayReelTheme.textPrimary)
            Text("Start a living-room party, share a short code, and keep play/pause in sync.")
                .font(.title3)
                .foregroundStyle(HayReelTheme.textSecondary)
        }
        .focusSection()
    }

    private func activePartyCard(_ party: HayReelWatchParty) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Label(party.phase.title, systemImage: party.phase.systemImage)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(phaseColor(party.phase))
                Text(party.isHost ? "HOST" : "GUEST")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(HayReelTheme.accent)
                Spacer(minLength: 0)
                Text("CODE \(party.code)")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(HayReelTheme.highlight)
            }
            Text(party.title)
                .font(.title2.weight(.bold))
                .foregroundStyle(HayReelTheme.textPrimary)
            Text(party.statusLabel)
                .font(.body)
                .foregroundStyle(HayReelTheme.textSecondary)
            HStack(spacing: 16) {
                Button {
                    session.openWatchPartyDetail(id: party.id)
                } label: {
                    Label("Open Lobby", systemImage: "person.3.fill")
                        .frame(minWidth: 180, minHeight: 56)
                }
                .buttonStyle(.borderedProminent)

                if party.phase == .playing || party.phase == .paused {
                    Button {
                        session.resumeWatchPartyPlayback(partyID: party.id)
                    } label: {
                        Label("Return to Playback", systemImage: "play.rectangle.fill")
                            .frame(minWidth: 220, minHeight: 56)
                    }
                    .buttonStyle(.bordered)
                }

                Button {
                    session.leaveWatchParty(id: party.id)
                } label: {
                    Label(party.isHost ? "End Party" : "Leave", systemImage: "rectangle.portrait.and.arrow.right")
                        .frame(minWidth: 160, minHeight: 56)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HayReelTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(HayReelTheme.border, lineWidth: 2)
        )
        .focusSection()
    }

    private var createSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(
                title: "Start a Party",
                subtitle: "Pick a movie or episode from your library. You become the host."
            )
            if createCandidates.isEmpty {
                emptyCreate
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 24) {
                        ForEach(createCandidates) { item in
                            HayReelPosterCard(
                                title: item.title,
                                subtitle: item.year.map(String.init) ?? item.subtitle,
                                badge: "HOST",
                                accentHex: item.accent
                            ) {
                                session.createWatchParty(from: item)
                            }
                        }
                    }
                    .padding(.vertical, 8)
                }
                .focusSection()
            }
        }
    }

    private var createCandidates: [MediaItem] {
        let playable = (session.movies + session.episodes)
            .filter { $0.kind == .movie || $0.kind == .episode }
        let continueFirst = session.continueWatching
        var seen = Set<String>()
        var result: [MediaItem] = []
        for item in continueFirst + playable {
            guard seen.insert(item.id).inserted else { continue }
            result.append(item)
            if result.count >= 12 { break }
        }
        return result
    }

    private var emptyCreate: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("No playable titles yet")
                .font(.headline)
                .foregroundStyle(HayReelTheme.textPrimary)
            Button {
                session.selectedTab = .library
            } label: {
                Label("Browse Library", systemImage: "square.stack.fill")
                    .frame(minWidth: 200, minHeight: 56)
            }
            .buttonStyle(.bordered)
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .focusSection()
    }

    private var joinSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(
                title: "Join with a Code",
                subtitle: "Enter the 6-character code from another Apple TV or phone."
            )
            HStack(spacing: 20) {
                TextField("Party code", text: $joinCode)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .focused($joinFocused)
                    .font(.title2.weight(.bold))
                    .padding(.horizontal, 24)
                    .frame(width: 280, height: 72)
                    .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .onChange(of: joinCode) { _, newValue in
                        let normalized = HayReelWatchPartyCode.normalize(newValue)
                        if normalized != newValue {
                            joinCode = String(normalized.prefix(6))
                        }
                        joinError = nil
                    }

                Button {
                    joinFocused = false
                    if let error = session.joinWatchParty(code: joinCode) {
                        joinError = error
                    } else {
                        joinCode = ""
                    }
                } label: {
                    Label("Join", systemImage: "person.badge.plus")
                        .frame(minWidth: 160, minHeight: 64)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!HayReelWatchPartyCode.isValid(joinCode))
            }
            .focusSection()

            if let joinError {
                Text(joinError)
                    .font(.callout)
                    .foregroundStyle(HayReelTheme.live)
            }

            Text("Preview tip: host codes from this Apple TV appear under Recent Parties so you can rehearse the join flow.")
                .font(.callout)
                .foregroundStyle(HayReelTheme.textSecondary)
        }
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(
                title: "Recent Parties",
                subtitle: "Reopen a lobby or reuse a code while it is still active."
            )
            ForEach(session.recentWatchParties) { party in
                partyRow(party)
            }
        }
    }

    private func partyRow(_ party: HayReelWatchParty) -> some View {
        HStack(spacing: 24) {
            accentPoster(party)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    Label(party.phase.title, systemImage: party.phase.systemImage)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(phaseColor(party.phase))
                    Text(party.kindRaw.uppercased())
                        .font(.caption.weight(.bold))
                        .foregroundStyle(HayReelTheme.accent)
                    Text(party.code)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(HayReelTheme.highlight)
                }
                Text(party.title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(HayReelTheme.textPrimary)
                Text(party.statusLabel)
                    .font(.body)
                    .foregroundStyle(HayReelTheme.textSecondary)
            }
            Spacer(minLength: 0)
            if party.isActive {
                Button {
                    session.openWatchPartyDetail(id: party.id)
                } label: {
                    Text("Open")
                        .frame(minWidth: 120, minHeight: 52)
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button {
                    joinCode = party.code
                } label: {
                    Text("Use Code")
                        .frame(minWidth: 120, minHeight: 52)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(22)
        .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .focusSection()
    }

    private func accentPoster(_ party: HayReelWatchParty) -> some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [
                        Self.color(from: party.accent) ?? HayReelTheme.accent,
                        HayReelTheme.surfaceElevated,
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .frame(width: 90, height: 130)
            .overlay {
                Image(systemName: "person.3.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(HayReelTheme.textPrimary.opacity(0.45))
            }
    }

    private func phaseColor(_ phase: HayReelWatchPartyPhase) -> Color {
        switch phase {
        case .lobby: HayReelTheme.highlight
        case .playing: HayReelTheme.accent
        case .paused: HayReelTheme.textSecondary
        case .ended: HayReelTheme.live
        }
    }

    private static func color(from hex: String) -> Color? {
        guard hex.hasPrefix("#"), hex.count == 7 else { return nil }
        let raw = hex.dropFirst()
        guard let value = UInt64(raw, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xFF) / 255
        let g = Double((value >> 8) & 0xFF) / 255
        let b = Double(value & 0xFF) / 255
        return Color(red: r, green: g, blue: b)
    }
}

/// Lobby surface: participants, ready state, host start, synced controls.
struct HayReelWatchPartyLobbyView: View {
    @Environment(HayReelSession.self) private var session
    let partyID: String

    var body: some View {
        Group {
            if let party = session.watchParty(id: partyID) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        HStack {
                            Spacer()
                            Button {
                                session.dismissWatchPartyDetail()
                            } label: {
                                Label("Close", systemImage: "xmark")
                                    .frame(minWidth: 120, minHeight: 52)
                            }
                            .buttonStyle(.bordered)
                        }
                        header(party)
                        codeBanner(party)
                        participants(party)
                        actions(party)
                    }
                    .padding(60)
                }
                .background(HayReelBackdrop())
            } else {
                VStack(spacing: 24) {
                    Text("This party is no longer available.")
                        .foregroundStyle(HayReelTheme.textSecondary)
                    Button("Close") {
                        session.dismissWatchPartyDetail()
                    }
                    .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(HayReelBackdrop())
            }
        }
    }

    private func header(_ party: HayReelWatchParty) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Label(party.phase.title, systemImage: party.phase.systemImage)
                    .font(.headline)
                    .foregroundStyle(HayReelTheme.accent)
                Text(party.isHost ? "You are hosting" : "You joined as a guest")
                    .font(.headline)
                    .foregroundStyle(HayReelTheme.textSecondary)
            }
            Text(party.title)
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(HayReelTheme.textPrimary)
            Text(party.subtitle)
                .font(.title3)
                .foregroundStyle(HayReelTheme.textSecondary)
            if party.phase == .playing || party.phase == .paused {
                Text("Synced at \(party.positionLabel)")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(HayReelTheme.highlight)
            }
        }
        .focusSection()
    }

    private func codeBanner(_ party: HayReelWatchParty) -> some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                Text("JOIN CODE")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(HayReelTheme.textSecondary)
                Text(party.code)
                    .font(.system(size: 48, weight: .bold, design: .rounded))
                    .foregroundStyle(HayReelTheme.textPrimary)
                    .monospacedDigit()
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 8) {
                Text("\(party.participantCount) watching")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(HayReelTheme.textPrimary)
                Text(party.statusLabel)
                    .font(.callout)
                    .foregroundStyle(HayReelTheme.textSecondary)
            }
        }
        .padding(28)
        .background(HayReelTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .focusSection()
    }

    private func participants(_ party: HayReelWatchParty) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(title: "Participants")
            ForEach(party.participants) { person in
                HStack(spacing: 18) {
                    Image(systemName: person.isHost ? "crown.fill" : "person.fill")
                        .font(.title2)
                        .foregroundStyle(person.isHost ? HayReelTheme.highlight : HayReelTheme.accent)
                        .frame(width: 44)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(person.displayName + (person.isLocal ? " (this Apple TV)" : ""))
                            .font(.headline)
                            .foregroundStyle(HayReelTheme.textPrimary)
                        Text(person.isHost ? "Host" : (person.isReady ? "Ready" : "Joining…"))
                            .font(.callout)
                            .foregroundStyle(HayReelTheme.textSecondary)
                    }
                    Spacer()
                    if person.isReady {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(HayReelTheme.accent)
                    }
                }
                .padding(20)
                .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .focusSection()
    }

    private func actions(_ party: HayReelWatchParty) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 16) {
                if party.isHost && party.phase == .lobby {
                    Button {
                        session.invitePreviewGuests(partyID: party.id)
                    } label: {
                        Label("Invite Preview Guests", systemImage: "person.badge.plus")
                            .frame(minWidth: 240, minHeight: 64)
                    }
                    .buttonStyle(.bordered)

                    Button {
                        session.startWatchPartyPlayback(partyID: party.id)
                    } label: {
                        Label("Start Watching", systemImage: "play.fill")
                            .frame(minWidth: 220, minHeight: 64)
                    }
                    .buttonStyle(.borderedProminent)
                }

                if party.phase == .playing || party.phase == .paused {
                    Button {
                        session.resumeWatchPartyPlayback(partyID: party.id)
                    } label: {
                        Label("Return to Playback", systemImage: "play.rectangle.fill")
                            .frame(minWidth: 220, minHeight: 64)
                    }
                    .buttonStyle(.borderedProminent)

                    if party.isHost {
                        Button {
                            session.toggleWatchPartyPlayPause(partyID: party.id)
                        } label: {
                            Label(
                                party.isPlaying ? "Pause for Everyone" : "Play for Everyone",
                                systemImage: party.isPlaying ? "pause.fill" : "play.fill"
                            )
                            .frame(minWidth: 240, minHeight: 64)
                        }
                        .buttonStyle(.bordered)
                    }
                }

                Button {
                    session.openLibraryDetail(itemID: party.itemID)
                } label: {
                    Label("Title Details", systemImage: "info.circle")
                        .frame(minWidth: 180, minHeight: 64)
                }
                .buttonStyle(.bordered)

                Button {
                    session.leaveWatchParty(id: party.id)
                } label: {
                    Label(party.isHost ? "End Party" : "Leave Party",
                          systemImage: "rectangle.portrait.and.arrow.right")
                        .frame(minWidth: 180, minHeight: 64)
                }
                .buttonStyle(.bordered)
            }
            .focusSection()

            Text(party.isHost
                 ? "Guests join with the code above. Host controls start, pause, and resume for the room."
                 : "Playback follows the host. When they start or pause, this Apple TV stays in sync.")
                .font(.callout)
                .foregroundStyle(HayReelTheme.textSecondary)
        }
    }
}
