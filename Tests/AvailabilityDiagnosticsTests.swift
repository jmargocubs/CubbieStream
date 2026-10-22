import Foundation

private func check(_ index: Int,
                   origin: AvailabilityDiagnosticCheck.Origin = .detail,
                   milliseconds: Int = 250) -> AvailabilityDiagnosticCheck {
    let started = Date(timeIntervalSince1970: 1_000 + Double(index))
    return AvailabilityDiagnosticCheck(
        id: UUID(),
        startedAt: started,
        finishedAt: started.addingTimeInterval(Double(milliseconds) / 1_000),
        milliseconds: milliseconds,
        kind: index.isMultiple(of: 2) ? "series" : "movie",
        title: "Check \(index)",
        origin: origin,
        path: .catalog,
        outcome: .unavailable,
        controlMilliseconds: 90,
        controlVerified: true,
        catalogPages: 3,
        catalogComplete: true,
        catalogFromCache: false,
        note: nil
    )
}

@main
struct AvailabilityDiagnosticsTests {
    static func main() {
        eventRecordingTests()
        detailLookupRecordingTests()
        backgroundIsolationTests()
        callerOriginTests()
        boundedHistoryTests()
        sessionClearingTests()
        traceAndExportTests()
        print("AvailabilityDiagnosticsTests passed")
    }

    static func eventRecordingTests() {
        AvailabilityDiagnostics.clear()
        let started = Date(timeIntervalSince1970: 12_345)
        let exact = AvailabilityDiagnosticCheck(
            id: UUID(),
            startedAt: started,
            finishedAt: started.addingTimeInterval(0.842),
            milliseconds: 842,
            kind: "series",
            title: "Exact Match Show",
            origin: .detail,
            path: .exact,
            outcome: .available,
            controlMilliseconds: nil,
            controlVerified: true,
            catalogPages: nil,
            catalogComplete: nil,
            catalogFromCache: false,
            note: nil
        )
        AvailabilityDiagnostics.record(exact)
        let stored = AvailabilityDiagnostics.snapshot()
        precondition(stored.count == 1, "One recorded check must be kept")
        precondition(stored[0] == exact, "Every recorded field must round-trip unchanged")
        precondition(stored[0].pathDescription == "Exact TMDB lookup")
        precondition(stored[0].outcomeDescription == "Available")
        precondition(stored[0].originDescription == "Detail page")

        let fallback = check(1)
        AvailabilityDiagnostics.record(fallback)
        let afterFallback = AvailabilityDiagnostics.snapshot()
        precondition(afterFallback.count == 2, "Appending keeps earlier checks")
        let storedFallback = afterFallback.first { $0.title == "Check 1" }
        precondition(storedFallback?.controlMilliseconds == 90, "Control-query duration is kept")
        precondition(storedFallback?.catalogPages == 3, "Fallback page count is kept")
        precondition(storedFallback?.pathDescription == "Control verified → catalog fallback")
    }

    static func detailLookupRecordingTests() {
        AvailabilityDiagnostics.clear()

        // A cold detail-page lookup is timed from the request to its final result.
        let cold = AvailabilityCheckTrace(kind: "series", title: "Clarence", origin: AvailabilityCheckOrigin.presentedTitle)
        cold.path = .catalog
        cold.controlMilliseconds = 8_100
        cold.controlVerified = true
        cold.catalogPages = 12
        cold.catalogComplete = true
        let coldCheck = cold.finish(outcome: .unavailable)
        AvailabilityDiagnostics.record(coldCheck)
        precondition(coldCheck.origin == .detail, "A direct detail request is recorded as detail")
        precondition(coldCheck.milliseconds >= 0, "The complete elapsed time is measured")
        precondition(coldCheck.path == .catalog)

        // The immediate reopen is a cache hit and is still recorded in the detail history.
        let cached = AvailabilityCheckTrace(kind: "series", title: "Clarence", origin: AvailabilityCheckOrigin.presentedTitle)
        cached.path = .cache
        let cachedCheck = cached.finish(outcome: .unavailable)
        AvailabilityDiagnostics.record(cachedCheck)
        precondition(cachedCheck.origin == .detail)
        precondition(cachedCheck.path == .cache)
        precondition(cachedCheck.milliseconds <= coldCheck.milliseconds,
                     "A cached answer is not slower than the cold lookup")

        let detail = AvailabilityDiagnostics.snapshot(origin: .detail)
        precondition(detail.count == 2, "Both the cold lookup and the cache hit are kept")
        precondition(detail.map(\.path) == [.catalog, .cache], "Order stays chronological")

        let export = AvailabilityDiagnostics.exportText()
        precondition(export.contains("origin=detail"), "Export labels detail-page checks")
        precondition(export.contains("path=catalog") && export.contains("path=cache"))
        AvailabilityDiagnostics.clear()
    }

