// host-test-extra: CubbieStreamPlayerLab/App/TabDockScrollRange.swift
import Foundation

@main
struct TabDockScrollRangeTests {
    static func main() {
        func range(_ travel: CGFloat) -> TabDockScrollRange {
            .init(content: 600 + travel, viewport: 640, insets: 40)
        }

        precondition(TabDockScrollRange(content: 1000, viewport: 0, insets: 0) == .short)
        precondition(range(-40) == .short)
        precondition(range(47) == .short)
        precondition(!range(47).permitsMinimizing(previous: true))
        precondition(!range(48).permitsMinimizing(previous: false))
        precondition(range(48).permitsMinimizing(previous: true))
        precondition(range(127) == .settling)
        precondition(range(128).permitsMinimizing(previous: false))
        // Reclaiming one row of clearance must not immediately expand the bar.
        precondition(range(128 - 56).permitsMinimizing(previous: true))
        print("Tab dock scroll range tests passed")
    }
}
