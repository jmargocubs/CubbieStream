import Foundation

@main
struct HayReelLiveTVPresentationTests {
    @MainActor static func main() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let provider = UUID(uuidString: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa")!
        func channel(_ id: String, stream: Bool = true) -> IPTVChannel {
            IPTVChannel(
                id: id, providerID: provider, guideID: id, name: id.uppercased(),
                streamURL: stream ? URL(string: "https://stream.example.test/\(id).m3u8") : nil,
                logoURL: nil, category: "News", number: nil)
        }
        let program = EPGProgram(
            id: "p1", channelID: "espn", title: "SportsCenter",
            startDate: now.addingTimeInterval(-1_800),
            endDate: now.addingTimeInterval(1_200),
            synopsis: nil)
        let nextProgram = EPGProgram(
            id: "next", channelID: "espn", title: "NBA Tonight",
            startDate: now.addingTimeInterval(1_200),
            endDate: now.addingTimeInterval(4_800),
            synopsis: nil)

        precondition(IPTVGuideProgramText.progress(program, at: now) > 0.5)
        precondition(IPTVGuideProgramText.remaining(program, at: now) == "20 min left")
        precondition(
            IPTVGuideProgramText.status(.current, program: program, now: now) == "On now · 20 min left")
        precondition(
            HayReelLiveTVPresentation.nowCaption(title: "SportsCenter", remaining: "20 min left")
                == "SportsCenter · 20 min left")
        precondition(
            HayReelLiveTVPresentation.remainingText(end: now.addingTimeInterval(3_600), at: now)
                == "1 hr left")
        precondition(
            HayReelLiveTVPresentation.remainingText(end: now.addingTimeInterval(3_900), at: now)
                == "1 hr 5 min left")

        precondition(HayReelLiveTVPresentation.TuneNotice.classify(nil) == nil)
        precondition(HayReelLiveTVPresentation.TuneNotice.classify("  ") == nil)
        precondition(
            HayReelLiveTVPresentation.TuneNotice.classify("Trying next stream…")
                == .failoverInProgress("Trying next stream…"))
        precondition(
            HayReelLiveTVPresentation.TuneNotice.classify("Playback failed")
                == .failed("Playback failed"))
        precondition(HayReelLiveTVPresentation.TuneNotice.classify("Playback failed")?.isFailure == true)

        let a = channel("a")
        let b = channel("b")
        let dead = channel("dead", stream: false)
        let c = channel("c")
        precondition(
            HayReelLiveTVPresentation.nextPlayableChannel(after: a, in: [a, dead, b, c])?.id == "b")
        precondition(
            HayReelLiveTVPresentation.nextPlayableChannel(after: c, in: [a, b, c]) == nil)
        precondition(
            HayReelLiveTVPresentation.previousPlayableChannel(before: c, in: [a, dead, b, c])?.id == "b")
        precondition(
            HayReelLiveTVPresentation.previousPlayableChannel(before: a, in: [a, b, c]) == nil)

        let thenProgram = EPGProgram(
            id: "then", channelID: "espn", title: "Late Night",
            startDate: now.addingTimeInterval(4_800),
            endDate: now.addingTimeInterval(8_400), synopsis: nil)
        let hud = HayReelLiveTVPresentation.watchHUD(
            channel: channel("espn"), programs: [program, nextProgram, thenProgram], at: now)
        precondition(hud.channelName == "ESPN")
        precondition(hud.programTitle == "SportsCenter")
        precondition(hud.remaining == "20 min left")
        precondition((hud.progress ?? 0) > 0.5)
        precondition(hud.subtitle == "SportsCenter · 20 min left")
        precondition(hud.upNextTitle == "NBA Tonight")
        precondition(hud.upNextCaption == "Up next · NBA Tonight")
        precondition(hud.thenTitle == "Late Night")
        precondition(hud.thenCaption == "Then · Late Night")
        precondition(hud.accessibilityLabel.contains("SportsCenter"))
        precondition(hud.accessibilityLabel.contains("Up next · NBA Tonight"))
        precondition(hud.accessibilityLabel.contains("Then · Late Night"))
        precondition(
            HayReelLiveTVPresentation.upNextProgram(after: program, in: [program, nextProgram], at: now)?.id
                == "next")
        precondition(
            HayReelLiveTVPresentation.thenProgram(
                after: nextProgram, in: [program, nextProgram, thenProgram], at: now)?.id == "then")
        let timedUpNext = HayReelLiveTVPresentation.upNextCaption(
            title: "NBA Tonight", start: nextProgram.startDate)
        precondition(timedUpNext?.hasPrefix("Up next · ") == true)
        precondition(timedUpNext?.contains("NBA Tonight") == true)
        precondition(
            HayReelLiveTVPresentation.upNextCaption(title: "  ", start: nil) == nil)
        let timedThen = HayReelLiveTVPresentation.thenCaption(
            title: "Late Night", start: thenProgram.startDate)
        precondition(timedThen?.hasPrefix("Then · ") == true)
        precondition(timedThen?.contains("Late Night") == true)
        precondition(HayReelLiveTVPresentation.thenCaption(title: "  ", start: nil) == nil)
        let cue = HayReelLiveTVPresentation.guideNowCue(
            programs: [program, nextProgram, thenProgram], at: now)
        precondition(cue.nowTitle == "SportsCenter")
        precondition(cue.upNext?.id == "next")
        precondition(cue.then?.id == "then")
        precondition(cue.upNextCaption?.contains("NBA Tonight") == true)
        precondition(cue.thenCaption?.contains("Late Night") == true)
        precondition(cue.remaining(at: now) == "20 min left")
        precondition(
            HayReelLiveTVPresentation.scheduleBadge(for: nextProgram, cue: cue) == "UP NEXT")
        precondition(
            HayReelLiveTVPresentation.scheduleBadge(for: thenProgram, cue: cue) == "THEN")
        precondition(
            HayReelLiveTVPresentation.scheduleBadge(for: program, cue: cue) == nil)
        let emptyCue = HayReelLiveTVPresentation.guideNowCue(programs: [], at: now)
        precondition(emptyCue.current == nil && emptyCue.upNext == nil && emptyCue.then == nil)
        precondition(emptyCue.upNextCaption == nil && emptyCue.thenCaption == nil)
        let emptyHUD = HayReelLiveTVPresentation.watchHUD(
            channel: channel("espn"), programs: [], at: now)
        precondition(emptyHUD.programTitle == nil && emptyHUD.subtitle == "Live")
        precondition(emptyHUD.upNextTitle == nil && emptyHUD.upNextCaption == nil)
        precondition(emptyHUD.thenTitle == nil && emptyHUD.thenCaption == nil)

        precondition(HayReelLiveTVPresentation.channelZapOffset(translationY: -60) == 1)
        precondition(HayReelLiveTVPresentation.channelZapOffset(translationY: 60) == -1)
        precondition(HayReelLiveTVPresentation.channelZapOffset(translationY: -20) == nil)
        precondition(HayReelLiveTVPresentation.channelZapOffset(translationY: 20) == nil)
        precondition(HayReelLiveTVPresentation.channelZapDragProgress(translationY: 0) == 0)
        precondition(HayReelLiveTVPresentation.channelZapDragProgress(translationY: -28) == 0.5)
        precondition(HayReelLiveTVPresentation.channelZapDragProgress(translationY: 112) == 1)
        precondition(HayReelLiveTVPresentation.channelZapSettleSeconds > 0)
        let nextPeek = HayReelLiveTVPresentation.channelZapPeek(
            offset: 1,
            current: a,
            channels: [a, dead, b, c],
            programs: { ch in
                ch.id == "b"
                    ? [EPGProgram(
                        id: "b-now", channelID: "b", title: "Evening News",
                        startDate: now.addingTimeInterval(-600),
                        endDate: now.addingTimeInterval(1_800), synopsis: nil)]
                    : []
            },
            at: now)
        precondition(nextPeek?.direction == .next)
        precondition(nextPeek?.channelName == "B")
        precondition(nextPeek?.programTitle == "Evening News")
        precondition(nextPeek?.direction.eyebrow == "NEXT CHANNEL")
        precondition(nextPeek?.accessibilityLabel.contains("Next channel") == true)
        precondition(nextPeek?.accessibilityLabel.contains("Evening News") == true)
        let prevPeek = HayReelLiveTVPresentation.channelZapPeek(
            offset: -1,
            current: c,
            channels: [a, b, c],
            programs: { _ in [] },
            at: now)
        precondition(prevPeek?.direction == .previous)
        precondition(prevPeek?.channelName == "B")
        precondition(prevPeek?.subtitle == "Live")
        precondition(prevPeek?.direction.eyebrow == "PREVIOUS CHANNEL")
        precondition(
            HayReelLiveTVPresentation.channelZapPeek(
                offset: 1, current: c, channels: [a, b, c],
                programs: { _ in [] }, at: now) == nil)
        let settled = HayReelLiveTVPresentation.channelZapSettledPeek(
            channel: channel("espn"),
            programs: [program],
            direction: .next,
            at: now)
        precondition(settled.channelName == "ESPN")
        precondition(settled.programTitle == "SportsCenter")
        precondition(settled.direction == .next)
        precondition(
            HayReelLiveTVPresentation.failedTuneBannerTitle(channelName: "ESPN")
                == "Couldn't play ESPN")
        precondition(
            HayReelLiveTVPresentation.failedTuneBannerTitle(channelName: "  ")
                == "Couldn't play this channel")

        precondition(
            HayReelLiveTVPresentation.showsNowPlayingStrip(
                presentation: .mini, hasLiveChannel: true, watchCoverPresented: false))
        precondition(
            HayReelLiveTVPresentation.showsNowPlayingStrip(
                presentation: .pictureInPicture, hasLiveChannel: true, watchCoverPresented: false))
        precondition(
            !HayReelLiveTVPresentation.showsNowPlayingStrip(
                presentation: .mini, hasLiveChannel: true, watchCoverPresented: true))
        precondition(
            !HayReelLiveTVPresentation.showsNowPlayingStrip(
                presentation: .fullscreen, hasLiveChannel: true, watchCoverPresented: false))
        precondition(
            !HayReelLiveTVPresentation.showsNowPlayingStrip(
                presentation: .inline, hasLiveChannel: true, watchCoverPresented: false))
        precondition(
            !HayReelLiveTVPresentation.showsNowPlayingStrip(
                presentation: .mini, hasLiveChannel: false, watchCoverPresented: false))

        precondition(HayReelLiveTVPresentation.nowPlayingStripEyebrow == "NOW PLAYING")
        precondition(
            HayReelLiveTVPresentation.nowPlayingStripSubtitle(
                programTitle: "SportsCenter", remaining: "20 min left")
                == "SportsCenter · 20 min left")
        precondition(
            HayReelLiveTVPresentation.nowPlayingStripSubtitle(programTitle: nil, remaining: nil)
                == "Live")
        precondition(
            HayReelLiveTVPresentation.nowPlayingStripAccessibilityLabel(
                channelName: "ESPN", programTitle: "SportsCenter",
                remaining: "20 min left", isPlaying: true)
                == "NOW PLAYING. ESPN. SportsCenter · 20 min left. Playing")
        precondition(
            HayReelLiveTVPresentation.nowPlayingStripAccessibilityLabel(
                channelName: "ESPN", programTitle: "SportsCenter",
                remaining: "20 min left",
                upNextCaption: "Up next · NBA Tonight",
                isPlaying: true)
                == "NOW PLAYING. ESPN. SportsCenter · 20 min left. Up next · NBA Tonight. Playing")
        precondition(
            HayReelLiveTVPresentation.nowPlayingStripAccessibilityLabel(
                channelName: "ESPN", programTitle: "SportsCenter",
                remaining: "20 min left",
                upNextCaption: "Up next · NBA Tonight",
                thenCaption: "Then · Late Night",
                isPlaying: true)
                == "NOW PLAYING. ESPN. SportsCenter · 20 min left. Up next · NBA Tonight. Then · Late Night. Playing")
        precondition(
            HayReelLiveTVPresentation.nowPlayingStripAccessibilityLabel(
                channelName: "ESPN", programTitle: nil, remaining: nil, isPlaying: false)
                == "NOW PLAYING. ESPN. Live. Paused")

        let surface = HayReelLiveTVPresentation.ProgramSurface(
            channel: channel("espn"), programs: [program])
        precondition(surface.matches(channel("espn")))
        precondition(!surface.matches(channel("a")))
        precondition(surface.programs(for: channel("espn")).count == 1)
        precondition(surface.programs(for: channel("a")).isEmpty)
        let surfaceHUD = HayReelLiveTVPresentation.watchHUD(
            channel: channel("espn"), surface: surface, at: now)
        precondition(surfaceHUD.programTitle == "SportsCenter")
        precondition(surfaceHUD.remaining == "20 min left")
        let mismatchedHUD = HayReelLiveTVPresentation.watchHUD(
            channel: channel("espn"),
            surface: HayReelLiveTVPresentation.ProgramSurface(
                channel: channel("a"), programs: [program]),
            at: now)
        precondition(mismatchedHUD.programTitle == nil && mismatchedHUD.subtitle == "Live")
        precondition(
            HayReelLiveTVPresentation.nowPlayingTitle(
                channelName: "ESPN", programTitle: "SportsCenter")
                == "SportsCenter")
        precondition(
            HayReelLiveTVPresentation.nowPlayingTitle(channelName: "ESPN", programTitle: "  ")
                == "ESPN")
        precondition(
            HayReelLiveTVPresentation.nowPlayingTitle(channelName: "  ", programTitle: nil)
                == "Live TV")

        let focusChannel = IPTVChannel(
            id: "espn", providerID: provider, guideID: "espn", name: "ESPN",
            streamURL: URL(string: "https://stream.example.test/espn.m3u8"),
            logoURL: nil, category: "Sports", number: "206")
        let focusProgram = EPGProgram(
            id: "p1", channelID: "espn", title: "SportsCenter",
            startDate: now.addingTimeInterval(-1_800),
            endDate: now.addingTimeInterval(1_200),
            synopsis: "Highlights and analysis from around the league.")
        let focusDetail = HayReelLiveTVPresentation.guideFocusDetail(
            channel: focusChannel,
            programs: [focusProgram, nextProgram, thenProgram],
            at: now)
        precondition(focusDetail.channelName == "ESPN")
        precondition(focusDetail.channelNumber == "206")
        precondition(focusDetail.category == "Sports")
        precondition(focusDetail.nowTitle == "SportsCenter")
        precondition(focusDetail.nowStatus == "On now · 20 min left")
        precondition(focusDetail.synopsis == "Highlights and analysis from around the league.")
        precondition((focusDetail.progress ?? 0) > 0.5)
        precondition(focusDetail.timeRange == HayReelLiveTVPresentation.guideFocusTimeRange(
            start: focusProgram.startDate, end: focusProgram.endDate))
        precondition(focusDetail.upNextCaption == cue.upNextCaption)
        precondition(focusDetail.thenCaption == cue.thenCaption)
        precondition(focusDetail.hasListing)
        precondition(focusDetail.accessibilityLabel.contains("Channel 206"))
        precondition(focusDetail.accessibilityLabel.contains("SportsCenter"))
        precondition(HayReelLiveTVPresentation.guideFocusDockEyebrow == "ON THIS CHANNEL")

        let emptyFocus = HayReelLiveTVPresentation.guideFocusDetail(
            channel: focusChannel, programs: [], at: now)
        precondition(emptyFocus.nowTitle == nil)
        precondition(emptyFocus.synopsis == nil)
        precondition(!emptyFocus.hasListing)
        precondition(emptyFocus.accessibilityLabel.contains("No guide listing"))

        precondition(HayReelLiveTVPresentation.initialGuideMode == .grid)
        precondition(LiveTVGuideMode.allCases == [.list, .grid])
        let listRow = HayReelLiveTVPresentation.guideListRow(
            channel: focusChannel,
            programs: [focusProgram, nextProgram, thenProgram],
            at: now)
        precondition(listRow.channelName == "ESPN")
        precondition(listRow.channelNumber == "206")
        precondition(listRow.category == "Sports")
        precondition(listRow.nowLine == "SportsCenter · 20 min left")
        precondition((listRow.progress ?? 0) > 0.5)
        precondition(listRow.upNextCaption == cue.upNextCaption)
        precondition(listRow.thenCaption == cue.thenCaption)
        precondition(listRow.hasListing)
        precondition(listRow.accessibilityLabel.contains("Channel 206"))
        precondition(listRow.accessibilityLabel.contains("SportsCenter"))
        let emptyList = HayReelLiveTVPresentation.guideListRow(
            channel: focusChannel, programs: [], at: now)
        precondition(emptyList.nowLine == nil)
        precondition(!emptyList.hasListing)
        precondition(emptyList.accessibilityLabel.contains("No guide listing"))

        precondition(HayReelLiveTVPresentation.guideFavoritesRailEyebrow == "FAVORITES")
        precondition(HayReelLiveTVPresentation.guideRecentsRailEyebrow == "RECENTLY WATCHED")
        let cnn = IPTVChannel(
            id: "cnn", providerID: provider, guideID: "cnn", name: "CNN",
            streamURL: URL(string: "https://stream.example.test/cnn.m3u8"),
            logoURL: nil, category: "News", number: "100")
        let fox = IPTVChannel(
            id: "fox", providerID: provider, guideID: "fox", name: "FOX",
            streamURL: URL(string: "https://stream.example.test/fox.m3u8"),
            logoURL: nil, category: "Entertainment", number: "12")
        let recentOrdered = HayReelLiveTVPresentation.guideRecentChannels(
            orderedIDs: ["fox", "missing", "espn", "fox", "cnn"],
            from: [focusChannel, cnn, fox],
            limit: 2)
        precondition(recentOrdered.map(\.id) == ["fox", "espn"])
        let recentsOnly = HayReelLiveTVPresentation.guideRecentsOnlyChannels(
            orderedIDs: ["cnn", "espn", "fox"],
            from: [fox, focusChannel])
        precondition(recentsOnly.map(\.id) == ["espn", "fox"])
        precondition(
            HayReelLiveTVPresentation.guideRecentsOnlyChannels(
                orderedIDs: ["cnn"], from: [fox, focusChannel]).isEmpty)
        let quickLabel = HayReelLiveTVPresentation.guideQuickTuneAccessibility(
            channelName: "ESPN",
            cue: cue,
            at: now,
            railEyebrow: HayReelLiveTVPresentation.guideRecentsRailEyebrow)
        precondition(quickLabel.contains("RECENTLY WATCHED"))
        precondition(quickLabel.contains("ESPN"))
        precondition(quickLabel.contains("SportsCenter"))
        precondition(quickLabel.contains("Up next"))

        precondition(
            HayReelLiveTVPresentation.channelsRecentsRailEyebrow
                == HayReelLiveTVPresentation.guideRecentsRailEyebrow)
        precondition(
            HayReelLiveTVPresentation.searchFavoritesRailEyebrow
                == HayReelLiveTVPresentation.guideFavoritesRailEyebrow)
        precondition(
            HayReelLiveTVPresentation.searchRecentsRailEyebrow
                == HayReelLiveTVPresentation.guideRecentsRailEyebrow)
        let browseAll = HayReelLiveTVPresentation.channelsBrowseRows(
            baseRows: [fox, focusChannel, cnn],
            orderedRecentIDs: ["cnn", "espn"],
            recentsOnly: false)
        precondition(browseAll.map(\.id) == ["fox", "espn", "cnn"])
        let browseRecents = HayReelLiveTVPresentation.channelsBrowseRows(
            baseRows: [fox, focusChannel, cnn],
            orderedRecentIDs: ["cnn", "missing", "espn", "cnn"],
            recentsOnly: true)
        precondition(browseRecents.map(\.id) == ["cnn", "espn"])
        precondition(
            HayReelLiveTVPresentation.channelsBrowseRows(
                baseRows: [fox],
                orderedRecentIDs: ["espn"],
                recentsOnly: true).isEmpty)
        let browseLines = HayReelLiveTVPresentation.channelBrowseNowLines(
            programs: [focusProgram, nextProgram, thenProgram],
            at: now)
        precondition(browseLines.nowLine == "SportsCenter · 20 min left")
        precondition((browseLines.progress ?? 0) > 0.5)
        precondition(browseLines.upNextCaption == cue.upNextCaption)
        precondition(browseLines.thenCaption == cue.thenCaption)
        precondition(browseLines.hasListing)
        let emptyBrowse = HayReelLiveTVPresentation.channelBrowseNowLines(
            programs: [], at: now)
        precondition(emptyBrowse.nowLine == nil)
        precondition(!emptyBrowse.hasListing)

        precondition(HayReelLiveTVPresentation.channelNumberEntryMaxDigits == 5)
        precondition(HayReelLiveTVPresentation.channelNumberSettleSeconds > 0)
        precondition(HayReelLiveTVPresentation.channelNumberPadTitle == "Ch #")
        precondition(
            HayReelLiveTVPresentation.inPlayerChannelNumberAccessibilityHint
                .localizedCaseInsensitiveContains("channel number"))
        precondition(
            HayReelLiveTVPresentation.ChannelZapPeek.Direction.number.eyebrow == "CHANNEL")
        precondition(
            HayReelLiveTVPresentation.ChannelZapPeek.Direction.number.accessibilityVerb
                .contains("Tuned"))
        precondition(HayReelLiveTVPresentation.normalizeChannelNumberDigits(" 12a3 ") == "123")
        precondition(HayReelLiveTVPresentation.normalizeChannelNumberDigits("123456") == "12345")
        precondition(
            HayReelLiveTVPresentation.appendChannelNumberDigit(buffer: "12", digit: "3") == "123")
        precondition(
            HayReelLiveTVPresentation.appendChannelNumberDigit(buffer: "12345", digit: "6")
                == "12345")
        precondition(
            HayReelLiveTVPresentation.deleteChannelNumberDigit(buffer: "206") == "20")
        precondition(HayReelLiveTVPresentation.channelNumberDisplay("") == "—")
        precondition(HayReelLiveTVPresentation.channelNumberDisplay("206") == "206")

        let numberedESPN = IPTVChannel(
            id: "espn", providerID: provider, guideID: "espn", name: "ESPN",
            streamURL: URL(string: "https://stream.example.test/espn.m3u8"),
            logoURL: nil, category: "Sports", number: "206")
        let numberedESPN2 = IPTVChannel(
            id: "espn2", providerID: provider, guideID: "espn2", name: "ESPN2",
            streamURL: URL(string: "https://stream.example.test/espn2.m3u8"),
            logoURL: nil, category: "Sports", number: "207")
        let deadNumbered = IPTVChannel(
            id: "dead206", providerID: provider, guideID: "dead206", name: "Dead 206",
            streamURL: nil, logoURL: nil, category: "Sports", number: "206")
        let catalog = [numberedESPN, numberedESPN2, deadNumbered, fox, cnn]

        precondition(
            HayReelLiveTVPresentation.matchChannelNumber("206", in: catalog) == .exact(numberedESPN),
            "exact prefers the playable twin")
        if case .ambiguous(let count) =
            HayReelLiveTVPresentation.matchChannelNumber("20", in: catalog)
        {
            precondition(count == 2, "shared prefix stays ambiguous")
        } else {
            precondition(false, "expected ambiguous match for prefix 20")
        }
        precondition(
            HayReelLiveTVPresentation.matchChannelNumber("207", in: catalog) == .exact(numberedESPN2))
        precondition(
            HayReelLiveTVPresentation.matchChannelNumber("999", in: catalog) == .none)
        let uniquePrefix = HayReelLiveTVPresentation.matchChannelNumber(
            "10", in: [cnn]) // CNN is 100
        if case .prefix(let channel) = uniquePrefix {
            precondition(channel.id == "cnn")
        } else {
            precondition(false, "unique digit prefix should resolve to CNN")
        }
        precondition(
            HayReelLiveTVPresentation.settledChannel(for: "10", in: [cnn]) == nil,
            "prefix-only matches wait for Tune / more digits")
        let entry = HayReelLiveTVPresentation.channelNumberEntry(digits: "206", in: catalog)
        precondition(entry.displayDigits == "206")
        precondition(entry.matchedChannelName == "ESPN")
        precondition(entry.statusLine.contains("Tune"))
        precondition(entry.accessibilityLabel.contains("Channel 206"))
        precondition(
            HayReelLiveTVPresentation.settledChannel(for: "206", in: catalog)?.id == "espn")
        precondition(
            HayReelLiveTVPresentation.settledChannel(for: "20", in: catalog) == nil,
            "ambiguous buffers do not auto-tune")
        let emptyEntry = HayReelLiveTVPresentation.channelNumberEntry(digits: "", in: catalog)
        precondition(emptyEntry.displayDigits == "—")
        precondition(emptyEntry.statusLine.contains("Enter"))

        let pastProgram = EPGProgram(
            id: "past", channelID: "espn", title: "Morning Tip",
            startDate: now.addingTimeInterval(-7_200),
            endDate: now.addingTimeInterval(-3_600),
            synopsis: "Earlier desk.")
        precondition(
            HayReelLiveTVPresentation.guideCellTunesOnSelect(focusProgram, at: now),
            "current listings tune immediately")
        precondition(
            !HayReelLiveTVPresentation.guideCellTunesOnSelect(nextProgram, at: now),
            "upcoming listings open programme detail")
        precondition(
            !HayReelLiveTVPresentation.guideCellTunesOnSelect(pastProgram, at: now),
            "earlier listings open programme detail")
        precondition(
            HayReelLiveTVPresentation.guideProgramEyebrow(for: .current) == "ON NOW")
        precondition(
            HayReelLiveTVPresentation.guideProgramEyebrow(for: .upcoming) == "UPCOMING")
        precondition(
            HayReelLiveTVPresentation.guideProgramEyebrow(for: .past) == "EARLIER")
        let upcomingDetail = HayReelLiveTVPresentation.guideProgramDetail(
            channel: focusChannel,
            program: nextProgram,
            at: now)
        precondition(upcomingDetail.eyebrow == "UPCOMING")
        precondition(upcomingDetail.programTitle == "NBA Tonight")
        precondition(upcomingDetail.channelName == "ESPN")
        precondition(upcomingDetail.channelNumber == "206")
        precondition(upcomingDetail.statusLine.hasPrefix("Starts in"))
        precondition(!upcomingDetail.tunesOnSelect)
        precondition(upcomingDetail.primaryActionTitle == "Watch Channel")
        precondition(upcomingDetail.accessibilityLabel.contains("UPCOMING"))
        let currentDetail = HayReelLiveTVPresentation.guideProgramDetail(
            channel: focusChannel,
            program: focusProgram,
            at: now)
        precondition(currentDetail.eyebrow == "ON NOW")
        precondition(currentDetail.tunesOnSelect)
        precondition(currentDetail.primaryActionTitle == "Watch")
        precondition(currentDetail.synopsis == focusProgram.synopsis)
        let pastDetail = HayReelLiveTVPresentation.guideProgramDetail(
            channel: focusChannel,
            program: pastProgram,
            at: now)
        precondition(pastDetail.eyebrow == "EARLIER")
        precondition(pastDetail.statusLine.hasPrefix("Ended"))
        precondition(!pastDetail.tunesOnSelect)

        precondition(
            HayReelLiveTVPresentation.canRemindProgramme(nextProgram, at: now),
            "upcoming listings can pin a Remind Me alert")
        precondition(
            !HayReelLiveTVPresentation.canRemindProgramme(focusProgram, at: now),
            "ON NOW listings do not offer Remind Me")
        precondition(
            !HayReelLiveTVPresentation.canRemindProgramme(pastProgram, at: now),
            "earlier listings do not offer Remind Me")
        precondition(
            HayReelLiveTVPresentation.programmeReminderSourceKey(
                channelID: "espn", programID: "next")
                == "live-remind|espn|next")
        precondition(
            HayReelLiveTVPresentation.programmeReminderActionValue(
                channelID: "espn", programID: "next")
                == "espn|next")
        let parsedReminder = HayReelLiveTVPresentation.parseProgrammeReminderActionValue(
            "espn|next")
        precondition(parsedReminder?.channelID == "espn")
        precondition(parsedReminder?.programID == "next")
        precondition(
            HayReelLiveTVPresentation.parseProgrammeReminderActionValue("espn") == nil)
        precondition(
            HayReelLiveTVPresentation.parseProgrammeReminderActionValue("|") == nil)
        precondition(
            HayReelLiveTVPresentation.programmeRemindButtonTitle == "Remind Me")
        precondition(
            HayReelLiveTVPresentation.programmeRemindedButtonTitle == "Reminder Set")
        precondition(
            HayReelLiveTVPresentation.programmeClearReminderButtonTitle == "Clear Reminder")
        let remindTitle = HayReelLiveTVPresentation.programmeReminderTitle(
            channelName: "ESPN", programTitle: "NBA Tonight")
        precondition(remindTitle.contains("ESPN"))
        precondition(remindTitle.contains("upcoming"))
        let remindBody = HayReelLiveTVPresentation.programmeReminderBody(
            channel: focusChannel, program: nextProgram, at: now)
        precondition(remindBody.contains("NBA Tonight"))
        precondition(remindBody.contains("Starts in") || remindBody.contains("Ch"))

        let parsedSource = HayReelLiveTVPresentation.parseProgrammeReminderSourceKey(
            "live-remind|espn|next")
        precondition(parsedSource?.channelID == "espn")
        precondition(parsedSource?.programID == "next")
        precondition(
            HayReelLiveTVPresentation.parseProgrammeReminderSourceKey("other|espn|next") == nil)
        precondition(HayReelLiveTVPresentation.myRemindersShelfTitle == "My Reminders")
        precondition(
            HayReelLiveTVPresentation.programmeReminderDueState(
                start: now.addingTimeInterval(7_200),
                end: now.addingTimeInterval(10_800),
                now: now) == .upcoming)
        precondition(
            HayReelLiveTVPresentation.programmeReminderDueState(
                start: now.addingTimeInterval(1_200),
                end: now.addingTimeInterval(4_800),
                now: now) == .startingSoon)
        precondition(
            HayReelLiveTVPresentation.programmeReminderDueState(
                start: now.addingTimeInterval(-600),
                end: now.addingTimeInterval(1_200),
                now: now) == .due)
        precondition(
            HayReelLiveTVPresentation.programmeReminderDueState(
                start: now.addingTimeInterval(-3_600),
                end: now.addingTimeInterval(-600),
                now: now) == .expired)
        precondition(
            HayReelLiveTVPresentation.programmeReminderBadge(for: .startingSoon) == "SOON")
        precondition(
            HayReelLiveTVPresentation.programmeReminderBadge(for: .due) == "ON NOW")
        precondition(
            HayReelLiveTVPresentation.programmeReminderTunesOnOpen(.due))
        precondition(
            !HayReelLiveTVPresentation.programmeReminderTunesOnOpen(.startingSoon))
        let reminderCard = HayReelLiveTVPresentation.programmeReminderCard(
            sourceKey: "live-remind|espn|next",
            channel: focusChannel,
            program: nextProgram,
            now: now)
        precondition(reminderCard.programTitle == "NBA Tonight")
        precondition(reminderCard.channelNumber == "206")
        precondition(reminderCard.dueState == .startingSoon)
        precondition(reminderCard.badge == "SOON")
        precondition(!reminderCard.tunesOnOpen)
        let dueCard = HayReelLiveTVPresentation.programmeReminderCard(
            sourceKey: "live-remind|espn|p1",
            channel: focusChannel,
            program: focusProgram,
            now: now)
        precondition(dueCard.dueState == .due)
        precondition(dueCard.tunesOnOpen)
        let sortedReminders = HayReelLiveTVPresentation.sortedProgrammeReminderCards(
            [reminderCard, dueCard])
        precondition(sortedReminders.map(\.programID) == ["p1", "next"])
        precondition(
            HayReelLiveTVPresentation.myRemindersShelfSubtitle(count: 2) == "2 pinned listings")

        let endedProgram = EPGProgram(
            id: "ended", channelID: "espn", title: "Morning Tip",
            startDate: now.addingTimeInterval(-7_200),
            endDate: now.addingTimeInterval(-600),
            synopsis: nil)
        let endedCard = HayReelLiveTVPresentation.programmeReminderCard(
            sourceKey: "live-remind|espn|ended",
            channel: focusChannel,
            program: endedProgram,
            now: now)
        precondition(endedCard.dueState == .expired)
        let livingRoom = HayReelLiveTVPresentation.livingRoomProgrammeReminderCards(
            [reminderCard, dueCard, endedCard], limit: 8)
        precondition(livingRoom.map(\.programID) == ["p1", "next"])
        precondition(
            HayReelLiveTVPresentation.topShelfProgrammeReminderBadge(for: .due) == "ON NOW")
        precondition(
            HayReelLiveTVPresentation.topShelfProgrammeReminderBadge(for: .startingSoon) == "SOON")
        precondition(
            HayReelLiveTVPresentation.topShelfProgrammeReminderBadge(for: .upcoming) == "REMIND")
        precondition(
            HayReelLiveTVPresentation.topShelfProgrammeReminderBadge(for: .expired) == nil)

        // Guide timeline navigation (Earlier / Later / Tonight / Tomorrow).
        precondition(HayReelLiveTVPresentation.guideTimelineFollowsLiveClock(anchor: nil))
        precondition(
            !HayReelLiveTVPresentation.guideTimelineFollowsLiveClock(
                anchor: now.addingTimeInterval(7_200)))
        let later = HayReelLiveTVPresentation.guideTimelineAnchor(
            shiftingCurrent: nil, byHours: 2, now: now)
        precondition(abs(later.timeIntervalSince(now) - 7_200) < 1)
        let earlierFromLater = HayReelLiveTVPresentation.guideTimelineAnchor(
            shiftingCurrent: later, byHours: -2, now: now)
        precondition(abs(earlierFromLater.timeIntervalSince(now)) < 1)
        precondition(
            HayReelLiveTVPresentation.guideTimelinePresetAnchor(.liveNow, now: now) == nil)
        let tonight = HayReelLiveTVPresentation.guideTimelinePresetAnchor(.tonight, now: now)!
        precondition(Calendar.current.component(.hour, from: tonight)
            == HayReelLiveTVPresentation.guideTonightHour)
        let tomorrow = HayReelLiveTVPresentation.guideTimelinePresetAnchor(.tomorrow, now: now)!
        precondition(Calendar.current.isDate(
            tomorrow, inSameDayAs: Calendar.current.date(byAdding: .day, value: 1, to: now)!))
        precondition(Calendar.current.component(.hour, from: tomorrow)
            == HayReelLiveTVPresentation.guideTomorrowMorningHour)
        precondition(
            HayReelLiveTVPresentation.guideTimelineSelectedPreset(anchor: nil, now: now)
                == .liveNow)
        precondition(
            HayReelLiveTVPresentation.guideTimelineSelectedPreset(anchor: tonight, now: now)
                == .tonight)
        precondition(
            HayReelLiveTVPresentation.guideTimelineSelectedPreset(anchor: tomorrow, now: now)
                == .tomorrow)
        precondition(
            HayReelLiveTVPresentation.guideTimelineSelectedPreset(
                anchor: now.addingTimeInterval(3 * 3_600), now: now) == nil)
        let liveCaption = HayReelLiveTVPresentation.guideTimelineWindowCaption(
            start: now.addingTimeInterval(-3_600),
            end: now.addingTimeInterval(12 * 3_600),
            followsLive: true,
            now: now)
        precondition(liveCaption.hasPrefix("Live ·"))
        let shiftedCaption = HayReelLiveTVPresentation.guideTimelineWindowCaption(
            start: tonight,
            end: tonight.addingTimeInterval(12 * 3_600),
            followsLive: false,
            now: now)
        precondition(shiftedCaption.hasPrefix("Showing "))
        precondition(
            HayReelLiveTVPresentation.guideTimelineShiftAccessibilityLabel(hours: -2)
                == "Earlier, 2 hours")
        precondition(
            HayReelLiveTVPresentation.guideTimelineShiftAccessibilityLabel(hours: 2)
                == "Later, 2 hours")
        precondition(
            HayReelLiveTVPresentation.guideEarlierButtonTitle == "Earlier")
        precondition(HayReelLiveTVPresentation.guideLaterButtonTitle == "Later")

        // Last channel (classic swap partner).
        precondition(HayReelLiveTVPresentation.lastChannelButtonTitle == "Last")
        precondition(HayReelLiveTVPresentation.lastChannelEyebrow == "LAST CHANNEL")
        precondition(
            HayReelLiveTVPresentation.lastChannelPartnerID(
                afterTuningFrom: nil, to: "espn") == nil)
        precondition(
            HayReelLiveTVPresentation.lastChannelPartnerID(
                afterTuningFrom: "espn", to: "espn") == nil)
        precondition(
            HayReelLiveTVPresentation.lastChannelPartnerID(
                afterTuningFrom: "espn", to: "espn2") == "espn")
        let lastESPN = channel("espn")
        let lastESPN2 = channel("espn2")
        let lastPartner = HayReelLiveTVPresentation.lastChannelPartner(
            currentID: "espn2",
            partnerID: "espn",
            in: [lastESPN, lastESPN2])
        precondition(lastPartner?.id == "espn")
        precondition(
            HayReelLiveTVPresentation.lastChannelPartner(
                currentID: "espn",
                partnerID: "espn",
                in: [lastESPN, lastESPN2]) == nil)
        precondition(
            HayReelLiveTVPresentation.lastChannelPartner(
                currentID: "espn",
                partnerID: "missing",
                in: [lastESPN, lastESPN2]) == nil)
        let lastPeek = HayReelLiveTVPresentation.lastChannelPeek(
            channel: lastESPN,
            programs: [program, nextProgram],
            at: now)
        precondition(lastPeek.direction == .last)
        precondition(lastPeek.direction.eyebrow == "LAST CHANNEL")
        precondition(lastPeek.direction.accessibilityVerb == "Last channel")
        precondition(lastPeek.channelName == "ESPN")
        precondition(
            HayReelLiveTVPresentation.lastChannelAccessibilityLabel(
                partnerName: "ESPN", available: true)
                == "Last. Return to ESPN")
        precondition(
            HayReelLiveTVPresentation.lastChannelAccessibilityLabel(
                partnerName: nil, available: false)
                .contains("Unavailable"))

        // Featured hero (Live TV Home).
        precondition(HayReelLiveTVPresentation.featuredLimit == 6)
        precondition(HayReelLiveTVPresentation.featuredAdvanceSeconds == 7)
        precondition(HayReelLiveTVPresentation.featuredShelfTitle == "Featured")
        precondition(HayReelLiveTVPresentation.featuredTuneButtonTitle == "Watch")
        let featuredRecents = [
            channel("espn"),
            channel("espn2"),
            channel("news"),
            channel("dead", stream: false),
        ]
        let featuredFavorites = [
            channel("espn"),
            channel("cnn"),
            channel("fox"),
        ]
        let featuredIDs = HayReelLiveTVPresentation.featuredChannels(
            recents: featuredRecents,
            favorites: featuredFavorites
        ).map(\.id)
        precondition(featuredIDs == ["espn", "espn2", "news", "cnn", "fox"])
        precondition(
            HayReelLiveTVPresentation.featuredChannels(
                recents: featuredRecents,
                favorites: featuredFavorites,
                limit: 2
            ).map(\.id) == ["espn", "espn2"])
        let featuredCards = HayReelLiveTVPresentation.featuredHeroCards(
            recents: [channel("espn")],
            favorites: [channel("cnn")],
            programs: { ch in
                ch.id == "espn" ? [program, nextProgram] : []
            },
            now: now
        )
        precondition(featuredCards.map(\.id) == ["espn", "cnn"])
        precondition(featuredCards[0].currentTitle == "SportsCenter")
        precondition(featuredCards[0].nextTitle == "NBA Tonight")
        precondition(featuredCards[0].progress != nil)
        precondition(featuredCards[0].nowCaption?.contains("SportsCenter") == true)
        precondition(featuredCards[1].currentTitle == nil)
        precondition(
            HayReelLiveTVPresentation.retainedFeaturedIndex(
                currentID: "cnn", cards: featuredCards) == 1)
        precondition(
            HayReelLiveTVPresentation.retainedFeaturedIndex(
                currentID: "missing", cards: featuredCards) == 0)
        precondition(
            HayReelLiveTVPresentation.featuredNextIndex(current: 0, count: 2) == 1)
        precondition(
            HayReelLiveTVPresentation.featuredNextIndex(current: 1, count: 2) == 0)
        precondition(
            HayReelLiveTVPresentation.featuredAutoAdvanceEnabled(
                cardCount: 2, reduceMotion: false, isInteracting: false))
        precondition(
            !HayReelLiveTVPresentation.featuredAutoAdvanceEnabled(
                cardCount: 1, reduceMotion: false, isInteracting: false))
        precondition(
            !HayReelLiveTVPresentation.featuredAutoAdvanceEnabled(
                cardCount: 2, reduceMotion: true, isInteracting: false))
        precondition(
            !HayReelLiveTVPresentation.featuredAutoAdvanceEnabled(
                cardCount: 2, reduceMotion: false, isInteracting: true))
        precondition(
            HayReelLiveTVPresentation.featuredShelfSubtitle(count: 0)
                == HayReelLiveTVPresentation.featuredWelcomeDetail)
        precondition(
            HayReelLiveTVPresentation.featuredShelfSubtitle(count: 1)
                == "1 featured channel")
        precondition(
            HayReelLiveTVPresentation.featuredShelfSubtitle(count: 3)
                == "3 featured channels")

        // Featured Favorite control (hero Watch + Favorite pair).
        precondition(HayReelLiveTVPresentation.featuredFavoriteButtonTitle == "Favorite")
        precondition(HayReelLiveTVPresentation.featuredUnfavoriteButtonTitle == "Unfavorite")
        precondition(
            HayReelLiveTVPresentation.featuredFavoriteButtonTitle(isFavorite: false)
                == "Favorite")
        precondition(
            HayReelLiveTVPresentation.featuredFavoriteButtonTitle(isFavorite: true)
                == "Unfavorite")
        precondition(
            HayReelLiveTVPresentation.featuredFavoriteSystemImage(isFavorite: false) == "star")
        precondition(
            HayReelLiveTVPresentation.featuredFavoriteSystemImage(isFavorite: true)
                == "star.slash")
        precondition(
            HayReelLiveTVPresentation.featuredFavoriteAccessibilityLabel(
                channelName: "ESPN", isFavorite: false)
                == "Favorite ESPN")
        precondition(
            HayReelLiveTVPresentation.featuredFavoriteAccessibilityLabel(
                channelName: "ESPN", isFavorite: true)
                == "Unfavorite ESPN")
        precondition(
            featuredCards[0].featuredCardAccessibilityLabel(isFavorite: true)
                .contains("Favorite"))
        precondition(
            !featuredCards[0].featuredCardAccessibilityLabel(isFavorite: false)
                .contains("Favorite"))

        // Categories picker (living-room Guide / Channels).
        precondition(HayReelLiveTVPresentation.categoriesPickerTitle == "Categories")
        precondition(HayReelLiveTVPresentation.allCategoriesRowTitle == "All Categories")
        precondition(
            HayReelLiveTVPresentation.frequentCategoriesSectionTitle == "Frequently used")
        precondition(
            HayReelLiveTVPresentation.allCategoriesSectionTitle == "All categories")
        precondition(
            HayReelLiveTVPresentation.categoriesSearchPrompt == "Search categories")
        precondition(HayReelLiveTVPresentation.categoriesDoneButtonTitle == "Done")
        precondition(
            HayReelLiveTVPresentation.categoriesButtonTitle(selected: nil) == "Categories")
        precondition(
            HayReelLiveTVPresentation.categoriesButtonTitle(selected: "  Sports  ")
                == "Sports")
        precondition(
            HayReelLiveTVPresentation.categoriesButtonSystemImage(hasSelection: false)
                == "line.3.horizontal.decrease.circle")
        precondition(
            HayReelLiveTVPresentation.categoriesButtonSystemImage(hasSelection: true)
                == "line.3.horizontal.decrease.circle.fill")
        precondition(
            HayReelLiveTVPresentation.categoriesButtonAccessibilityLabel(selected: nil)
                == "Browse categories")
        precondition(
            HayReelLiveTVPresentation.categoriesButtonAccessibilityLabel(selected: "News")
                == "Categories, News selected")
        let catNews = IPTVCategory(id: "News", name: "News", channelCount: 5)
        let catSports = IPTVCategory(id: "Sports", name: "Sports", channelCount: 9)
        let catKids = IPTVCategory(id: "Kids", name: "Kids", channelCount: 9)
        let catMusic = IPTVCategory(id: "Music", name: "Music", channelCount: 1)
        let frequent = HayReelLiveTVPresentation.frequentCategoryNames(
            categories: [catNews, catSports, catKids, catMusic],
            channels: [
                channel("n1").withCategory("News"),
                channel("n2").withCategory("News"),
                channel("m1").withCategory("Music")
            ],
            favoriteIDs: ["m1"],
            limit: 3
        )
        precondition(frequent == ["Music", "Sports", "Kids"], "favorites first: \(frequent)")
        let groups = HayReelLiveTVPresentation.categoryPickerGroups(
            categoryNames: ["News", "Sports", "Kids", "Music"],
            query: "",
            frequent: ["Sports"]
        )
        precondition(groups.frequent == ["Sports"])
        precondition(!groups.remaining.contains("Sports"))
        let searching = HayReelLiveTVPresentation.categoryPickerGroups(
            categoryNames: ["News", "Sports", "Kids", "Music"],
            query: "s",
            frequent: ["Sports"]
        )
        precondition(searching.frequent.isEmpty)
        precondition(searching.remaining.contains("Sports"))
        precondition(
            HayReelLiveTVPresentation.categoryRowAccessibilityLabel(
                name: "Sports", channelCount: 9, isSelected: true)
                == "Sports, 9 channels, selected")
        precondition(
            HayReelLiveTVPresentation.categoryRowAccessibilityLabel(
                name: "News", channelCount: 1, isSelected: false)
                == "News, 1 channel")

        print("HayReelLiveTVPresentationTests passed")
    }
}

private extension IPTVChannel {
    func withCategory(_ category: String) -> IPTVChannel {
        IPTVChannel(
            id: id,
            providerID: providerID,
            guideID: guideID,
            name: name,
            streamURL: streamURL,
            logoURL: logoURL,
            category: category,
            number: number
        )
    }
}
