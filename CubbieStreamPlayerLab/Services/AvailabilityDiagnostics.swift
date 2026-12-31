import Foundation

/// One measured library-availability lookup. Values are limited to TMDB metadata and timings:
/// no credentials, tokens, server URLs, or account identifiers are stored.
struct AvailabilityDiagnosticCheck: Identifiable, Equatable, Sendable {
    enum Path: String, Sendable {
        case exact
        case search
        case catalog
        case cache
    }

    /// Whether the request is the presented title's own detail-page check or secondary metadata.
    /// The two are kept in separate histories so secondary lookups cannot push a slow detail
    /// lookup out.
    enum Origin: String, Sendable {
        case detail
        case background
    }

    enum Outcome: String, Sendable {
        case available
        case unavailable
        case ambiguous
        case failed
        case pending
    }

    /// How the exact-path capability gate was decided. It separates a known-unsupported filter
    /// (no check ran) from a control attempt that did not answer (checked, retries): the two
    /// would otherwise both disappear into "catalog fallback".
    enum Capability: String, Sendable {
        /// No check ran: the exact filter was already known unsupported for this session and kind.
        case unsupportedCached
        /// No control ran: an earlier control had already verified the filter this session.
        case supportedCached
        /// A live control query verified the filter.
        case controlVerified
        /// A live control query answered but did not honor the filter; the verdict is cached.
        case controlRejected
        /// A live control query did not answer; nothing was cached and the next lookup retries.
        case controlUnreachable

        var label: String {
            switch self {
            case .unsupportedCached: "Filter unsupported (cached)"
            case .supportedCached: "Filter supported (cached)"
            case .controlVerified: "Filter verified"
            case .controlRejected: "Filter rejected"
            case .controlUnreachable: "Filter unresolved"
            }
        }
    }

    /// The Stage 2 search stage's own verdict. A miss, a timeout, an error, a truncated page, and
    /// duplicate candidates all end in the same catalog fallback, so the stage records why it
    /// declined instead of leaving the reason to be inferred from the final path.
    enum SearchOutcome: String, Sendable {
        /// The page answered and confirmed exactly one item carrying the requested TMDB ID.
        case verifiedHit
        /// The page answered and no item carried the requested TMDB ID.
        case noMatchingTMDBID
        /// The page was full or disagreed with its own total count, so uniqueness is unproven.
        case truncated
        /// More than one candidate on the page carried the requested TMDB ID.
        case duplicateCandidates
        /// The search did not answer inside its own time budget.
        case timeout
        /// The request, its decoding, or the response shape made the page unusable.
        case requestError
        /// The stage did not run or did not complete for this check: the cache or the exact path
        /// answered first, the request was superseded, or there was no title to search.
        case skipped
    }

    let id: UUID
    let startedAt: Date
    let finishedAt: Date
    let milliseconds: Int
    let kind: String
    let title: String
    let origin: Origin
    let path: Path
    let outcome: Outcome
    let controlMilliseconds: Int?
    let controlVerified: Bool?
    var capability: Capability? = nil
    let catalogPages: Int?
    let catalogComplete: Bool?
    let catalogFromCache: Bool
    /// The search stage's verdict and measured cost. Both stay nil when the stage was never part
    /// of the pipeline at all.
    var searchOutcome: SearchOutcome? = nil
    var searchMilliseconds: Int? = nil
    /// Catalog read total and per-page durations, in catalog order. Empty when the index came
    /// from the cache or was never read.
    var catalogMilliseconds: Int? = nil
    var catalogPageMilliseconds: [Int] = []
    let note: String?

    var pathDescription: String {
        switch path {
        case .exact:
            return "Exact TMDB lookup"
        case .search:
            return "Title search → TMDB confirmed"
        case .cache:
            return "Cached answer"
        case .catalog:
            switch controlVerified {
            case true?: return "Control verified → catalog fallback"
            case false?: return "Control failed → catalog fallback"
            case nil: return "Catalog fallback"
            }
        }
    }

    var capabilityDescription: String? { capability?.label }

