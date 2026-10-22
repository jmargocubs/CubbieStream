import XCTest

final class KyroPlaybackUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
    }

    func testSkipIntroSeeksToMarkerEnd() throws {
        launchFixture("intro")
        openEpisodePlayer()
        let skip = app.buttons["Skip Intro"]
        XCTAssertTrue(skip.waitForExistence(timeout: 15))
        attachScreenshot("intro-marker-visible")
        skip.tap()
        XCTAssertTrue(waitForPosition(in: 8...11, timeout: 8), "Expected the real playback clock near the 8 second marker end; saw \(positionLabel)")
        attachScreenshot("intro-skipped")
    }

    func testSkipRecapAppearsAndSeeksToMarkerEnd() throws {
        launchFixture("recap")
        openEpisodePlayer()
        let skip = app.buttons["Skip Recap"]
        XCTAssertTrue(skip.waitForExistence(timeout: 15))
        attachScreenshot("recap-marker-visible")
        skip.tap()
        XCTAssertTrue(waitForPosition(in: 14...17, timeout: 8), "Expected the real playback clock near the 14 second marker end; saw \(positionLabel)")
        attachScreenshot("recap-skipped")
    }

    func testTVNextUpCountdownAndTransitionsToNextEpisode() throws {
        launchFixture("tvNext")
        openEpisodePlayer()
        XCTAssertTrue(app.staticTexts["NEXT UP"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["The Next Episode"].exists)
        attachScreenshot("tv-next-up-countdown")
        let startingSeconds = waitForCountdown(timeout: 4)
        XCTAssertNotNil(startingSeconds, "The TV NEXT UP overlay did not expose its countdown")
        XCTAssertTrue((1...15).contains(startingSeconds ?? 0), "The TV countdown started outside 1–15 seconds")
        XCTAssertTrue(waitForCountdownToDecrease(from: startingSeconds ?? 0, timeout: 4), "The TV countdown did not tick")
        XCTAssertTrue(app.buttons["Play Now"].waitForNonExistence(timeout: 25), "NEXT UP card remained after countdown")
        XCTAssertTrue(waitForCurrentItem("The Next Episode", timeout: 10), "Playback did not transition to S1E2")
        attachScreenshot("tv-next-episode-playing")
    }

    func testMovieRecommendationCountsDownAndStartsPlayback() throws {
        launchFixture("movieAutoplay")
        openMoviePlayer()
        XCTAssertTrue(app.staticTexts["NEXT UP"].waitForExistence(timeout: 18))
        XCTAssertTrue(app.staticTexts["The Similar Fixture Movie"].exists)
        attachScreenshot("movie-recommendation-countdown")
        let startingSeconds = waitForCountdown(timeout: 4)
        XCTAssertNotNil(startingSeconds, "The movie recommendation did not expose a countdown")
        XCTAssertTrue((1...15).contains(startingSeconds ?? 0), "The movie countdown started outside 1–15 seconds")
        XCTAssertTrue(waitForCountdownToDecrease(from: startingSeconds ?? 0, timeout: 4), "Movie countdown did not tick")
        XCTAssertTrue(app.buttons["Play Now"].waitForNonExistence(timeout: 25), "Movie recommendation card remained after countdown")
        XCTAssertTrue(waitForCurrentItem("The Similar Fixture Movie", timeout: 10), "Recommended movie did not become the playing title")
        attachScreenshot("similar-movie-playing")
    }

    func testKeepWatchingCancelsTVTransition() throws {
        launchFixture("keepWatching")
        openEpisodePlayer()
        XCTAssertTrue(app.staticTexts["NEXT UP"].waitForExistence(timeout: 15))
        attachScreenshot("keep-watching-prompt")
        app.buttons["Keep Watching"].tap()
        XCTAssertTrue(app.staticTexts["NEXT UP"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(waitForCurrentItem("The Marker Test", timeout: 5))
        let positionAfterDismissal = currentPositionSeconds()
        sleep(3)
        XCTAssertTrue(waitForCurrentItem("The Marker Test", timeout: 5), "Dismissed countdown still transitioned away")
        XCTAssertGreaterThan(currentPositionSeconds() ?? -1, positionAfterDismissal ?? Int.max,
                             "The original episode playback clock did not continue after Keep Watching")
        attachScreenshot("keep-watching-canceled")
    }

    func testMissingAndDelayedMarkersAndUnavailableMovieRecommendation() throws {
        launchFixture("missingMarkers")
        openEpisodePlayer()
        XCTAssertTrue(waitForCurrentItem("The Marker Test", timeout: 8))
        let positionBefore = currentPositionSeconds()
        XCTAssertFalse(app.staticTexts["NEXT UP"].waitForExistence(timeout: 4), "Missing markers triggered early before the end fallback")
        XCTAssertGreaterThan(currentPositionSeconds() ?? -1, positionBefore ?? Int.max,
                             "Playback did not continue safely while markers were empty")
        attachScreenshot("missing-markers-no-early-next-up")

        launchFixture("delayedMarkers")
        openEpisodePlayer()
        XCTAssertTrue(app.staticTexts["NEXT UP"].waitForExistence(timeout: 18), "Delayed valid credits marker never triggered NEXT UP")
        XCTAssertTrue(app.staticTexts["The Next Episode"].exists)
        attachScreenshot("delayed-markers-next-up")

        launchFixture("movieUnavailable")
        openMoviePlayer()
        XCTAssertTrue(waitForCurrentItem("The Movie Marker Test", timeout: 8))
        let moviePositionBefore = currentPositionSeconds()
        XCTAssertFalse(app.staticTexts["NEXT UP"].waitForExistence(timeout: 8), "Unavailable similar movie produced a transition card")
        XCTAssertTrue(waitForCurrentItem("The Movie Marker Test", timeout: 5), "Movie playback did not remain on the current title")
        XCTAssertGreaterThan(currentPositionSeconds() ?? -1, moviePositionBefore ?? Int.max,
                             "Movie playback did not continue after recommendation lookup failed")
        attachScreenshot("movie-recommendation-unavailable")
    }

    func testSkipRecapBottomRightLandscape() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        launchFixture("recapLayout")
        openEpisodePlayer()
        let skip = app.buttons["Skip Recap"]
        XCTAssertTrue(skip.waitForExistence(timeout: 25))
        let dismiss = app.buttons["Dismiss Skip Recap"]
        XCTAssertTrue(dismiss.waitForExistence(timeout: 3))
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        attachScreenScreenshot("skip-recap-landscape")

        let window = app.windows.firstMatch.frame
        let group = skip.frame.union(dismiss.frame)
        XCTAssertGreaterThan(group.midX, window.midX, "Skip controls belong on the right half: \(group) in \(window)")
        XCTAssertGreaterThan(group.midY, window.midY, "Skip controls belong in the bottom half: \(group) in \(window)")
        XCTAssertGreaterThanOrEqual(group.maxX - window.minX, 16, "Skip controls lost their side margin")
        XCTAssertGreaterThanOrEqual(window.maxX - group.maxX, 15, "Skip controls sit too close to the right edge")
        XCTAssertGreaterThanOrEqual(window.maxY - group.maxY, 15, "Skip controls sit too close to the bottom edge")

        let clock = app.descendants(matching: .any)["player.position"].firstMatch
        if clock.exists, clock.isHittable {
            XCTAssertFalse(group.intersects(clock.frame), "Skip overlaps the time label: \(group) vs \(clock.frame)")
        }
        for label in ["Rewind 10 seconds", "Forward 10 seconds", "Play", "Pause"] {
            let control = app.buttons[label].firstMatch
            if control.exists, control.isHittable {
                XCTAssertFalse(group.intersects(control.frame), "Skip overlaps \(label): \(group) vs \(control.frame)")
            }
        }
        XCTAssertFalse(app.staticTexts["NEXT UP"].exists, "Recap fixture must not show NEXT UP during this check")
    }

    // MARK: Visual acceptance captures

    func testTVNextUpCompactLayoutLandscape() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        launchFixture("tvNext", countdown: 30)
        openEpisodePlayer()
        assertCompactNextUp(prefix: "tv-next-up-landscape")
    }

    func testMovieNextUpCompactLayoutLandscape() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        launchFixture("movieAutoplay", countdown: 30)
        openMoviePlayer()
        assertCompactNextUp(prefix: "movie-next-up-landscape")
    }

    func testLibraryDetailHeroAndBottomClearance() throws {
        launchFixture("default")
        app.buttons["Movies"].tap()
        let movie = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "The Movie Marker Test")).firstMatch
        XCTAssertTrue(movie.waitForExistence(timeout: 15))
        movie.tap()
        XCTAssertTrue(app.staticTexts["The Movie Marker Test"].waitForExistence(timeout: 10))
        RunLoop.current.run(until: Date().addingTimeInterval(4))
        attachScreenshot("library-detail-hero")
        scrollToEndAndCheckClearance(prefix: "library-detail")
    }

    func testDiscoveryDetailHeroAndBottomClearance() throws {
        launchFixture("default")
        // Trending rankings live in Discover; Home shows only library shelves.
        let discover = app.tabBars.buttons["Discover"]
        if discover.waitForExistence(timeout: 10) { discover.tap() }
        let ranked = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Number 1, ")).firstMatch
        var attempts = 0
        while !ranked.exists && attempts < 6 {
            app.swipeUp()
            attempts += 1
            _ = ranked.waitForExistence(timeout: 3)
        }
        guard ranked.waitForExistence(timeout: 10) else {
            throw XCTSkip("Discovery rows need TMDB/Simkl network data, which this run did not load")
        }
        ranked.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(5))
        attachScreenshot("discovery-detail-hero")
        scrollToEndAndCheckClearance(prefix: "discovery-detail")
    }

    private func assertCompactNextUp(prefix: String) {
        let card = app.otherElements["player.upNext"]
        XCTAssertTrue(card.waitForExistence(timeout: 20), "NEXT UP card did not appear")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        let tree = XCTAttachment(string: card.debugDescription)
        tree.name = "\(prefix)-card-tree"
        tree.lifetime = .keepAlways
        add(tree)
        let drawn = app.descendants(matching: .any)["player.upNext.frame"].firstMatch
        XCTAssertTrue(drawn.waitForExistence(timeout: 3), "Card layout-frame marker missing")
        let play = app.buttons["Play Now"], keep = app.buttons["Keep Watching"]
        XCTAssertTrue(play.exists && keep.exists)
        // Save the landscape UI before size assertions so a regression still has visual evidence.
        attachScreenScreenshot("\(prefix)-layout")
        XCTAssertLessThanOrEqual(drawn.frame.width, 380, "Card wider than 380 pt: \(drawn.frame)")
        XCTAssertLessThanOrEqual(drawn.frame.height, 72, "Card taller than 72 pt: \(drawn.frame)")
        XCTAssertGreaterThanOrEqual(play.frame.height, 44, "Play tap target under 44 pt")
        XCTAssertGreaterThanOrEqual(keep.frame.height, 44, "Keep Watching tap target under 44 pt")
        XCTAssertGreaterThanOrEqual(keep.frame.width, 44, "Keep Watching tap target under 44 pt")
        XCTAssertNotNil(waitForCountdown(timeout: 3), "Countdown not exposed")
        let clock = app.descendants(matching: .any)["player.position"].firstMatch
        attachScreenScreenshot(clock.exists && clock.isHittable ? "\(prefix)-controls-visible" : "\(prefix)-controls-hidden")
        assertCardClearOfControls(drawn)
        // Toggle the controls and check the other state as well.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.35)).tap()
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        if card.exists {
            attachScreenScreenshot(clock.exists && clock.isHittable ? "\(prefix)-controls-visible" : "\(prefix)-controls-hidden")
            assertCardClearOfControls(drawn)
        }
    }

    private func assertCardClearOfControls(_ card: XCUIElement) {
        let clock = app.descendants(matching: .any)["player.position"].firstMatch
        guard clock.exists, clock.isHittable else { return }
        XCTAssertFalse(card.frame.intersects(clock.frame), "NEXT UP overlaps the time label: \(card.frame) vs \(clock.frame)")
        // The scrubber and toolbar sit between the title and the time label row.
        XCTAssertLessThanOrEqual(card.frame.maxY, clock.frame.minY - 30,
                                 "NEXT UP is not above the scrubber: \(card.frame) vs time \(clock.frame)")
        for label in ["Rewind 10 seconds", "Forward 10 seconds", "Play", "Pause"] {
            let control = app.buttons[label].firstMatch
            if control.exists, control.isHittable, control.frame.width < 120 {
                XCTAssertFalse(card.frame.intersects(control.frame), "NEXT UP overlaps \(label)")
            }
        }
    }

    private func scrollToEndAndCheckClearance(prefix: String) {
        for _ in 0..<8 { app.swipeUp(velocity: .fast) }
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        attachScreenshot("\(prefix)-max-scroll")
        let clearance = app.descendants(matching: .any)["kyro.bottomClearance"].firstMatch
        let tabBar = app.tabBars.firstMatch
        guard clearance.exists, tabBar.exists else {
            XCTFail("Missing clearance marker or tab bar (clearance \(clearance.exists), tab bar \(tabBar.exists))")
            return
        }
        let note = "clearance \(clearance.frame) tab bar \(tabBar.frame) window \(app.windows.firstMatch.frame)"
        let attachment = XCTAttachment(string: note)
        attachment.name = "\(prefix)-bottom-geometry"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertLessThanOrEqual(clearance.frame.maxY, tabBar.frame.minY + 1,
                                 "Scroll content can end under the tab bar: \(note)")
    }

    private func launchFixture(_ scenario: String, countdown: Int = 15) {
        if app.state == .runningForeground || app.state == .runningBackground { app.terminate() }
        app.launchEnvironment["KYRO_FIXTURE"] = "1"
        app.launchArguments = ["-KyroFixtureEnabled", "YES", "-KyroFixture",
                               "-KyroFixtureScenario", scenario,
                               "-autoplay.countdownSeconds.v2", "\(countdown)"]
        app.launch()
        XCTAssertTrue(app.buttons["Home"].waitForExistence(timeout: 20))
    }

    private func openEpisodePlayer() {
        let episode = app.buttons["The Marker Test, Fixture Series · S1E1"]
        XCTAssertTrue(episode.waitForExistence(timeout: 15))
        episode.tap()
        let action = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", "Play", "Continue")).firstMatch
        XCTAssertTrue(action.waitForExistence(timeout: 15))
        action.tap()
    }

    private func openMoviePlayer() {
        app.buttons["Movies"].tap()
        let movie = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "The Movie Marker Test")).firstMatch
        XCTAssertTrue(movie.waitForExistence(timeout: 15))
        movie.tap()
        let action = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", "Play", "Continue")).firstMatch
        XCTAssertTrue(action.waitForExistence(timeout: 15))
        action.tap()
    }

    private var positionLabel: String {
        app.descendants(matching: .any)["player.position"].firstMatch.label
    }

    private func waitForPosition(in expected: ClosedRange<Int>, timeout: TimeInterval) -> Bool {
        let clock = app.descendants(matching: .any)["player.position"].firstMatch
        guard clock.waitForExistence(timeout: timeout) else { return false }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let elapsed = clock.label.components(separatedBy: " /").first ?? ""
            let parts = elapsed.split(separator: ":").compactMap { Int($0) }
            let seconds = parts.count == 2 ? parts[0] * 60 + parts[1] : -1
            if expected.contains(seconds) { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return false
    }

    private func waitForCurrentItem(_ expected: String, timeout: TimeInterval) -> Bool {
        let item = app.descendants(matching: .any)["fixture.player.item"]
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if item.exists, (item.value as? String) == expected { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        }
        return item.exists && (item.value as? String) == expected
    }

    private func currentPositionSeconds() -> Int? {
        let clock = app.descendants(matching: .any)["player.position"].firstMatch
        guard clock.waitForExistence(timeout: 5) else { return nil }
        let elapsed = clock.label.components(separatedBy: " /").first ?? ""
        let parts = elapsed.split(separator: ":").compactMap { Int($0) }
        return parts.count == 2 ? parts[0] * 60 + parts[1] : nil
    }

    private func waitForCountdown(timeout: TimeInterval) -> Int? {
        let element = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Autoplay in ")).firstMatch
        guard element.waitForExistence(timeout: timeout) else { return nil }
        return Int(element.label.split(separator: " ").dropFirst(2).first ?? "")
    }

    private func waitForCountdownToDecrease(from starting: Int, timeout: TimeInterval) -> Bool {
        let element = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Autoplay in ")).firstMatch
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            guard let token = element.label.split(separator: " ").dropFirst(2).first,
                  let seconds = Int(token) else {
                RunLoop.current.run(until: Date().addingTimeInterval(0.25))
                continue
            }
            if seconds > 0 && seconds < starting { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return false
    }

    /// Whole-screen capture, which keeps the device orientation (app captures are sideways in landscape).
    private func attachScreenScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