    static func backgroundIsolationTests() {
        AvailabilityDiagnostics.clear()
        let slowDetail = check(0, origin: .detail, milliseconds: 15_000)
        let fastDetail = check(1, origin: .detail, milliseconds: 0)
        AvailabilityDiagnostics.record(slowDetail)
        AvailabilityDiagnostics.record(fastDetail)

        // Background prewarming fills and then overflows its own history.
        for index in 0..<40 {
            AvailabilityDiagnostics.record(check(index + 10, origin: .background, milliseconds: 1))
        }
        let detail = AvailabilityDiagnostics.snapshot(origin: .detail)
        precondition(detail.map(\.milliseconds) == [15_000, 0],
                     "Background checks never evict detail-page checks")
        let background = AvailabilityDiagnostics.snapshot(origin: .background)
        precondition(background.count == AvailabilityDiagnostics.backgroundLimit,
                     "Background history has its own bound")
        precondition(background.last?.title == "Check 49", "Newest background check is kept")

        let export = AvailabilityDiagnostics.exportText()
        precondition(export.contains("checks=\(detail.count + background.count)"))
        precondition(export.contains("detail_checks=2"))
        precondition(export.contains("background_checks=\(AvailabilityDiagnostics.backgroundLimit)"))
        precondition(export.contains("total=15000ms"), "The slow detail lookup stays in the export")
        precondition(export.contains("origin=background"), "Background checks are labelled")
        precondition(export.contains("--- background prewarm checks"), "Background history is separate")
        AvailabilityDiagnostics.clear()
    }

    static func callerOriginTests() {
        AvailabilityDiagnostics.clear()

        // (a) Each origin records only into its own bounded history.
        let presented = AvailabilityCheckTrace(kind: "movie", title: "Tenzing",
                                               origin: AvailabilityCheckOrigin.presentedTitle)
        presented.path = .catalog
        AvailabilityDiagnostics.record(presented.finish(outcome: .unavailable))

        let related = AvailabilityCheckTrace(kind: "movie", title: "Related Candidate",
                                             origin: AvailabilityCheckOrigin.relatedTitles)
        related.path = .cache
        AvailabilityDiagnostics.record(related.finish(outcome: .unavailable))

        precondition(AvailabilityCheckOrigin.presentedTitle == .detail,
                     "Only the presented title's own check is a detail check")
        precondition(AvailabilityCheckOrigin.relatedTitles == .background,
                     "RelatedTitlesSection metadata must be recorded as background")
        precondition(AvailabilityCheckOrigin.personCredits == .background)
        precondition(AvailabilityCheckOrigin.prewarm == .background)
        precondition(AvailabilityCheckOrigin.autoplayRecommendation == .background)

        precondition(AvailabilityDiagnostics.snapshot(origin: .detail).map(\.title) == ["Tenzing"],
                     "A background check never enters the detail history")
        precondition(AvailabilityDiagnostics.snapshot(origin: .background).map(\.title) == ["Related Candidate"],
                     "A detail check never enters the background history")

        // (b) A full RelatedTitlesSection re-check burst cannot evict the presented title's real
        // detail lookup, even though every related answer is a 0 ms cache hit at one timestamp.
        for index in 0..<AvailabilityDiagnostics.limit {
            let trace = AvailabilityCheckTrace(kind: "movie", title: "Related \(index)",
                                               origin: AvailabilityCheckOrigin.relatedTitles)
            trace.path = .cache
            AvailabilityDiagnostics.record(trace.finish(outcome: .unavailable))
        }
        precondition(AvailabilityDiagnostics.snapshot(origin: .detail).map(\.title) == ["Tenzing"],
                     "A full related-title burst cannot consume detail slots")
        precondition(AvailabilityDiagnostics.snapshot(origin: .background).count == AvailabilityDiagnostics.backgroundLimit,
                     "The related-title burst stays in its own bounded history")

        // (c) Export keeps the detail section first and newest-first inside each origin.
        let export = AvailabilityDiagnostics.exportText()
        let detailHeader = export.range(of: "--- detail checks (newest first)")!
        let backgroundHeader = export.range(of: "--- background prewarm checks (newest first)")!
        precondition(detailHeader.lowerBound < backgroundHeader.lowerBound,
                     "Detail checks stay ahead of the separate background history")
        let newestRelated = export.range(of: "title=Related 19")!
        let oldestRelated = export.range(of: "title=Related 0")!
        precondition(newestRelated.lowerBound < oldestRelated.lowerBound,
                     "Each origin section stays newest first")
        AvailabilityDiagnostics.clear()
    }

