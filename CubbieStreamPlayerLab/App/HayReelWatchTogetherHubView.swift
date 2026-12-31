import SwiftUI

/// HayReel Watch Together hub: active session, join-by-code, share, leave.
struct HayReelWatchTogetherHubView: View {
    @Bindable var store: HayReelWatchTogetherStore
    var displayName: String
    var onOpenTitle: ((HayReelWatchTogetherTitleRef) -> Void)?

    @State private var joinCodeInput = ""
    @State private var sharePayload: SharePayload?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: HayReelMetrics.largePadding) {
                header
                if store.phase.isActive, let session = store.session {
                    activeCard(session)
                    participants(session)
                } else {
                    joinCard
                    emptyHint
                }
                if let message = store.statusMessage, !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(HayReelColor.secondaryText)
                }
            }
            .padding(.horizontal, HayReelMetrics.padding)
            .padding(.top, HayReelMetrics.smallPadding)
            .padding(.bottom, HayReelMetrics.largePadding)
        }
        .background(HayReelColor.background.ignoresSafeArea())
        .navigationTitle("Watch Together")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(HayReelColor.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .sheet(item: $sharePayload) { payload in
            ActivityShareSheet(items: [payload.text])
        }
        .onChange(of: store.pendingOpenTitle) { _, title in
            if let title = store.consumePendingOpenTitle() {
                onOpenTitle?(title)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("WATCH TOGETHER")
                .font(.caption.bold())
                .tracking(1.2)
                .foregroundStyle(HayReelColor.secondaryText)
            Text("Play the same title in sync with nearby HayReel devices.")
                .font(.hayHeadline)
                .foregroundStyle(HayReelColor.onSurface)
            Text(store.chromeLine)
                .font(.caption)
                .foregroundStyle(HayReelColor.secondaryText)
        }
    }

    private func activeCard(_ session: HayReelWatchTogetherSession) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(session.title.detailLine)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(HayReelColor.onSurface)
                .lineLimit(3)
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("JOIN CODE")
                        .font(.caption2.bold())
                        .tracking(1.1)
                        .foregroundStyle(HayReelColor.secondaryText)
                    Text(session.joinCode)
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .foregroundStyle(HayReelColor.onSurface)
                        .textSelection(.enabled)
                }
                Spacer(minLength: 0)
                Text(store.role?.title ?? "")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(HayReelColor.surfaceElevated))
                    .foregroundStyle(HayReelColor.onSurface)
            }
            Text(session.watchingLine)
                .font(.caption)
                .foregroundStyle(HayReelColor.secondaryText)

            HStack(spacing: 10) {
                Button("Share Code") {
                    sharePayload = SharePayload(
                        text: HayReelWatchTogetherPresentation.shareText(
                            code: session.joinCode, title: session.title.title))
                }
                .buttonStyle(HayReelSecondaryButtonStyle())

                if !session.title.mediaID.isEmpty {
                    Button("Open Title") {
                        onOpenTitle?(session.title)
                    }
                    .buttonStyle(HayReelSecondaryButtonStyle())
                }
            }

            Button(store.role == .host ? "End Session" : "Leave", role: .destructive) {
                store.leave()
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(HayReelColor.error)
        }
        .padding(HayReelMetrics.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            HayReelColor.surface,
            in: RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous)
                .stroke(HayReelColor.outline, lineWidth: 1)
        )
    }

    private func participants(_ session: HayReelWatchTogetherSession) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("PARTICIPANTS")
                .font(.caption2.bold())
                .tracking(1.1)
                .foregroundStyle(HayReelColor.secondaryText)
            ForEach(session.participants) { person in
                HStack(spacing: 12) {
                    Image(systemName: person.role == .host ? "star.circle.fill" : "person.circle.fill")
                        .foregroundStyle(HayReelColor.onSurface.opacity(0.85))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(person.displayName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(HayReelColor.onSurface)
                        Text(person.roleTitle)
                            .font(.caption2)
                            .foregroundStyle(HayReelColor.secondaryText)
                    }
                    Spacer(minLength: 0)
                    if person.id == store.localParticipant?.id {
                        Text("You")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(HayReelColor.secondaryText)
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .padding(HayReelMetrics.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            HayReelColor.surface,
            in: RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous)
                .stroke(HayReelColor.outline, lineWidth: 1)
        )
    }

    private var joinCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Join with a Code")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(HayReelColor.onSurface)
            TextField("Enter code", text: $joinCodeInput)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .font(.title3.weight(.semibold).monospaced())
                .padding(14)
                .background(
                    HayReelColor.surfaceElevated,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .foregroundStyle(HayReelColor.onSurface)
            Button("Join Nearby Session") {
                let ok = store.join(code: joinCodeInput, displayName: displayName)
                if ok { joinCodeInput = store.session?.joinCode ?? joinCodeInput }
            }
            .buttonStyle(HayReelPrimaryButtonStyle())
            .disabled(!HayReelWatchTogetherPresentation.isValidJoinCode(joinCodeInput))
            Text("Stay on the same Wi‑Fi or personal hotspot as the host. Both devices need the title in a connected library.")
                .font(.caption)
                .foregroundStyle(HayReelColor.secondaryText)
        }
        .padding(HayReelMetrics.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            HayReelColor.surface,
            in: RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous)
                .stroke(HayReelColor.outline, lineWidth: 1)
        )
    }

    private var emptyHint: some View {
        HayReelEmptyStateView(
            icon: "person.2.wave.2",
            title: "No active session",
            subtitle: "Open a movie or episode and tap Watch Together to host, or join with a code above."
        )
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }
}