    var outcomeDescription: String {
        switch outcome {
        case .available: return "Available"
        case .unavailable: return "Not in library"
        case .ambiguous: return "Ambiguous"
        case .failed: return "Failed"
        case .pending: return "Pending"
        }
    }

    var originDescription: String {
        switch origin {
        case .detail: return "Detail page"
        case .background: return "Background prewarm"
        }
    }
}

/// The origin each caller must pass to `LibraryService.trendingAvailability`. Only the title the
/// detail page is presenting is a user-visible `.detail` check. Related titles, person credits,
/// prewarming, and autoplay candidates are secondary metadata: recording them as `.detail` would
/// let a burst of cache hits evict the real detail lookup from the bounded history.
enum AvailabilityCheckOrigin {
    /// `TrendingDetailView`'s check for the presented title.
    static let presentedTitle = AvailabilityDiagnosticCheck.Origin.detail
    /// `RelatedTitlesSection`'s re-check for a recommended title.
    static let relatedTitles = AvailabilityDiagnosticCheck.Origin.background
    /// `PersonDetailView` routing a tapped film credit.
    static let personCredits = AvailabilityDiagnosticCheck.Origin.background
    /// Home, Search, and related-row prewarming.
    static let prewarm = AvailabilityDiagnosticCheck.Origin.background
    /// Up Next autoplay candidate confirmation.
    static let autoplayRecommendation = AvailabilityDiagnosticCheck.Origin.background
}

/// Mutable fields gathered across the nested exact, control, and catalog stages of one lookup.
final class AvailabilityCheckTrace {
    let kind: String
    let title: String
    let origin: AvailabilityDiagnosticCheck.Origin
    let startedAt: Date
    private let startedUptime: UInt64

    var path: AvailabilityDiagnosticCheck.Path = .catalog
    var controlMilliseconds: Int?
    var controlVerified: Bool?
    var capability: AvailabilityDiagnosticCheck.Capability?
    var searchOutcome: AvailabilityDiagnosticCheck.SearchOutcome?
    var searchMilliseconds: Int?
    var catalogPages: Int?
    var catalogComplete: Bool?
    var catalogFromCache = false
    var catalogMilliseconds: Int?
    var catalogPageMilliseconds: [Int] = []
    var note: String?

    init(kind: String, title: String,
         origin: AvailabilityDiagnosticCheck.Origin,
         startedAt: Date = Date()) {
        self.kind = kind
        self.title = title
        self.origin = origin
        self.startedAt = startedAt
        self.startedUptime = DispatchTime.now().uptimeNanoseconds
    }

    func finish(outcome: AvailabilityDiagnosticCheck.Outcome) -> AvailabilityDiagnosticCheck {
        let elapsed = Int((DispatchTime.now().uptimeNanoseconds - startedUptime) / 1_000_000)
        return AvailabilityDiagnosticCheck(
            id: UUID(),
            startedAt: startedAt,
            finishedAt: Date(),
            milliseconds: max(0, elapsed),
            kind: kind,
            title: title,
            origin: origin,
            path: path,
            outcome: outcome,
            controlMilliseconds: controlMilliseconds,
            controlVerified: controlVerified,
            capability: capability,
            catalogPages: catalogPages,
            catalogComplete: catalogComplete,
            catalogFromCache: catalogFromCache,
            searchOutcome: searchOutcome,
            searchMilliseconds: searchMilliseconds,
            catalogMilliseconds: catalogMilliseconds,
            catalogPageMilliseconds: catalogPageMilliseconds,
            note: note
        )
    }
}

/// Bounded, in-memory record of the most recent availability lookups. Detail-page checks and
/// background prewarm checks have separate histories, so the last detail lookup is never pushed
/// out by prewarming. Nothing is persisted or sent over the network; clearing happens on logout
/// and account change.
enum AvailabilityDiagnostics {
    /// Detail-page checks kept for the diagnostics screen and export.
    static let limit = 20
    /// Background prewarm checks kept separately. They never consume a detail slot.
    static let backgroundLimit = 20
    static let didChangeNotification = Notification.Name("KyroAvailabilityDiagnosticsDidChange")