    static func boundedHistoryTests() {
        AvailabilityDiagnostics.clear()
        for index in 0..<25 {
            AvailabilityDiagnostics.record(check(index))
        }
        let stored = AvailabilityDiagnostics.snapshot(origin: .detail)
        precondition(stored.count == AvailabilityDiagnostics.limit, "Detail history is capped at 20 checks")
        precondition(stored.first?.title == "Check 5", "The five oldest detail checks are discarded")
        precondition(stored.last?.title == "Check 24", "The newest check is last")
        precondition(stored.map(\.title) == (5..<25).map { "Check \($0)" }, "Order stays chronological")
    }

    static func sessionClearingTests() {
        AvailabilityDiagnostics.clear()
        AvailabilityDiagnostics.record(check(0))
        AvailabilityDiagnostics.record(check(1, origin: .background))
        precondition(AvailabilityDiagnostics.snapshot().count == 2)
        AvailabilityDiagnostics.clear()
        precondition(AvailabilityDiagnostics.snapshot().isEmpty, "Logout/account change clears both buffers")
        precondition(AvailabilityDiagnostics.exportText().contains("checks=0"))
        precondition(AvailabilityDiagnostics.exportText().contains("detail_checks=0"))
    }

    static func traceAndExportTests() {
        AvailabilityDiagnostics.clear()
        let trace = AvailabilityCheckTrace(kind: "movie", title: "Slow\nFilm", origin: AvailabilityCheckOrigin.presentedTitle)
        trace.path = .catalog
        trace.controlMilliseconds = 1_240
        trace.controlVerified = false
        trace.catalogPages = 4
        trace.catalogComplete = false
        trace.catalogFromCache = false
        trace.note = "Known-positive control query did not answer"
        let finished = trace.finish(outcome: .failed)
        AvailabilityDiagnostics.record(finished)

        precondition(finished.kind == "movie" && finished.title == "Slow\nFilm")
        precondition(finished.milliseconds >= 0, "Elapsed milliseconds are measured")
        precondition(finished.origin == .detail)
        precondition(finished.pathDescription == "Control failed → catalog fallback")
        precondition(finished.outcomeDescription == "Failed")
        precondition(finished.controlMilliseconds == 1_240)
        precondition(finished.catalogPages == 4 && finished.catalogComplete == false)

        let export = AvailabilityDiagnostics.exportText()
        precondition(export.contains("total=\(finished.milliseconds)ms"))
        precondition(export.contains("origin=detail"))
        precondition(export.contains("control=1240ms"))
        precondition(export.contains("control_verified=false"))
        precondition(export.contains("catalog_pages=4"))
        precondition(export.contains("catalog_complete=false"))
        precondition(!export.contains("Slow\nFilm"), "Export never contains embedded line breaks")
        precondition(!export.lowercased().contains("http://") && !export.lowercased().contains("https://"),
                     "Export never contains a server URL")
        AvailabilityDiagnostics.clear()
    }
}
