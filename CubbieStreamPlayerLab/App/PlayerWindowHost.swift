import SwiftUI
import UIKit

/// Hosts fullscreen playback in its own window above the app. A `fullScreenCover` on the root had
/// to tear down any open sheet first (exposing Home), and the app rotated before a player was up.
/// The window fades in, then rotates; on exit it rotates back, then fades out.
struct PlayerWindowHost<Content: View>: UIViewRepresentable {
    /// Closures, so the coordinator can observe what they read instead of relying on root updates.
    let isPresented: @MainActor () -> Bool
    let content: @MainActor () -> Content?
    /// True once the window is opaque, false as soon as it starts leaving.
    let onCoveredChange: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PlayerWindowAnchor {
        let view = PlayerWindowAnchor()
        view.isUserInteractionEnabled = false
        view.onWindow = { [weak coordinator = context.coordinator] in coordinator?.scheduleSync() }
        context.coordinator.anchor = view
        return view
    }

    func updateUIView(_ view: PlayerWindowAnchor, context: Context) {
        let coordinator = context.coordinator
        coordinator.isPresented = isPresented
        coordinator.content = content
        coordinator.onCoveredChange = onCoveredChange
        coordinator.observe()
        coordinator.scheduleSync()
    }

    static func dismantleUIView(_ view: PlayerWindowAnchor, coordinator: Coordinator) {
        coordinator.tearDown()
    }

    @MainActor
    final class Coordinator {
        weak var anchor: PlayerWindowAnchor?
        var isPresented: @MainActor () -> Bool = { false }
        var content: @MainActor () -> Content? = { nil }
        var onCoveredChange: (Bool) -> Void = { _ in }

        private var isObserving = false
        private var isShown = false
        /// Bumped by every show and hide so a superseded completion does nothing.
        private var generation = 0
        private var window: UIWindow?
        private var controller: PlayerHostingController<PlayerWindowRoot<Content>>?
        private weak var previousKeyWindow: UIWindow?

        /// Deferred so state changes and fades run outside SwiftUI's view update, whose
        /// transaction has animations disabled for fullscreen changes.
        func scheduleSync() {
            Task { self.sync() }
        }

        /// A full-screen cover takes the root out of its window, where SwiftUI may not update it.
        func observe() {
            guard !isObserving else { return }
            isObserving = true
            withObservationTracking {
                _ = isPresented()
                _ = content()
            } onChange: { [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    self.isObserving = false
                    self.observe()
                    self.sync()
                }
            }
        }

        private func sync() {
            if !isPresented() {
                if isShown { hide() }
            } else if isShown {
                controller?.rootView = PlayerWindowRoot(content: content())
            } else {
                show()
            }
        }

        private func show() {
            // Not in a window yet: `didMoveToWindow` syncs again.
            guard let scene = anchor?.scene else { return }
            isShown = true
            generation += 1
            let current = generation
            if let controller {
                controller.onRotated = nil
                controller.rootView = PlayerWindowRoot(content: content())
            } else {
                makeWindow(in: scene)
            }
            fade(to: 1) { [weak self] in
                guard let self, current == self.generation else { return }
                self.onCoveredChange(true)
                OrientationController.shared.apply(
                    PlayerOrientationPolicy.request(from: .inactive, to: .fullscreen))
            }
        }

        private func makeWindow(in scene: UIWindowScene) {
            previousKeyWindow = scene.keyWindow
            previousKeyWindow?.endEditing(true)
            let controller = PlayerHostingController(rootView: PlayerWindowRoot(content: content()))
            controller.view.backgroundColor = .black
            controller.view.accessibilityViewIsModal = true
            let window = UIWindow(windowScene: scene)
            window.windowLevel = .normal + 1
            window.overrideUserInterfaceStyle = .dark
            window.rootViewController = controller
            window.alpha = 0
            window.makeKeyAndVisible()
            self.controller = controller
            self.window = window
        }

        private func hide() {
            isShown = false
            generation += 1
            let current = generation
            // Unmounts the player now, freeing the single video surface for mini or inline.
            controller?.rootView = PlayerWindowRoot(content: nil)
            onCoveredChange(false)
            OrientationController.shared.apply(
                PlayerOrientationPolicy.request(from: .fullscreen, to: .inactive))
            guard window?.windowScene?.interfaceOrientation.isPortrait == false else {
                fadeOut(current)
                return
            }
            controller?.onRotated = { [weak self] in self?.fadeOut(current) }
            // iOS may decline the rotation, and then no transition arrives.
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(900))
                self?.fadeOut(current)
            }
        }

        private func fadeOut(_ expected: Int) {
            guard expected == generation else { return }
            generation += 1
            let current = generation
            fade(to: 0) { [weak self] in
                guard let self, current == self.generation else { return }
                self.removeWindow()
            }
        }

        private func fade(to alpha: CGFloat, completion: @escaping @MainActor () -> Void) {
            guard let window else { return }
            guard !UIAccessibility.isReduceMotionEnabled else {
                window.alpha = alpha
                completion()
                return
            }
            UIView.animate(withDuration: 0.2, delay: 0, options: .beginFromCurrentState) {
                window.alpha = alpha
            } completion: { _ in
                completion()
            }
        }

        private func removeWindow() {
            window?.isHidden = true
            previousKeyWindow?.makeKey()
            controller = nil
            window = nil
        }

        func tearDown() {
            isPresented = { false }
            content = { nil }
            isShown = false
            guard window != nil else { return }
            generation += 1
            controller?.rootView = PlayerWindowRoot(content: nil)
            removeWindow()
            OrientationController.shared.apply(
                PlayerOrientationPolicy.request(from: .fullscreen, to: .inactive))
        }
    }
}

final class PlayerWindowAnchor: UIView {
    var onWindow: (() -> Void)?
    /// Remembered because a full-screen cover takes the presenting view out of its window.
    private(set) weak var scene: UIWindowScene?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard let window else { return }
        scene = window.windowScene
        onWindow?()
    }
}

struct PlayerWindowRoot<Content: View>: View {
    let content: Content?

    var body: some View {
        // Oversized so the corners swept during rotation never show the app underneath.
        let side = max(UIScreen.main.bounds.width, UIScreen.main.bounds.height) * 3
        ZStack { content }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { Color.black.frame(width: side, height: side) }
    }
}

private final class PlayerHostingController<Root: View>: UIHostingController<Root> {
    var onRotated: (() -> Void)?

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in self?.onRotated?() }
    }
}