    private static let lock = NSLock()
    private static var detailChecks: [AvailabilityDiagnosticCheck] = []
    private static var backgroundChecks: [AvailabilityDiagnosticCheck] = []

    static func record(_ check: AvailabilityDiagnosticCheck) {
        lock.lock()
        switch check.origin {
        case .detail:
            detailChecks.append(check)
            if detailChecks.count > limit {
                detailChecks.removeFirst(detailChecks.count - limit)
            }
        case .background:
            backgroundChecks.append(check)
            if backgroundChecks.count > backgroundLimit {
                backgroundChecks.removeFirst(backgroundChecks.count - backgroundLimit)
            }
        }
        lock.unlock()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: didChangeNotification, object: nil)
        }
    }

    /// All checks in chronological order, or only one origin's history.
    static func snapshot(origin: AvailabilityDiagnosticCheck.Origin? = nil) -> [AvailabilityDiagnosticCheck] {
        lock.lock()
        defer { lock.unlock() }
        switch origin {
        case .detail?: return detailChecks
        case .background?: return backgroundChecks
        case nil: return (detailChecks + backgroundChecks).sorted { $0.startedAt < $1.startedAt }
        }
    }

    static func clear() {
        lock.lock()
        detailChecks.removeAll(keepingCapacity: true)
        backgroundChecks.removeAll(keepingCapacity: true)
        lock.unlock()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: didChangeNotification, object: nil)
        }
    }

    static func exportText() -> String {
        let detail = snapshot(origin: .detail)
        let background = snapshot(origin: .background)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var lines = [
            "HayReel library availability diagnostics",
            "checks=\(detail.count + background.count)",
            "detail_checks=\(detail.count)",
            "background_checks=\(background.count)",
            "note=no credentials, tokens, server URLs, or account data",
            "--- detail checks (newest first)"
        ]
        append(detail.reversed(), to: &lines, formatter: formatter)
        if !background.isEmpty {
            lines.append("--- background prewarm checks (newest first)")
            append(background.reversed(), to: &lines, formatter: formatter)
        }
        return lines.joined(separator: "\n")
    }

    private static func append(_ events: ReversedCollection<[AvailabilityDiagnosticCheck]>,
                               to lines: inout [String],
                               formatter: ISO8601DateFormatter) {
        for check in events {
            var parts = [
                formatter.string(from: check.startedAt),
                "origin=\(check.origin.rawValue)",
                "total=\(check.milliseconds)ms",
                "kind=\(check.kind)",
                "path=\(check.path.rawValue)",
                "outcome=\(check.outcome.rawValue)",
                "title=\(clarify(check.title))"
            ]
            if let control = check.controlMilliseconds {
                parts.append("control=\(control)ms")
            }
            if let verified = check.controlVerified {
                parts.append("control_verified=\(verified)")
            }
            if let search = check.searchOutcome {
                parts.append("search=\(search.rawValue)")
            }
            if let searchMS = check.searchMilliseconds {
                parts.append("search_ms=\(searchMS)")
            }
            if let capability = check.capability {
                parts.append("cap=\(capability.rawValue)")
            }
            if let pages = check.catalogPages {
                parts.append("catalog_pages=\(pages)")
            }
            if let complete = check.catalogComplete {
                parts.append("catalog_complete=\(complete)")
            }
            if check.catalogFromCache {
                parts.append("catalog_cached=true")
            }
            if let catalogMS = check.catalogMilliseconds {
                parts.append("catalog_ms=\(catalogMS)")
            }
            if !check.catalogPageMilliseconds.isEmpty {
                // One bounded, ordered list of numbers: no titles, URLs, or payload text.
                parts.append("catalog_page_ms=\(check.catalogPageMilliseconds.map(String.init).joined(separator: ","))")
            }
            if let note = check.note {
                parts.append("note=\(clarify(note))")
            }
            lines.append(parts.joined(separator: " "))
        }
    }

    /// One line per record so copy/export stays readable and cannot contain injected breaks.
    private static func clarify(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
