import Foundation

/// What `ArtworkView` paints. A recreated Lazy-stack cell has no image state,
/// so a decoded-cache miss takes the placeholder branch on that first frame.
enum ArtworkPaint {
    enum Branch: String, Equatable {
        case image
        case placeholder
        case fallback
    }

    static func branch(cacheHit: Bool, stateHit: Bool, requestsEmpty: Bool, failed: Bool) -> Branch {
        if cacheHit || stateHit { return .image }
        if requestsEmpty || failed { return .fallback }
        return .placeholder
    }
}

/// Identifies a rendered image separately from the currently available URLs.
/// During metadata hydration an item can temporarily have no candidates;
/// that is not evidence that an already loaded image is obsolete.
struct ArtworkPresentationIdentity: Equatable {
    let media: String?
    let candidates: [ArtworkRequestKey]

    func retains(_ loaded: ArtworkRequestKey, for previousMedia: String?) -> Bool {
        guard media == previousMedia else { return false }
        return candidates.contains(loaded) || (media != nil && candidates.allSatisfy { $0.scope == loaded.scope })
    }
}

/// When newly arrived artwork fades in. Artwork already in the decoded cache
/// paints at once, and Reduce Motion turns the fade off.
enum ArtworkReveal {
    static let duration: Double = 0.25

    static func fades(isNewDownload: Bool, reduceMotion: Bool) -> Bool {
        isNewDownload && !reduceMotion
    }
}

/// Process-local record of decoded-cache inserts and removals. It stores no
/// images, so it cannot keep a bitmap alive after `NSCache` drops it.
struct ArtworkRetentionKey: Hashable {
    let scopeToken: String
    let asset: String
    let width: Int
}

struct ArtworkRetentionTrace {
    struct Eviction: Equatable {
        let asset: String
        let kind: String
        let width: Int
        let cost: Int
    }

    private enum Status {
        case resident
        case evicted
        case cleared
        case memoryWarning
        case silentDrop
    }

    private struct Entry {
        var status: Status
        var cost: Int
        var kind: String
        var token: String?
    }

    private var entries: [ArtworkRetentionKey: Entry] = [:]
    private var tokens: [String: ArtworkRetentionKey] = [:]
    private(set) var residentCount = 0
    private(set) var residentCost = 0
    private(set) var evictionCount = 0
    private(set) var silentDropCount = 0
    private(set) var clearCount = 0
    private(set) var memoryWarningCount = 0
    var suppressEviction = false

    mutating func willStore(token: String, key: ArtworkRetentionKey, kind: String, cost: Int) {
        if let previous = entries[key], previous.status == .resident {
            residentCost -= previous.cost
            residentCount -= 1
            if let old = previous.token { tokens[old] = nil }
        }
        entries[key] = Entry(status: .resident, cost: cost, kind: kind, token: token)
        tokens[token] = key
        residentCost += max(0, cost)
        residentCount += 1
    }

    /// Nil when the token is unknown or eviction logging is suppressed for an
    /// explicit `removeAllObjects` (those misses are reported as `cleared`).
    mutating func didEvict(token: String) -> Eviction? {
        guard let key = tokens.removeValue(forKey: token),
              var entry = entries[key], entry.token == token else { return nil }
        if entry.status == .resident {
            residentCost -= entry.cost
            residentCount -= 1
        }
        entry.token = nil
        if suppressEviction {
            entry.status = .cleared
            entries[key] = entry
            return nil
        }
        entry.status = .evicted
        entries[key] = entry
        evictionCount += 1
        return Eviction(asset: key.asset, kind: entry.kind, width: key.width, cost: entry.cost)
    }

    mutating func beginClear() { suppressEviction = true }

    /// Every resident becomes a memory-warning miss. Backgrounding does not call this.
    mutating func markAllMemoryWarning() {
        guard residentCount > 0 || !tokens.isEmpty else {
            memoryWarningCount += 1
            return
        }
        for key in entries.keys {
            entries[key]?.status = .memoryWarning
            entries[key]?.token = nil
        }
        tokens.removeAll()
        residentCount = 0
        residentCost = 0
        memoryWarningCount += 1
    }

    mutating func endClear() {
        for key in entries.keys {
            entries[key]?.status = .cleared
            entries[key]?.token = nil
        }
        tokens.removeAll()
        residentCount = 0
        residentCost = 0
        clearCount += 1
        suppressEviction = false
    }

    mutating func missReason(for key: ArtworkRetentionKey) -> String {
        guard let entry = entries[key] else { return "never-stored" }
        switch entry.status {
        case .resident:
            // The decoded store no longer drops an image without an eviction,
            // a scope clear, or a memory warning. A late paint log must not
            // forget an entry that is still resident.
            return "resident cost=\(entry.cost)"
        case .evicted:
            return "evicted cost=\(entry.cost)"
        case .cleared:
            return "cleared cost=\(entry.cost)"
        case .memoryWarning:
            return "memory-warning cost=\(entry.cost)"
        case .silentDrop:
            return "silent-drop cost=\(entry.cost)"
        }
    }
}

/// Last request signature painted for one media id and surface.
struct ArtworkKeyHistory {
    private var last: [String: String] = [:]

    mutating func note(id: String, signature: String) -> String? {
        defer { last[id] = signature }
        guard let previous = last[id], previous != signature else { return nil }
        return previous
    }
}
