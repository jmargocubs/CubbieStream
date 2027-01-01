import Foundation
import Observation
import SwiftUI
import UIKit

@MainActor @Observable
final class PlaybackCoordinator {
    private(set) var state = PlaybackSessionState()
    private(set) var session: PlaybackViewModel?
    private(set) var title: String?
    private(set) var currentItem: MediaItem?
    /// Item whose provider source is still being resolved. The app shell paints the same
    /// cinematic splash used during engine startup, then `start` transfers presentation to
    /// the player without an artificial delay.
    private(set) var preparingItem: MediaItem?
    private var preparedArtwork: SplashArtwork?
    private(set) var currentLiveChannel: IPTVChannel?
    private(set) var liveChannels: [IPTVChannel] = []
    /// EPG listings for `currentLiveChannel`, pushed by the Live TV owner (IPTVService).
    private(set) var liveProgramSurface: HayReelLiveTVPresentation.ProgramSurface?
    private(set) var isPictureInPictureAvailable = false
    var pictureInPictureMessage: String?
    @ObservationIgnored private var startTask: Task<Void, Never>?
    @ObservationIgnored private let pictureInPictureManager = PictureInPictureManager()
    @ObservationIgnored private let playbackReportQueue = PlaybackReportQueue()
    @ObservationIgnored private let mediaCommandRouter: MediaCommandRouter
    @ObservationIgnored private let systemMediaControls: SystemMediaControls

    init() {
        let router = MediaCommandRouter()
        mediaCommandRouter = router
        systemMediaControls = SystemMediaControls(router: router)
        pictureInPictureManager.onAvailabilityChanged = { [weak self] in
            self?.isPictureInPictureAvailable = $0
        }
        pictureInPictureManager.onStarted = { [weak self] in
            self?.changePresentation { $0.enterPictureInPicture() }
        }
        pictureInPictureManager.onStopped = { [weak self] in
            guard let self, PictureInPictureStopPolicy.closesSession(presentation: self.presentation) else { return }
            // AVKit reports the PiP window's own X as a plain stop (restore
            // goes through onRestore). Closing here ends the session instead of
            // handing it to the mini-player, which would need a second X.
            self.close()
        }
        pictureInPictureManager.onRestore = { [weak self] in
            self?.state.expand()
        }
        pictureInPictureManager.onError = { [weak self] in
            self?.pictureInPictureMessage = $0
        }
    }

    var presentation: PlaybackPresentation { state.presentation }

    /// Orientation is not requested here: `PlayerWindowHost` rotates once its window covers the app.
    private func changePresentation(_ change: (inout PlaybackSessionState) -> Void) {
        let old = presentation
        var probe = state
        change(&probe)
        withPresentationTransaction(from: old, to: probe.presentation) { change(&state) }
    }

    /// Runs a presentation change without implicit animation when fullscreen is involved.
    private func withPresentationTransaction(from old: PlaybackPresentation, to new: PlaybackPresentation,
                                             _ body: () -> Void) {
        guard !PresentationAnimationPolicy.animates(from: old, to: new) else { body(); return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, body)
    }

    func isCurrent(itemID: String) -> Bool {
        state.mediaID == itemID && session != nil
    }

    func start(source: PlaybackSource, itemID: String, title: String, item: MediaItem? = nil,
               onStartupFailed: (@MainActor (String) -> Void)? = nil) {
        preparingItem = nil
        currentLiveChannel = nil
        liveChannels = []
        liveProgramSurface = nil
        startSession(source: source, itemID: itemID, title: title, item: item,
                     presentation: .fullscreen, onStartupFailed: onStartupFailed)
        PlaybackStartupTrace.event("coordinator_start_requested")
    }

