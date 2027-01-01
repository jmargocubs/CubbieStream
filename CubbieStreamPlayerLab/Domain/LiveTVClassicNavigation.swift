import CoreGraphics
import Foundation

/// Classic Live TV destinations. The raw value is the label shown in the dock.
enum LiveTVMode: String, CaseIterable, Identifiable {
    case home = "Home"
    case guide = "Guide"
    case favorites = "Favorites"
    case channels = "Channels"
    case search = "Search"

    var id: Self { self }

    func icon(selected: Bool) -> String {
        switch self {
        case .home: selected ? "house.fill" : "house"
        case .guide: "calendar"
        case .favorites: selected ? "star.fill" : "star"
        case .channels: selected ? "square.grid.2x2.fill" : "square.grid.2x2"
        case .search: "magnifyingglass"
        }
    }
}

/// List or grid presentation of the guide. Choosing one does not change the tuned channel.
enum LiveTVGuideMode: String, CaseIterable, Identifiable {
    case list = "List"
    case grid = "Grid"

    static let initial: Self = .list
    var id: Self { self }
}

/// Maps a vertical scroll offset to a guide row, for restoring the other presentation.
struct LiveTVGuideRowAnchor {
    static let listHeight: CGFloat = 100

    static func index(at offset: CGFloat, rowHeight: CGFloat, count: Int) -> Int {
        guard count > 0, offset.isFinite, rowHeight.isFinite, rowHeight > 0 else { return 0 }
        let raw = (offset / rowHeight).rounded(.down)
        return Int(min(CGFloat(count - 1), max(0, raw)))
    }
}

/// A channel paired with one guide programme. Identity follows the channel, not the programme.
struct LiveTVProgramMatch: Identifiable, Sendable {
    let channel: IPTVChannel
    let program: EPGProgram
    var id: String { channel.id }
}

/// Details and Guide under the pinned player. Changing tabs only changes what is shown.
enum HayReelLiveTVWatchTab: String, CaseIterable, Identifiable {
    case details, guide

    var id: Self { self }
    var title: String { rawValue.capitalized }
}

/// Chooses the channel list that up/down should walk while a stream is playing.
enum LiveTVPlaybackContext {
    /// Prefer the route the viewer came from. The provider list is read only when that route
    /// does not contain the playing channel. A refresh that drops it still returns `[selected]`.
    static func channels(for selected: IPTVChannel, route: [IPTVChannel],
                         providerChannels: @autoclosure () -> [IPTVChannel]) -> [IPTVChannel] {
        if route.contains(where: { $0.id == selected.id && $0.providerID == selected.providerID }) {
            return route
        }
        let available = providerChannels()
        if available.contains(where: { $0.id == selected.id && $0.providerID == selected.providerID }) {
            return available
        }
        return [selected]
    }
}
