import Foundation

enum TabDockScrollRange: Equatable {
    case short, settling, scrollable

    init(content: CGFloat, viewport: CGFloat, insets: CGFloat) {
        let travel = content + insets - viewport
        // Keep a dead band wider than the change in bottom clearance so
        // resizing the accessory cannot immediately reverse its own state.
        if viewport <= 0 || travel < 48 { self = .short }
        else if travel >= 128 { self = .scrollable }
        else { self = .settling }
    }

    func permitsMinimizing(previous: Bool) -> Bool {
        switch self {
        case .short: false
        case .settling: previous
        case .scrollable: true
        }
    }
}
