import Foundation

/// Pure neighbor selection for Lazy stack artwork warming.
enum ArtworkPrefetchPlanning {
    static let defaultAhead = 3
    static let defaultBehind = 1

    /// Indices to prefetch around a visible card. Excludes the visible index.
    static func neighborIndices(count: Int, around index: Int,
                                ahead: Int = defaultAhead,
                                behind: Int = defaultBehind) -> [Int] {
        guard count > 0, index >= 0, index < count else { return [] }
        var result: [Int] = []
        if behind > 0 {
            let start = max(0, index - behind)
            if start < index { result.append(contentsOf: start..<index) }
        }
        if ahead > 0 {
            let end = min(count - 1, index + ahead)
            if index < end { result.append(contentsOf: (index + 1)...end) }
        }
        return result
    }
}
