import AetherEngine
import AVKit
import CoreMedia
import QuartzCore

@MainActor
final class PictureInPictureManager: NSObject, @preconcurrency AVPictureInPictureControllerDelegate,
                                     @preconcurrency AVPictureInPictureSampleBufferPlaybackDelegate {
    var onAvailabilityChanged: ((Bool) -> Void)?
    var onStarted: (() -> Void)?
    var onStopped: (() -> Void)?
    var onRestore: (() -> Void)?
    var onError: ((String) -> Void)?

    private weak var engine: AetherEngine?
    private weak var configuredLayer: CALayer?
    private var softwareSource: SoftwarePiPSource?
    private var controller: AVPictureInPictureController?
    private var possibilityObservation: NSKeyValueObservation?
    private var restoringInterface = false
    private var restoreCompletion: ((Bool) -> Void)?

    func configure(engine: AetherEngine, automaticFromFullscreen: Bool) {
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            onAvailabilityChanged?(false)
            return
        }
        let nativeLayer = engine.nativePlayerLayer
        let software = engine.softwarePiPSource
        let layer: CALayer? = nativeLayer ?? software?.layer
        guard let layer else {
            onAvailabilityChanged?(false)
            return
        }
        if self.engine === engine, configuredLayer === layer, let controller {
            controller.canStartPictureInPictureAutomaticallyFromInline = automaticFromFullscreen
            return
        }

        reset()
        self.engine = engine
        configuredLayer = layer
        softwareSource = software
        let source: AVPictureInPictureController.ContentSource
        if let nativeLayer {
            source = .init(playerLayer: nativeLayer)
        } else if let software {
            source = .init(sampleBufferDisplayLayer: software.layer, playbackDelegate: self)
        } else {
            return
        }
        let controller = AVPictureInPictureController(contentSource: source)
        controller.delegate = self
        controller.canStartPictureInPictureAutomaticallyFromInline = automaticFromFullscreen
        self.controller = controller
        possibilityObservation = controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] controller, _ in
            Task { @MainActor [weak self] in
                self?.onAvailabilityChanged?(controller.isPictureInPicturePossible)
            }
        }
    }

    func start() {
        guard let controller, controller.isPictureInPicturePossible else {
            onError?("Picture in Picture is not ready for this video yet.")
            return
        }
        controller.startPictureInPicture()
    }

    func stopForInlineRestoration() {
        guard controller?.isPictureInPictureActive == true else { return }
        restoringInterface = true
        controller?.stopPictureInPicture()
    }

    func fullscreenDidAppear() {
        guard let restoreCompletion else { return }
        self.restoreCompletion = nil
        restoreCompletion(true)
    }

    func reset() {
        restoreCompletion?(false)
        restoreCompletion = nil
        possibilityObservation = nil
        controller?.delegate = nil
        if controller?.isPictureInPictureActive == true { controller?.stopPictureInPicture() }
        engine?.pictureInPictureActive = false
        controller = nil
        softwareSource = nil
        configuredLayer = nil
        engine = nil
        restoringInterface = false
        onAvailabilityChanged?(false)
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        engine?.pictureInPictureActive = true
        onStarted?()
    }

    func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        engine?.pictureInPictureActive = true
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    failedToStartPictureInPictureWithError error: Error) {
        engine?.pictureInPictureActive = false
        onError?("Picture in Picture could not start (code \((error as NSError).code)).")
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        restoringInterface = true
        restoreCompletion = completionHandler
        onRestore?()
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        engine?.pictureInPictureActive = false
        if restoringInterface {
            restoringInterface = false
        } else {
            onStopped?()
        }
    }

    // The software source provides timestamps and transport operations on AetherEngine's own axis.
    func pictureInPictureControllerTimeRangeForPlayback(_ pictureInPictureController: AVPictureInPictureController) -> CMTimeRange {
        softwareSource?.timeRange() ?? CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }

    func pictureInPictureControllerIsPlaybackPaused(_ pictureInPictureController: AVPictureInPictureController) -> Bool {
        softwareSource?.isPaused ?? true
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, setPlaying playing: Bool) {
        softwareSource?.setPlaying(playing)
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    skipByInterval skipInterval: CMTime, completion completionHandler: @escaping () -> Void) {
        guard let engine, skipInterval.seconds.isFinite else { completionHandler(); return }
        let target = PlayerGestureMath.seekTarget(
            from: engine.currentTime, by: skipInterval.seconds, duration: engine.duration)
        Task {
            await engine.seek(to: target)
            completionHandler()
        }
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}

    func pictureInPictureControllerShouldProhibitBackgroundAudioPlayback(_ pictureInPictureController: AVPictureInPictureController) -> Bool {
        false
    }
}
