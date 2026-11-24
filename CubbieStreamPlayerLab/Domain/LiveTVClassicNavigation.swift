import Foundation

// Classic destinations and SF Symbols from Kyro-original KyroLiveTVDestination.swift
// (jmargocubs/Kyro @ ae62d49f). Experimental styles are intentionally not ported.
enum LiveTVMode: String, CaseIterable, Identifiable {
    case home = "Home", guide = "Guide", favorites = "Favorites", channels = "Channels", search = "Search"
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

enum LiveTVGuideMode: String, CaseIterable, Identifiable {
    case list = "List", grid = "Grid"
    static let initial: Self = .list
    var id: Self { self }
}

struct LiveTVGuideRowAnchor {
    static let listHeight: CGFloat = 100

    static func index(at offset: CGFloat, rowHeight: CGFloat, count: Int) -> Int {
        guard count > 0, offset.isFinite, rowHeight.isFinite, rowHeight > 0 else { return 0 }
        return Int(min(CGFloat(count - 1), max(0, (offset / rowHeight).rounded(.down))))
    }
}

struct LiveTVProgramMatch: Identifiable, Sendable {
    let channel: IPTVChannel
    let program: EPGProgram
    var id: String { channel.id }
}
