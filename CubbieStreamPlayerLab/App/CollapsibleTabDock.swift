import SwiftUI
import UIKit

/// The native tab bar owns the collapse animation, the selected-tab expansion
/// control, and the safe area in both placements. Keep the TabView mounted.
private struct CollapsibleTabDock<Accessory: View>: ViewModifier {
    let isPresented: Bool
    let canMinimize: Bool
    let accessory: () -> Accessory
    @Environment(\.horizontalSizeClass) private var sizeClass

    func body(content: Content) -> some View {
        if #available(iOS 26.1, *), TabDockAvailability.isSupported(sizeClass) {
            content
                .tabBarMinimizeBehavior(isPresented && canMinimize ? .onScrollDown : .never)
                .tabViewBottomAccessory(isEnabled: isPresented) { accessory() }
        } else {
            content
        }
    }
}

enum TabDockAvailability {
    static func isSupported(_ sizeClass: UserInterfaceSizeClass?) -> Bool {
        if #available(iOS 26.1, *), sizeClass == .compact { return true }
        return false
    }
}

extension View {
    func collapsibleTabDock<Accessory: View>(
        isPresented: Bool, canMinimize: Bool, @ViewBuilder accessory: @escaping () -> Accessory
    ) -> some View {
        modifier(CollapsibleTabDock(isPresented: isPresented, canMinimize: canMinimize,
                                    accessory: accessory))
    }

    /// Attach directly to the vertical page scroll view, never to its shelf
    /// scroll views. Only threshold crossings are published to the tab host.
    func reportsTabDockScrollRange(_ report: ((TabDockScrollRange) -> Void)?) -> some View {
        onScrollGeometryChange(for: TabDockScrollRange.self) { geometry in
            .init(content: geometry.contentSize.height, viewport: geometry.containerSize.height,
                  insets: geometry.contentInsets.top + geometry.contentInsets.bottom)
        } action: { _, range in
            report?(range)
        }
    }

    /// Place in the vertical page's persistent content container (not a lazy row).
    func tabDockScrollContent(enabled: Bool) -> some View {
        background {
            if enabled { TabDockScrollClaim() }
        }
    }
}

/// Explicitly register each mode's vertical scroll view with UIKit. Otherwise the
/// tab bar may follow a nested horizontal shelf or keep observing an old mode.
private struct TabDockScrollClaim: UIViewRepresentable {
    func makeUIView(context: Context) -> Marker {
        let marker = Marker()
        marker.isUserInteractionEnabled = false
        marker.accessibilityElementsHidden = true
        return marker
    }

    func updateUIView(_ view: Marker, context: Context) {}

    final class Marker: UIView {
        private weak var owner: UIViewController?
        private weak var claimed: UIScrollView?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil {
                releaseClaim()
            } else {
                // The controller chain may not be installed until SwiftUI
                // finishes mounting this page.
                DispatchQueue.main.async { [weak self] in self?.claim() }
            }
        }

        private func claim() {
            guard window != nil else { return }
            var ancestor = superview
            while let view = ancestor, !(view is UIScrollView) {
                ancestor = view.superview
            }
            guard let scroll = ancestor as? UIScrollView else { return }
            var responder: UIResponder? = scroll
            while let current = responder {
                if let controller = current as? UIViewController, controller.parent is UITabBarController {
                    controller.setContentScrollView(scroll, for: .bottom)
                    owner = controller
                    claimed = scroll
                    return
                }
                responder = current.next
            }
        }

        private func releaseClaim() {
            if let owner, let claimed, owner.contentScrollView(for: .bottom) === claimed {
                owner.setContentScrollView(nil, for: .bottom)
            }
            owner = nil
            claimed = nil
        }
    }
}