private struct SharePayload: Identifiable {
    let id = UUID()
    let text: String
}

private struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// Compact strip shown over the fullscreen player while a Watch Together session is live.
struct HayReelWatchTogetherPlayerChrome: View {
    @Bindable var store: HayReelWatchTogetherStore

    var body: some View {
        if store.isActive {
            HStack(spacing: 10) {
                Image(systemName: "person.2.wave.2.fill")
                    .font(.caption.weight(.semibold))
                Text(store.chromeLine)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Button("Leave") { store.leave() }
                    .font(.caption.weight(.bold))
            }
            .foregroundStyle(HayReelColor.onSurface)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: Capsule())
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Watch Together, \(store.chromeLine)")
        }
    }
}

/// Sheet after hosting from detail: shows the join code and share action.
struct HayReelWatchTogetherHostSheet: View {
    let session: HayReelWatchTogetherSession
    var onDismiss: () -> Void
    @State private var sharePayload: SharePayload?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 20) {
                Text("You're hosting")
                    .font(.title2.bold())
                    .foregroundStyle(HayReelColor.onSurface)
                Text(session.title.detailLine)
                    .font(.subheadline)
                    .foregroundStyle(HayReelColor.secondaryText)
                Text(session.joinCode)
                    .font(.system(size: 44, weight: .bold, design: .rounded))
                    .foregroundStyle(HayReelColor.onSurface)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .textSelection(.enabled)
                Text("Share this code with nearby guests. They join from Settings → Watch Together.")
                    .font(.footnote)
                    .foregroundStyle(HayReelColor.secondaryText)
                Button("Share Code") {
                    sharePayload = SharePayload(
                        text: HayReelWatchTogetherPresentation.shareText(
                            code: session.joinCode, title: session.title.title))
                }
                .buttonStyle(HayReelPrimaryButtonStyle())
                Button("Done", action: onDismiss)
                    .buttonStyle(HayReelSecondaryButtonStyle())
                Spacer(minLength: 0)
            }
            .padding(24)
            .background(HayReelColor.background.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close", action: onDismiss)
                }
            }
            .sheet(item: $sharePayload) { payload in
                ActivityShareSheet(items: [payload.text])
            }
        }
        .presentationDetents([.medium])
    }
}
