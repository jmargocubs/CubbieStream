import SwiftUI

/// Living-room Featured hero for Live TV Home.
/// Focus pages over shared `HayReelLiveTVPresentation.FeaturedHeroCard` selection;
/// auto-advances every 7s when Reduce Motion is off and focus is idle.
struct HayReelLiveTVHeroCarousel: View {
    @Environment(HayReelSession.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let cards: [HayReelLiveTVPresentation.FeaturedHeroCard]
    var onBrowseChannels: () -> Void = {}
    var onOpenGuide: () -> Void = {}

    @State private var pageIndex = 0
    @State private var focusedChannelID: String?
    @State private var isInteracting = false
    @State private var advanceGeneration = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(
                title: HayReelLiveTVPresentation.featuredShelfTitle,
                subtitle: HayReelLiveTVPresentation.featuredShelfSubtitle(count: cards.count)
            )

            if cards.isEmpty {
                welcomeCard
            } else {
                carousel
                pageDots
            }
        }
        .focusSection()
        .accessibilityIdentifier("hayreel.live.home.featured")
        .onChange(of: featuredIdentity) { _, _ in
            let currentID = cards.indices.contains(pageIndex) ? cards[pageIndex].id : focusedChannelID
            pageIndex = HayReelLiveTVPresentation.retainedFeaturedIndex(
                currentID: currentID,
                cards: cards
            )
            focusedChannelID = cards.indices.contains(pageIndex) ? cards[pageIndex].id : nil
            advanceGeneration += 1
        }
        .task(id: advanceTaskID) {
            await runAutoAdvance()
        }
    }

    private var featuredIdentity: String {
        cards.map(\.id).joined(separator: "|")
    }

    private var advanceTaskID: String {
        "\(advanceGeneration)|\(pageIndex)|\(cards.count)|\(isInteracting)|\(reduceMotion)"
    }

    private var welcomeCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(HayReelLiveTVPresentation.featuredWelcomeTitle)
                .font(.title.weight(.bold))
                .foregroundStyle(HayReelTheme.textPrimary)
            Text(HayReelLiveTVPresentation.featuredWelcomeDetail)
                .font(.title3)
                .foregroundStyle(HayReelTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 18) {
                Button(action: onBrowseChannels) {
                    Label(
                        HayReelLiveTVPresentation.featuredWelcomeBrowseTitle,
                        systemImage: "list.bullet"
                    )
                    .font(.headline)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 14)
                }
                .buttonStyle(.card)
                .accessibilityIdentifier("hayreel.live.home.featured.browse")

                Button(action: onOpenGuide) {
                    Label(
                        HayReelLiveTVPresentation.featuredOpenGuideButtonTitle,
                        systemImage: "guidepost"
                    )
                    .font(.headline)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 14)
                }
                .buttonStyle(.card)
                .accessibilityIdentifier("hayreel.live.home.featured.guide")
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, minHeight: 280, alignment: .leading)
        .background(
            HayReelTheme.surfaceElevated,
            in: RoundedRectangle(cornerRadius: 24, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(HayReelTheme.border, lineWidth: 1)
        )
    }

    private var carousel: some View {
        TabView(selection: $pageIndex) {
            ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                heroPage(card)
                    .tag(index)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .frame(maxWidth: .infinity)
        .frame(height: 320)
        .onChange(of: pageIndex) { _, newValue in
            if cards.indices.contains(newValue) {
                focusedChannelID = cards[newValue].id
            }
            pauseInteractionBriefly()
        }
    }

    private func heroPage(_ card: HayReelLiveTVPresentation.FeaturedHeroCard) -> some View {
        let isFavorite = session.isFavorite(card.channel)
        return ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            HayReelTheme.surfaceElevated,
                            HayReelTheme.secondary.opacity(0.55),
                            HayReelTheme.surface
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Text("FEATURED")
                        .font(.caption.weight(.heavy))
                        .tracking(1.0)
                        .foregroundStyle(HayReelTheme.textPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(HayReelTheme.accent.opacity(0.85), in: Capsule())
                    if isFavorite {
                        Image(systemName: "star.fill")
                            .font(.caption)
                            .foregroundStyle(HayReelTheme.highlight)
                            .accessibilityHidden(true)
                    }
                    Spacer(minLength: 8)
                    if let number = card.channel.number {
                        Text("#\(number)")
                            .font(.title3.monospacedDigit().weight(.bold))
                            .foregroundStyle(HayReelTheme.live)
                    }
                }

                Text(card.channel.name)
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(HayReelTheme.textPrimary)
                    .lineLimit(2)

                if let nowCaption = card.nowCaption {
                    Text(nowCaption)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(HayReelTheme.textSecondary)
                        .lineLimit(2)
                } else if let nextCaption = card.nextCaption {
                    Text(nextCaption)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(HayReelTheme.textSecondary)
                        .lineLimit(2)
                } else {
                    Text(card.channel.category)
                        .font(.title3)
                        .foregroundStyle(HayReelTheme.textSecondary)
                        .lineLimit(1)
                }

                if let progress = card.progress {
                    ProgressView(value: progress)
                        .tint(HayReelTheme.live)
                        .frame(maxWidth: 420)
                }

                HStack(spacing: 18) {
                    Button {
                        pauseInteractionBriefly()
                        session.tune(to: card.channel)
                    } label: {
                        Label(
                            HayReelLiveTVPresentation.featuredTuneButtonTitle,
                            systemImage: "play.fill"
                        )
                        .font(.headline.weight(.bold))
                        .padding(.horizontal, 22)
                        .padding(.vertical, 14)
                    }
                    .buttonStyle(.card)
                    .accessibilityLabel(card.featuredCardAccessibilityLabel(isFavorite: isFavorite))
                    .accessibilityIdentifier("hayreel.live.home.featured.watch.\(card.channel.id)")

                    Button {
                        pauseInteractionBriefly()
                        session.toggleFavorite(card.channel)
                    } label: {
                        Label(
                            HayReelLiveTVPresentation.featuredFavoriteButtonTitle(
                                isFavorite: isFavorite
                            ),
                            systemImage: HayReelLiveTVPresentation.featuredFavoriteSystemImage(
                                isFavorite: isFavorite
                            )
                        )
                        .font(.headline.weight(.bold))
                        .padding(.horizontal, 22)
                        .padding(.vertical, 14)
                    }
                    .buttonStyle(.card)
                    .accessibilityLabel(
                        HayReelLiveTVPresentation.featuredFavoriteAccessibilityLabel(
                            channelName: card.channel.name,
                            isFavorite: isFavorite
                        )
                    )
                    .accessibilityIdentifier(
                        "hayreel.live.home.featured.favorite.\(card.channel.id)"
                    )
                }
                .padding(.top, 4)
            }
            .padding(36)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hayreel.live.home.featured.\(card.channel.id)")
        .onAppear {
            focusedChannelID = card.id
        }
    }

    private var pageDots: some View {
        HStack(spacing: 10) {
            ForEach(Array(cards.enumerated()), id: \.element.id) { index, _ in
                Circle()
                    .fill(index == pageIndex ? HayReelTheme.accent : HayReelTheme.textSecondary.opacity(0.35))
                    .frame(width: 10, height: 10)
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 0)
            Text("\(pageIndex + 1) / \(cards.count)")
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(HayReelTheme.textSecondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Featured page \(pageIndex + 1) of \(cards.count)")
    }

    private func pauseInteractionBriefly() {
        isInteracting = true
        advanceGeneration += 1
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            isInteracting = false
            advanceGeneration += 1
        }
    }

    private func runAutoAdvance() async {
        guard HayReelLiveTVPresentation.featuredAutoAdvanceEnabled(
            cardCount: cards.count,
            reduceMotion: reduceMotion,
            isInteracting: isInteracting
        ) else { return }
        let delay = HayReelLiveTVPresentation.featuredAdvanceSeconds
        do {
            try await Task.sleep(for: .seconds(delay))
        } catch {
            return
        }
        guard !Task.isCancelled else { return }
        guard HayReelLiveTVPresentation.featuredAutoAdvanceEnabled(
            cardCount: cards.count,
            reduceMotion: reduceMotion,
            isInteracting: isInteracting
        ) else { return }
        pageIndex = HayReelLiveTVPresentation.featuredNextIndex(
            current: pageIndex,
            count: cards.count
        )
    }
}
