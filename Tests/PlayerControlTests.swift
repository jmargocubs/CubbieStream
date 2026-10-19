import Foundation

@main
struct PlayerControlTests {
    @MainActor static func main() async {
        // Drive expiry explicitly so these checks never depend on wall-clock timing.
        let controls = PlayerControlState(delay: .seconds(3600))
        controls.activity()
        let initial = controls.timerGeneration
        controls.activity()
        controls.expireTimer(generation: initial)
        precondition(controls.isVisible, "A cancelled timer must not hide controls")
        controls.expireTimer(generation: controls.timerGeneration)
        precondition(!controls.isVisible, "Active timer hides controls")
        controls.toggle()
        precondition(controls.isVisible, "Single tap shows controls")
        controls.toggle()
        precondition(!controls.isVisible, "Single tap hides controls")

        controls.setPaused(true)
        let pausedGeneration = controls.timerGeneration
        controls.expireTimer(generation: pausedGeneration)
        precondition(controls.isVisible, "Paused controls remain visible")
        controls.setPaused(false)
        controls.setScrubbing(true)
        controls.expireTimer(generation: controls.timerGeneration)
        precondition(controls.isVisible, "Scrubbing keeps controls visible")
        controls.setScrubbing(false)
        controls.setVerticalDragging(true)
        controls.expireTimer(generation: controls.timerGeneration)
        precondition(controls.isVisible, "Volume drag keeps controls visible")
        controls.setVerticalDragging(false)

        // Mission 13: Settings open keeps controls visible and pauses auto-hide
        controls.setSettingsOpen(true)
        precondition(controls.isSettingsOpen, "Settings state is marked open")
        precondition(controls.isVisible, "Controls are visible when settings open")
        controls.expireTimer(generation: controls.timerGeneration)
        precondition(controls.isVisible, "Controls remain visible while settings are open")
        controls.toggle()
        precondition(!controls.isSettingsOpen, "Toggle dismisses settings first")
        controls.setSettingsOpen(true)
        controls.setSettingsOpen(false)
        precondition(!controls.isSettingsOpen, "Settings closed successfully")

        controls.cancelTimer()
        let cancelled = controls.timerGeneration
        controls.expireTimer(generation: cancelled - 1)
        precondition(controls.isVisible, "Dismissal cancels timer")

        precondition(PlayerGestureMath.seekTarget(from: 5, by: -10, duration: 100) == 0)
        precondition(PlayerGestureMath.seekTarget(from: 95, by: 10, duration: 100) == 100)
        let repeated = PlayerGestureMath.seekTarget(from: PlayerGestureMath.seekTarget(from: 25, by: 10, duration: 100), by: 10, duration: 100)
        precondition(repeated == 45, "Repeated seek targets accumulate")
        precondition(PlayerGestureMath.volume(from: 0.5, translation: -1000, height: 300) == 1)
        precondition(PlayerGestureMath.volume(from: 0.5, translation: 1000, height: 300) == 0)
        precondition(PlayerGestureMath.volume(from: 0.5, translation: -97.5, height: 300) == 1)
        precondition(PlayerGestureMath.acceptsVolumeDrag(startX: 300, width: 500, height: 250, horizontal: 3, vertical: 20))
        precondition(!PlayerGestureMath.acceptsVolumeDrag(startX: 100, width: 500, height: 250, horizontal: 3, vertical: 20))
        precondition(!PlayerGestureMath.acceptsVolumeDrag(startX: 300, width: 250, height: 500, horizontal: 3, vertical: 20))
        precondition(!PlayerGestureMath.acceptsVolumeDrag(startX: 300, width: 500, height: 250, horizontal: 20, vertical: 12))
        precondition(PlayerGestureMath.acceptsBrightnessDrag(startX: 100, width: 500, height: 250, horizontal: 3, vertical: 20))
        precondition(!PlayerGestureMath.acceptsBrightnessDrag(startX: 300, width: 500, height: 250, horizontal: 3, vertical: 20))
        precondition(PlayerGestureMath.brightness(from: 0.5, translation: 1000, height: 300) == 0)
        precondition(PlayerGestureMath.brightness(from: 0.5, translation: -1000, height: 300) == 1)
        var brightness = BrightnessSession()
        brightness.begin(current: 0.42)
        brightness.begin(current: 0.6)
        precondition(brightness.end() == 0.42)
        precondition(brightness.end() == nil)

        // Mission 14: The hidden system-volume surface must be live in the idle state too,
        // not only while the controls are visible, and must never mount when locked.
        precondition(SystemVolumeSwipePolicy.isAvailable(isLandscape: true, isLocked: false),
                     "Volume swipe surface is live in landscape regardless of control visibility")
        precondition(!SystemVolumeSwipePolicy.isAvailable(isLandscape: false, isLocked: false),
                     "Volume swipe surface is portrait-independent and stays off in portrait")
        precondition(!SystemVolumeSwipePolicy.isAvailable(isLandscape: true, isLocked: true),
                     "A locked player has no volume swipe surface")
        precondition(SystemVolumeSwipePolicy.surfaceLength(screenHeight: 390) == 366)
        precondition(SystemVolumeSwipePolicy.surfaceLength(screenHeight: 100) == 160,
                     "Short landscape windows keep a usable minimum length")
        precondition(SystemVolumeSwipePolicy.surfaceLength(screenHeight: .nan) == 160)
        precondition(SystemVolumeSwipePolicy.surfaceLength(screenHeight: 0) == 160)

        // Mission 13: Timeline formatting tests
        precondition(PlayerTimeFormatter.formatElapsed(0) == "0:00")
        precondition(PlayerTimeFormatter.formatElapsed(65) == "1:05")
        precondition(PlayerTimeFormatter.formatElapsed(3665) == "1:01:05")
        precondition(PlayerTimeFormatter.formatRemaining(current: 65, duration: 3665) == "-1:00:00")
        precondition(PlayerTimeFormatter.formatRemaining(current: 0, duration: 100) == "-1:40")
        precondition(PlayerTimeFormatter.formatRemaining(current: 100, duration: 100) == "-0:00")

        print("Player control tests passed")
    }
}