    func startLive(
        channel: IPTVChannel,
        channels: [IPTVChannel],
        inline: Bool = true,
        autoFailover: Bool = false,
        onStartupFailed: (@MainActor (String) -> Void)? = nil
    ) {
        preparingItem = nil
        guard let url = channel.streamURL else {
            pictureInPictureMessage = "This channel has no playable stream."
            onStartupFailed?("This channel has no playable stream.")
            return
        }
        let channelChanged = currentLiveChannel?.id != channel.id
            || currentLiveChannel?.providerID != channel.providerID
        currentLiveChannel = channel
        liveChannels = channels.filter { $0.streamURL != nil }
        if channelChanged { liveProgramSurface = nil }
        let ordered = liveChannels
        let inlinePresentation = inline
        startSession(
            source: .live(url: url), itemID: channel.id, title: channel.name,
            item: nil, presentation: inline ? .inline : .fullscreen,
            onStartupFailed: { [weak self] err in
                guard let self else { return }
                if autoFailover,
                   let current = self.currentLiveChannel,
                   let index = ordered.firstIndex(where: { $0.id == current.id && $0.providerID == current.providerID }) {
                    let remaining = Array(ordered.suffix(from: index + 1))
                    if let next = remaining.first {
                        self.startLive(
                            channel: next, channels: ordered, inline: inlinePresentation,
                            autoFailover: true, onStartupFailed: onStartupFailed)
                        // Set after startLive so startSession's nil clear does not wipe it.
                        self.pictureInPictureMessage = "Trying next stream…"
                        return
                    }
                }
                // Final failure stays visible for Live TV / Sports banners after the player closes.
                self.pictureInPictureMessage = err
                onStartupFailed?(err)
            })
    }

    /// Pushes EPG listings for the active live channel (called from the Live TV owner).
    func updateLiveProgramSurface(_ surface: HayReelLiveTVPresentation.ProgramSurface?) {
        guard let surface else {
            liveProgramSurface = nil
            publishNowPlaying(for: session)
            return
        }
        guard let channel = currentLiveChannel, surface.matches(channel) else { return }
        liveProgramSurface = surface
        publishNowPlaying(for: session)
    }

    /// Artwork remembered for the splash. Keyed by the prepared item, so a start without
    /// preparation (downloads, direct URLs) never shows a previous title's art.
    struct SplashArtwork {
        let itemID: String
        let item: MediaItem
        let loader: HayReelArtworkLoader
    }

    func splashArtwork(for item: MediaItem?) -> SplashArtwork? {
        preparedArtwork?.itemID == item?.id ? preparedArtwork : nil
    }

    func beginSourcePreparation(for item: MediaItem) {
        preparingItem = item
    }

    /// Exposes source resolution through the app-wide cinematic overlay. The overlay is removed
    /// on a failed/cancelled lookup; on success it stays until `start` transfers to the player.
    func prepareSource(for item: MediaItem, artwork: MediaItem? = nil,
                       loader: HayReelArtworkLoader,
                       resolveArtwork: (@MainActor () async -> MediaItem)? = nil,
                       resolve: @MainActor () async throws -> PlaybackSource) async throws -> PlaybackSource {
        let startedAt = DispatchTime.now().uptimeNanoseconds
        beginSourcePreparation(for: item)
        preparedArtwork = SplashArtwork(itemID: item.id, item: artwork ?? item, loader: loader)
        // Resolved here, beside playback, so both splash views see the same late URLs.
        if artwork == nil, let resolveArtwork {
            Task {
                let resolved = await resolveArtwork()
                guard preparedArtwork?.itemID == item.id else { return }
                preparedArtwork = SplashArtwork(itemID: item.id, item: resolved, loader: loader)
            }
        }
        PlaybackStartupTrace.begin(itemKind: item.kind.rawValue)
        do {
            var source = try await PlaybackRouteReport.shared.resolveSource(kind: item.kind, resolve)
            source.startupTiming = PlaybackStartupTiming(startedAt: startedAt)
            return source
        } catch {
            if !(error is CancellationError), !Task.isCancelled {
                PlaybackStartupTrace.event("source_resolution_failed")
            }
            cancelSourcePreparation(itemID: item.id)
            throw error
        }
    }

    func cancelSourcePreparation(itemID: String) {
        guard preparingItem?.id == itemID else { return }
        preparingItem = nil
    }

    private func startSession(source: PlaybackSource, itemID: String, title: String,
                              item: MediaItem?, presentation: PlaybackPresentation,
                              onStartupFailed: (@MainActor (String) -> Void)? = nil) {
        ArtworkDecoding.setPlaybackActive(true)
        if isCurrent(itemID: itemID) {
            if presentation == .inline { state.restoreInlineIfMinimized() } else { expand() }
            return
        }
        pictureInPictureManager.reset()
        pictureInPictureMessage = nil
        let oldPresentation = self.presentation
        var began = false
        withPresentationTransaction(from: oldPresentation, to: presentation) {
            began = state.begin(mediaID: itemID, presentation: presentation)
        }
        guard began else { return }
        startTask?.cancel()
        session?.onRemoteStateChange = nil
        session?.stop()
        let next = PlaybackViewModel(source: source, mediaItem: item, reportQueue: playbackReportQueue)
        session = next
        next.onRemoteStateChange = { [weak self, weak next] in self?.publishNowPlaying(for: next) }
        next.onStartupFailed = { [weak self, weak next] err in
            guard let self, let next, self.session === next, !next.hasPlayed else { return }
            onStartupFailed?(err)
        }
        mediaCommandRouter.attach(next)
        self.title = title
        self.currentItem = item
        let token = state.generation
        startTask = Task { [weak self] in
            await next.start()
            guard let self, self.state.accepts(generation: token), self.session === next else {
                next.stop()
                return
            }
            if case .failed(let err) = next.diagnostics.state, !next.hasPlayed {
                onStartupFailed?(err)
            }
        }
    }

    func mountsVideo(_ mount: VideoSurfaceMount) -> Bool {
        VideoSurfacePolicy.mounts(mount, presentation: presentation)
    }

    var isLive: Bool { currentLiveChannel != nil }

    func previousLiveChannel() { switchLiveChannel(offset: -1) }
    func nextLiveChannel() { switchLiveChannel(offset: 1) }

    private func switchLiveChannel(offset: Int) {
        guard let currentLiveChannel,
              let index = liveChannels.firstIndex(where: { $0.id == currentLiveChannel.id }),
              !liveChannels.isEmpty else { return }
        let nextIndex = (index + offset + liveChannels.count) % liveChannels.count
        startLive(channel: liveChannels[nextIndex], channels: liveChannels,
                  inline: presentation == .inline)
    }

    func returnToLiveGuide() { changePresentation { $0.returnInline() } }

    func minimize() { changePresentation { $0.minimize() } }
    func expand() {
        if state.presentation == .pictureInPicture {
            pictureInPictureManager.stopForInlineRestoration()
        }
        changePresentation { $0.expand() }
    }

    func refreshPictureInPicture() {
        guard let aether = session?.engine as? AetherPlaybackEngine else {
            pictureInPictureManager.reset()
            return
        }
        let hasVideoSource = aether.player.nativePlayerLayer != nil || aether.player.softwarePiPSource != nil
        pictureInPictureManager.configure(
            engine: aether.player,
            automaticFromFullscreen: AutomaticPiPEligibility.shouldArm(
                presentation: presentation, hasSession: session != nil,
                hasVideoSource: hasVideoSource))
    }

    func prepareForAutomaticPictureInPicture() {
        guard presentation == .fullscreen else { return }
        // Refresh while the scene is resigning active; never call startPictureInPicture
        // from a background callback. AVKit owns the user-initiated Home transition.
        refreshPictureInPicture()
    }

    func checkpointProgress() { session?.checkpointProgress() }

    private func publishNowPlaying(for candidate: PlaybackViewModel?) {
        guard let candidate, candidate === session, let title else { return }
        let programTitle = liveProgramSurface.flatMap { surface in
            guard let channel = currentLiveChannel, surface.matches(channel) else { return nil as String? }
            return surface.programs.first { $0.isCurrent(at: .now) }?.title
        }
        let displayTitle = isLive
            ? HayReelLiveTVPresentation.nowPlayingTitle(channelName: title, programTitle: programTitle)
            : title
        systemMediaControls.publish(candidate.nowPlayingSnapshot(title: displayTitle, isLive: isLive))
    }

    func startPictureInPicture() {
        pictureInPictureMessage = nil
        refreshPictureInPicture()
        pictureInPictureManager.start()
    }

    func fullscreenDidAppear() {
        pictureInPictureManager.fullscreenDidAppear()
    }

    func close() {
        ArtworkDecoding.setPlaybackActive(false)
        preparingItem = nil
        preparedArtwork = nil
        pictureInPictureManager.reset()
        pictureInPictureMessage = nil
        changePresentation { $0.close() }
        startTask?.cancel()
        startTask = nil
        session?.onRemoteStateChange = nil
        mediaCommandRouter.detach(session)
        systemMediaControls.clear()
        session?.stop()
        session = nil
        title = nil
        currentItem = nil
        currentLiveChannel = nil
        liveChannels = []
        liveProgramSurface = nil
    }
}
