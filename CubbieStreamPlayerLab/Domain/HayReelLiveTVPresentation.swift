import Foundation

/// Live TV guide / tune chrome helpers for HayReel.
/// Behavior-only presentation rules — no Silo or fork UI code.
enum HayReelLiveTVPresentation {
    /// User-visible notice after a live tune attempt.
    enum TuneNotice: Equatable, Sendable {
        case failoverInProgress(String)
        case failed(String)

        var text: String {
            switch self {
            case .failoverInProgress(let text), .failed(let text): return text
            }
        }

        var isFailure: Bool {
            if case .failed = self { return true }
            return false
        }

        /// Classifies a player / failover message for Live TV banners and player chrome.
        static func classify(_ message: String?) -> TuneNotice? {
            let trimmed = message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !trimmed.isEmpty else { return nil }
            if trimmed.localizedCaseInsensitiveContains("Trying next stream") {
                return .failoverInProgress(trimmed)
            }
            return .failed(trimmed)
        }
    }

    /// Minutes (or hours) left on a current programme, e.g. "12 min left".
    static func remainingText(for program: EPGProgram, at now: Date) -> String {
        remainingText(end: program.endDate, at: now)
    }

    static func remainingText(end: Date, at now: Date) -> String {
        let minutes = max(0, Int((end.timeIntervalSince(now) / 60).rounded(.up)))
        if minutes < 60 { return "\(minutes) min left" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours) hr left" : "\(hours) hr \(rest) min left"
    }

    /// Compact Now caption for channel-column / quick-tune rails.
    static func nowCaption(title: String, remaining: String?) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return remaining ?? "" }
        guard let remaining, !remaining.isEmpty else { return trimmed }
        return "\(trimmed) · \(remaining)"
    }

    /// Next playable channel after `current` in route order (guide / favorites / list).
    static func nextPlayableChannel(after current: IPTVChannel, in channels: [IPTVChannel]) -> IPTVChannel? {
        guard let index = channels.firstIndex(where: {
            $0.id == current.id && $0.providerID == current.providerID
        }) else {
            return channels.first {
                $0.streamURL != nil
                    && ($0.id != current.id || $0.providerID != current.providerID)
            }
        }
        return channels.suffix(from: index + 1).first { $0.streamURL != nil }
    }

    /// Previous playable channel before `current` in route order.
    static func previousPlayableChannel(before current: IPTVChannel, in channels: [IPTVChannel]) -> IPTVChannel? {
        guard let index = channels.firstIndex(where: {
            $0.id == current.id && $0.providerID == current.providerID
        }) else {
            return channels.last {
                $0.streamURL != nil
                    && ($0.id != current.id || $0.providerID != current.providerID)
            }
        }
        return channels.prefix(index).reversed().first { $0.streamURL != nil }
    }

    /// Compact ON NOW chrome for the inline / fullscreen live player.
    struct WatchHUD: Equatable, Sendable {
        let channelName: String
        let programTitle: String?
        let remaining: String?
        let progress: Double?
        /// Next programme title after the current window (nil when unknown).
        let upNextTitle: String?
        /// Programme after Up Next (nil when unknown).
        let thenTitle: String?

        var subtitle: String {
            HayReelLiveTVPresentation.nowPlayingStripSubtitle(
                programTitle: programTitle, remaining: remaining)
        }

        var upNextCaption: String? {
            HayReelLiveTVPresentation.upNextCaption(title: upNextTitle, start: nil)
        }

        var thenCaption: String? {
            HayReelLiveTVPresentation.thenCaption(title: thenTitle, start: nil)
        }

        var accessibilityLabel: String {
            var base: String
            if let programTitle, !programTitle.isEmpty {
                let rest = remaining.map { " · \($0)" } ?? ""
                base = "\(channelName). On now \(programTitle)\(rest)"
            } else {
                base = "\(channelName). Live"
            }
            if let upNextCaption {
                base = "\(base). \(upNextCaption)"
            }
            if let thenCaption {
                base = "\(base). \(thenCaption)"
            }
            return base
        }
    }

    /// EPG window for the active live channel, owned by Live TV and read by player chrome.
    /// Fullscreen / system Now Playing use this surface — they do not own the guide catalog.
    struct ProgramSurface: Equatable, Sendable {
        let channelID: String
        let providerID: UUID
        let programs: [EPGProgram]

        init(channel: IPTVChannel, programs: [EPGProgram]) {
            channelID = channel.id
            providerID = channel.providerID
            self.programs = programs
        }

        func matches(_ channel: IPTVChannel) -> Bool {
            channel.id == channelID && channel.providerID == providerID
        }

        func programs(for channel: IPTVChannel) -> [EPGProgram] {
            matches(channel) ? programs : []
        }
    }

    static func watchHUD(channel: IPTVChannel, programs: [EPGProgram], at now: Date) -> WatchHUD {
        let current = programs.first { $0.isCurrent(at: now) }
        let upNext = upNextProgram(after: current, in: programs, at: now)
        return WatchHUD(
            channelName: channel.name,
            programTitle: current?.title,
            remaining: current.map { remainingText(for: $0, at: now) },
            progress: current.map { IPTVGuideProgramText.progress($0, at: now) },
            upNextTitle: upNext?.title,
            thenTitle: thenProgram(after: upNext, in: programs, at: now)?.title)
    }

    /// Next scheduled programme after the current window (or after `now` when nothing is current).
    static func upNextProgram(
        after current: EPGProgram?,
        in programs: [EPGProgram],
        at now: Date
    ) -> EPGProgram? {
        let threshold = current?.endDate ?? now
        return programs
            .filter { $0.startDate >= threshold && $0.endDate > now }
            .sorted { $0.startDate < $1.startDate }
            .first
    }

    /// Programme after Up Next (second upcoming window).
    static func thenProgram(
        after upNext: EPGProgram?,
        in programs: [EPGProgram],
        at now: Date
    ) -> EPGProgram? {
        guard let upNext else { return nil }
        return programs
            .filter { $0.startDate >= upNext.endDate && $0.endDate > now && $0.id != upNext.id }
            .sorted { $0.startDate < $1.startDate }
            .first
    }

    /// Guide / rail caption for the following programme ("Up next · 9:00 PM NBA Tonight").
    static func upNextCaption(title: String?, start: Date?) -> String? {
        scheduleCueCaption(prefix: "Up next", title: title, start: start)
    }

    static func upNextCaption(for program: EPGProgram?) -> String? {
        guard let program else { return nil }
        return upNextCaption(title: program.title, start: program.startDate)
    }

    /// Guide / cell caption for the programme after Up Next ("Then · 10:30 PM Late Night").
    static func thenCaption(title: String?, start: Date?) -> String? {
        scheduleCueCaption(prefix: "Then", title: title, start: start)
    }

    static func thenCaption(for program: EPGProgram?) -> String? {
        guard let program else { return nil }
        return thenCaption(title: program.title, start: program.startDate)
    }

    /// Compact badge for an upcoming programme cell in the guide grid.
    static func scheduleBadge(for program: EPGProgram, cue: GuideNowCue) -> String? {
        if let upNext = cue.upNext, upNext.id == program.id { return "UP NEXT" }
        if let then = cue.then, then.id == program.id { return "THEN" }
        return nil
    }

    private static func scheduleCueCaption(prefix: String, title: String?, start: Date?) -> String? {
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { return nil }
        if let start {
            let time = start.formatted(date: .omitted, time: .shortened)
            return "\(prefix) · \(time) \(trimmed)"
        }
        return "\(prefix) · \(trimmed)"
    }

    /// Current + following programmes for guide chrome (channel column, quick-tune rails, cells).
    struct GuideNowCue: Equatable, Sendable {
        let current: EPGProgram?
        let upNext: EPGProgram?
        let then: EPGProgram?

        var nowTitle: String {
            current?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }

        func remaining(at now: Date) -> String? {
            current.map { remainingText(for: $0, at: now) }
        }

        func progress(at now: Date) -> Double? {
            current.map { IPTVGuideProgramText.progress($0, at: now) }
        }

        var upNextCaption: String? {
            HayReelLiveTVPresentation.upNextCaption(for: upNext)
        }

        var thenCaption: String? {
            HayReelLiveTVPresentation.thenCaption(for: then)
        }
    }

    static func guideNowCue(programs: [EPGProgram], at now: Date) -> GuideNowCue {
        let current = programs.first { $0.isCurrent(at: now) }
        let upNext = upNextProgram(after: current, in: programs, at: now)
        return GuideNowCue(
            current: current,
            upNext: upNext,
            then: thenProgram(after: upNext, in: programs, at: now))
    }

    static func watchHUD(channel: IPTVChannel, surface: ProgramSurface?, at now: Date) -> WatchHUD {
        watchHUD(channel: channel, programs: surface?.programs(for: channel) ?? [], at: now)
    }

    /// Lock-screen / Control Center / Siri Remote Now Playing title: prefer ON NOW programme.
    static func nowPlayingTitle(channelName: String, programTitle: String?) -> String {
        let program = programTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !program.isEmpty { return program }
        let channel = channelName.trimmingCharacters(in: .whitespacesAndNewlines)
        return channel.isEmpty ? "Live TV" : channel
    }

    /// Minimum vertical drag (points) that zaps to an adjacent channel.
    static var channelZapSwipeThreshold: Double { 56 }

    /// How long the post-zap channel card stays visible after a successful change.
    static var channelZapSettleSeconds: Double { 1.35 }

    /// Swipe up → next (+1); swipe down → previous (−1). Nil when below threshold.
    static func channelZapOffset(translationY: Double, threshold: Double = channelZapSwipeThreshold) -> Int? {
        if translationY <= -threshold { return 1 }
        if translationY >= threshold { return -1 }
        return nil
    }

    /// 0…1 progress toward a zap commit for the current drag (0 when horizontal / idle).
    static func channelZapDragProgress(
        translationY: Double,
        threshold: Double = channelZapSwipeThreshold
    ) -> Double {
        let distance = abs(translationY)
        guard threshold > 0, distance > 0 else { return 0 }
        return min(1, distance / threshold)
    }

    /// Adjacent-channel chrome shown while dragging or briefly after a zap.
    struct ChannelZapPeek: Equatable, Sendable {
        enum Direction: Equatable, Sendable {
            case previous, next
            /// Direct tune from the living-room channel-number pad (not adjacent zap).
            case number
            /// Classic last-channel / swap return (not adjacent zap).
            case last

            var eyebrow: String {
                switch self {
                case .previous: return "PREVIOUS CHANNEL"
                case .next: return "NEXT CHANNEL"
                case .number: return "CHANNEL"
                case .last: return HayReelLiveTVPresentation.lastChannelEyebrow
                }
            }

            var accessibilityVerb: String {
                switch self {
                case .previous: return "Previous channel"
                case .next: return "Next channel"
                case .number: return "Tuned channel"
                case .last: return "Last channel"
                }
            }

            init(offset: Int) {
                self = offset < 0 ? .previous : .next
            }
        }

        let direction: Direction
        let channelName: String
        let programTitle: String?
        let remaining: String?

        var subtitle: String {
            HayReelLiveTVPresentation.nowPlayingStripSubtitle(
                programTitle: programTitle, remaining: remaining)
        }

        var accessibilityLabel: String {
            "\(direction.accessibilityVerb). \(channelName). \(subtitle)"
        }
    }

    /// Peek for a committed or in-progress zap offset (−1 previous, +1 next).
    static func channelZapPeek(
        offset: Int,
        current: IPTVChannel,
        channels: [IPTVChannel],
        programs: (IPTVChannel) -> [EPGProgram],
        at now: Date
    ) -> ChannelZapPeek? {
        guard offset == -1 || offset == 1 else { return nil }
        let target: IPTVChannel?
        if offset < 0 {
            target = previousPlayableChannel(before: current, in: channels)
        } else {
            target = nextPlayableChannel(after: current, in: channels)
        }
        guard let target else { return nil }
        let cue = guideNowCue(programs: programs(target), at: now)
        return ChannelZapPeek(
            direction: ChannelZapPeek.Direction(offset: offset),
            channelName: target.name,
            programTitle: cue.nowTitle,
            remaining: cue.remaining(at: now))
    }

    /// Peek for the channel that just became active after a zap (settle card).
    static func channelZapSettledPeek(
        channel: IPTVChannel,
        programs: [EPGProgram],
        direction: ChannelZapPeek.Direction,
        at now: Date
    ) -> ChannelZapPeek {
        let cue = guideNowCue(programs: programs, at: now)
        return ChannelZapPeek(
            direction: direction,
            channelName: channel.name,
            programTitle: cue.nowTitle,
            remaining: cue.remaining(at: now))
    }

    static func failedTuneBannerTitle(channelName: String?) -> String {
        let name = channelName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if name.isEmpty { return "Couldn't play this channel" }
        return "Couldn't play \(name)"
    }

    /// Sticky NOW PLAYING chrome while browsing Live TV away from the watch cover.
    /// Shown for mini / PiP live sessions; hidden while the watch cover owns the session.
    static func showsNowPlayingStrip(
        presentation: PlaybackPresentation,
        hasLiveChannel: Bool,
        watchCoverPresented: Bool
    ) -> Bool {
        guard hasLiveChannel, !watchCoverPresented else { return false }
        switch presentation {
        case .mini, .pictureInPicture: return true
        case .inactive, .inline, .fullscreen: return false
        }
    }

    /// Eyebrow label above the channel name on the sticky strip.
    static var nowPlayingStripEyebrow: String { "NOW PLAYING" }

    /// Second line under the channel name (program + remaining, or a fallback).
    static func nowPlayingStripSubtitle(programTitle: String?, remaining: String?) -> String {
        let title = programTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !title.isEmpty {
            return nowCaption(title: title, remaining: remaining)
        }
        return remaining ?? "Live"
    }

    static func nowPlayingStripAccessibilityLabel(
        channelName: String,
        programTitle: String?,
        remaining: String?,
        upNextCaption: String? = nil,
        thenCaption: String? = nil,
        isPlaying: Bool
    ) -> String {
        let subtitle = nowPlayingStripSubtitle(programTitle: programTitle, remaining: remaining)
        let state = isPlaying ? "Playing" : "Paused"
        var parts = [nowPlayingStripEyebrow, channelName, subtitle]
        if let upNextCaption, !upNextCaption.isEmpty {
            parts.append(upNextCaption)
        }
        if let thenCaption, !thenCaption.isEmpty {
            parts.append(thenCaption)
        }
        parts.append(state)
        return parts.joined(separator: ". ")
    }

    /// Focused-channel dock under the guide grid (NOW synopsis, cues, time window).
    struct GuideFocusDetail: Equatable, Sendable {
        let channelName: String
        let channelNumber: String?
        let category: String?
        let nowTitle: String?
        let nowStatus: String?
        let synopsis: String?
        let progress: Double?
        let timeRange: String?
        let upNextCaption: String?
        let thenCaption: String?

        var hasListing: Bool { nowTitle != nil || upNextCaption != nil }

        var accessibilityLabel: String {
            var parts = [channelName]
            if let channelNumber, !channelNumber.isEmpty {
                parts.insert("Channel \(channelNumber)", at: 0)
            }
            if let category, !category.isEmpty {
                parts.append(category)
            }
            if let nowTitle, !nowTitle.isEmpty {
                let status = nowStatus.map { " · \($0)" } ?? ""
                parts.append("On now \(nowTitle)\(status)")
            } else {
                parts.append("No guide listing for this moment")
            }
            if let synopsis, !synopsis.isEmpty {
                parts.append(synopsis)
            }
            if let upNextCaption { parts.append(upNextCaption) }
            if let thenCaption { parts.append(thenCaption) }
            return parts.joined(separator: ". ")
        }
    }

    /// Eyebrow above the focused-channel dock.
    static var guideFocusDockEyebrow: String { "ON THIS CHANNEL" }

    /// Wall-clock window for a listing ("8:00 PM – 9:00 PM").
    static func guideFocusTimeRange(start: Date, end: Date) -> String {
        let startText = start.formatted(date: .omitted, time: .shortened)
        let endText = end.formatted(date: .omitted, time: .shortened)
        return "\(startText) – \(endText)"
    }

    /// Guide focus dock model for the channel currently under Siri Remote focus.
    static func guideFocusDetail(
        channel: IPTVChannel,
        programs: [EPGProgram],
        at now: Date
    ) -> GuideFocusDetail {
        let cue = guideNowCue(programs: programs, at: now)
        let category = channel.category.trimmingCharacters(in: .whitespacesAndNewlines)
        let number = channel.number?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let current = cue.current else {
            return GuideFocusDetail(
                channelName: channel.name,
                channelNumber: (number?.isEmpty == false) ? number : nil,
                category: category.isEmpty ? nil : category,
                nowTitle: nil,
                nowStatus: nil,
                synopsis: nil,
                progress: nil,
                timeRange: nil,
                upNextCaption: cue.upNextCaption,
                thenCaption: cue.thenCaption)
        }
        let synopsis = current.synopsis?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return GuideFocusDetail(
            channelName: channel.name,
            channelNumber: (number?.isEmpty == false) ? number : nil,
            category: category.isEmpty ? nil : category,
            nowTitle: current.title,
            nowStatus: IPTVGuideProgramText.status(.current, program: current, now: now),
            synopsis: (synopsis?.isEmpty == false) ? synopsis : nil,
            progress: IPTVGuideProgramText.progress(current, at: now),
            timeRange: guideFocusTimeRange(start: current.startDate, end: current.endDate),
            upNextCaption: cue.upNextCaption,
            thenCaption: cue.thenCaption)
    }

    // MARK: - Guide list mode

    /// Default living-room guide style. Grid keeps the timeline; List is focus-first rows.
    static var initialGuideMode: LiveTVGuideMode { .grid }

    /// Compact List-mode row: channel identity + NOW / Up Next / Then (no synopsis).
    struct GuideListRow: Equatable, Sendable {
        let channelName: String
        let channelNumber: String?
        let category: String?
        let nowLine: String?
        let progress: Double?
        let upNextCaption: String?
        let thenCaption: String?

        var hasListing: Bool { nowLine != nil || upNextCaption != nil }

        var accessibilityLabel: String {
            var parts: [String] = []
            if let channelNumber, !channelNumber.isEmpty {
                parts.append("Channel \(channelNumber)")
            }
            parts.append(channelName)
            if let category, !category.isEmpty {
                parts.append(category)
            }
            if let nowLine, !nowLine.isEmpty {
                parts.append("On now \(nowLine)")
            } else {
                parts.append("No guide listing for this moment")
            }
            if let upNextCaption { parts.append(upNextCaption) }
            if let thenCaption { parts.append(thenCaption) }
            return parts.joined(separator: ". ")
        }
    }

    /// List-mode guide row for a channel at `now`.
    static func guideListRow(
        channel: IPTVChannel,
        programs: [EPGProgram],
        at now: Date
    ) -> GuideListRow {
        let cue = guideNowCue(programs: programs, at: now)
        let category = channel.category.trimmingCharacters(in: .whitespacesAndNewlines)
        let number = channel.number?.trimmingCharacters(in: .whitespacesAndNewlines)
        let nowLine: String?
        if let current = cue.current {
            nowLine = nowCaption(title: current.title, remaining: cue.remaining(at: now))
        } else {
            nowLine = nil
        }
        return GuideListRow(
            channelName: channel.name,
            channelNumber: (number?.isEmpty == false) ? number : nil,
            category: category.isEmpty ? nil : category,
            nowLine: nowLine,
            progress: cue.progress(at: now),
            upNextCaption: cue.upNextCaption,
            thenCaption: cue.thenCaption)
    }

    // MARK: - Guide quick-tune rails (Favorites / Recently Watched)

    /// Eyebrow above the Favorites quick-tune rail.
    static var guideFavoritesRailEyebrow: String { "FAVORITES" }

    /// Eyebrow above the Recently Watched quick-tune rail.
    static var guideRecentsRailEyebrow: String { "RECENTLY WATCHED" }

    /// Bounded recents for the guide quick-tune rail (preserves watch order).
    static func guideRecentChannels(
        orderedIDs: [String],
        from channels: [IPTVChannel],
        limit: Int = 20
    ) -> [IPTVChannel] {
        guard limit > 0, !orderedIDs.isEmpty, !channels.isEmpty else { return [] }
        var byID: [String: IPTVChannel] = [:]
        byID.reserveCapacity(channels.count)
        for channel in channels {
            if byID[channel.id] == nil {
                byID[channel.id] = channel
            }
        }
        var seen = Set<String>()
        var result: [IPTVChannel] = []
        result.reserveCapacity(min(limit, orderedIDs.count))
        for id in orderedIDs {
            guard seen.insert(id).inserted, let channel = byID[id] else { continue }
            result.append(channel)
            if result.count >= limit { break }
        }
        return result
    }

    /// Guide rows restricted to recently watched IDs, preserving recents order.
    static func guideRecentsOnlyChannels(
        orderedIDs: [String],
        from rows: [IPTVChannel]
    ) -> [IPTVChannel] {
        guard !orderedIDs.isEmpty else { return [] }
        let allowed = Set(rows.map(\.id))
        var byID: [String: IPTVChannel] = [:]
        for channel in rows {
            if byID[channel.id] == nil {
                byID[channel.id] = channel
            }
        }
        var seen = Set<String>()
        var result: [IPTVChannel] = []
        result.reserveCapacity(min(orderedIDs.count, rows.count))
        for id in orderedIDs {
            guard allowed.contains(id), seen.insert(id).inserted, let channel = byID[id] else {
                continue
            }
            result.append(channel)
        }
        return result
    }

    /// VoiceOver label for a Favorites / Recents quick-tune card.
    static func guideQuickTuneAccessibility(
        channelName: String,
        cue: GuideNowCue,
        at now: Date,
        railEyebrow: String
    ) -> String {
        var parts = [railEyebrow, channelName]
        if let current = cue.current {
            let remaining = cue.remaining(at: now).map { " · \($0)" } ?? ""
            parts.append("On now \(current.title)\(remaining)")
        } else {
            parts.append("No guide listing for this moment")
        }
        if let upNext = cue.upNextCaption {
            parts.append(upNext)
        }
        if let then = cue.thenCaption {
            parts.append(then)
        }
        return parts.joined(separator: ". ")
    }

    // MARK: - Channels / Favorites / Search browse

    /// Eyebrow above the Channels-mode Recently Watched rail (same copy as Guide).
    static var channelsRecentsRailEyebrow: String { guideRecentsRailEyebrow }

    /// Eyebrow above Search empty-state Favorites suggestions.
    static var searchFavoritesRailEyebrow: String { guideFavoritesRailEyebrow }

    /// Eyebrow above Search empty-state Recently Watched suggestions.
    static var searchRecentsRailEyebrow: String { guideRecentsRailEyebrow }

    /// Channels / Favorites list after optional Recents-only skim (preserves recents order).
    static func channelsBrowseRows(
        baseRows: [IPTVChannel],
        orderedRecentIDs: [String],
        recentsOnly: Bool
    ) -> [IPTVChannel] {
        guard recentsOnly else { return baseRows }
        return guideRecentsOnlyChannels(orderedIDs: orderedRecentIDs, from: baseRows)
    }

    /// Compact Now / Up Next / Then lines for Channels and Search result rows.
    struct ChannelBrowseNowLines: Equatable, Sendable {
        let nowLine: String?
        let progress: Double?
        let upNextCaption: String?
        let thenCaption: String?

        var hasListing: Bool { nowLine != nil || upNextCaption != nil }
    }

    static func channelBrowseNowLines(
        programs: [EPGProgram],
        at now: Date
    ) -> ChannelBrowseNowLines {
        let cue = guideNowCue(programs: programs, at: now)
        let nowLine: String?
        if let current = cue.current {
            nowLine = nowCaption(title: current.title, remaining: cue.remaining(at: now))
        } else {
            nowLine = nil
        }
        return ChannelBrowseNowLines(
            nowLine: nowLine,
            progress: cue.progress(at: now),
            upNextCaption: cue.upNextCaption,
            thenCaption: cue.thenCaption)
    }

    // MARK: - Channel number keypad

    /// Max digits kept in the living-room channel-number buffer.
    static var channelNumberEntryMaxDigits: Int { 5 }

    /// Auto-tune delay after the last digit when the buffer resolves uniquely.
    static var channelNumberSettleSeconds: Double { 1.4 }

    /// Eyebrow / button label for living-room channel-number entry (guide + in-player).
    static var channelNumberPadTitle: String { "Ch #" }

    /// Accessibility hint when opening the pad from live playback chrome.
    static var inPlayerChannelNumberAccessibilityHint: String {
        "Enter a channel number to tune without leaving playback"
    }

    /// Result of matching a digit buffer against numbered channels.
    enum ChannelNumberMatch: Equatable, Sendable {
        case none
        case exact(IPTVChannel)
        case prefix(IPTVChannel)
        case ambiguous(Int)

        var channel: IPTVChannel? {
            switch self {
            case .exact(let channel), .prefix(let channel): return channel
            case .none, .ambiguous: return nil
            }
        }

        var isUnique: Bool {
            switch self {
            case .exact, .prefix: return true
            case .none, .ambiguous: return false
            }
        }

        var shouldAutoTune: Bool {
            if case .exact = self { return true }
            return false
        }
    }

    /// HUD model for the on-screen channel-number pad / settle preview.
    struct ChannelNumberEntry: Equatable, Sendable {
        let digits: String
        let match: ChannelNumberMatch

        var displayDigits: String {
            channelNumberDisplay(digits)
        }

        var matchedChannelName: String? {
            match.channel?.name
        }

        var statusLine: String {
            switch match {
            case .none:
                return digits.isEmpty ? "Enter a channel number" : "No channel \(displayDigits)"
            case .exact(let channel):
                let number = channel.number.map { "#\($0)" } ?? displayDigits
                return "Tune \(number) · \(channel.name)"
            case .prefix(let channel):
                let number = channel.number.map { "#\($0)" } ?? displayDigits
                return "Matching \(number) · \(channel.name)"
            case .ambiguous(let count):
                return "\(count) channels start with \(displayDigits)"
            }
        }

        var accessibilityLabel: String {
            if digits.isEmpty {
                return "Channel number entry. \(statusLine)"
            }
            return "Channel \(displayDigits). \(statusLine)"
        }
    }

    /// Keep only digits and clamp to `channelNumberEntryMaxDigits`.
    static func normalizeChannelNumberDigits(_ raw: String) -> String {
        let digits = raw.filter(\.isNumber)
        return String(digits.prefix(channelNumberEntryMaxDigits))
    }

    /// Append one digit (0–9). Ignores non-digits and overflow past the max length.
    static func appendChannelNumberDigit(buffer: String, digit: String) -> String {
        let next = normalizeChannelNumberDigits(digit)
        guard next.count == 1 else { return normalizeChannelNumberDigits(buffer) }
        return normalizeChannelNumberDigits(buffer + next)
    }

    /// Delete the trailing digit from the buffer.
    static func deleteChannelNumberDigit(buffer: String) -> String {
        let normalized = normalizeChannelNumberDigits(buffer)
        guard !normalized.isEmpty else { return "" }
        return String(normalized.dropLast())
    }

    /// Large HUD digits; placeholder when the buffer is empty.
    static func channelNumberDisplay(_ buffer: String) -> String {
        let normalized = normalizeChannelNumberDigits(buffer)
        return normalized.isEmpty ? "—" : normalized
    }

    /// Exact number match preferred; otherwise a unique digit-prefix among numbered channels.
    /// Unplayable channels (no stream) are skipped when a playable alternative matches equally.
    static func matchChannelNumber(
        _ raw: String,
        in channels: [IPTVChannel],
        preferPlayable: Bool = true
    ) -> ChannelNumberMatch {
        let digits = normalizeChannelNumberDigits(raw)
        guard !digits.isEmpty else { return .none }

        let numbered = channels.compactMap { channel -> (IPTVChannel, String)? in
            guard let number = channel.number else { return nil }
            let normalized = normalizeChannelNumberDigits(number)
            guard !normalized.isEmpty else { return nil }
            return (channel, normalized)
        }

        func prefer(_ candidates: [IPTVChannel]) -> [IPTVChannel] {
            guard preferPlayable else { return candidates }
            let playable = candidates.filter { $0.streamURL != nil }
            return playable.isEmpty ? candidates : playable
        }

        let exact = prefer(numbered.filter { $0.1 == digits }.map(\.0))
        if let channel = exact.first {
            return exact.count == 1 ? .exact(channel) : .ambiguous(exact.count)
        }

        let prefixes = prefer(numbered.filter { $0.1.hasPrefix(digits) }.map(\.0))
        if prefixes.isEmpty { return .none }
        if prefixes.count == 1, let channel = prefixes.first {
            return .prefix(channel)
        }
        return .ambiguous(prefixes.count)
    }

    static func channelNumberEntry(
        digits: String,
        in channels: [IPTVChannel],
        preferPlayable: Bool = true
    ) -> ChannelNumberEntry {
        ChannelNumberEntry(
            digits: normalizeChannelNumberDigits(digits),
            match: matchChannelNumber(digits, in: channels, preferPlayable: preferPlayable)
        )
    }

    /// Channel to tune when the entry settles (exact unique only).
    static func settledChannel(
        for digits: String,
        in channels: [IPTVChannel],
        preferPlayable: Bool = true
    ) -> IPTVChannel? {
        let match = matchChannelNumber(digits, in: channels, preferPlayable: preferPlayable)
        return match.shouldAutoTune ? match.channel : nil
    }

    // MARK: - Guide programme selection (grid cell → dock)

    /// Living-room guide cell selection: current listings tune; others open programme detail.
    static func guideCellTunesOnSelect(_ program: EPGProgram, at now: Date) -> Bool {
        IPTVGuideAction(program, at: now) == .tune
    }

    /// Focus-dock model when a specific guide programme cell is selected.
    struct GuideProgramDetail: Equatable, Sendable {
        let channelName: String
        let channelNumber: String?
        let category: String?
        let programTitle: String
        let eyebrow: String
        let statusLine: String
        let timeRange: String
        let synopsis: String?
        /// True when selecting this cell should start playback immediately.
        let tunesOnSelect: Bool

        var primaryActionTitle: String {
            tunesOnSelect ? "Watch" : "Watch Channel"
        }

        var accessibilityLabel: String {
            var parts = [eyebrow, channelName, programTitle, statusLine, timeRange]
            if let channelNumber, !channelNumber.isEmpty {
                parts.insert("Channel \(channelNumber)", at: 1)
            }
            if let category, !category.isEmpty {
                parts.append(category)
            }
            if let synopsis, !synopsis.isEmpty {
                parts.append(synopsis)
            }
            return parts.joined(separator: ". ")
        }
    }

    /// Eyebrow for a selected guide programme by airing state.
    static func guideProgramEyebrow(for state: IPTVGuideProgramState) -> String {
        switch state {
        case .past: return "EARLIER"
        case .current: return "ON NOW"
        case .upcoming: return "UPCOMING"
        }
    }

    /// Status line under the selected programme title.
    static func guideProgramStatusLine(
        for program: EPGProgram,
        state: IPTVGuideProgramState,
        at now: Date
    ) -> String {
        switch state {
        case .current:
            return IPTVGuideProgramText.status(.current, program: program, now: now)
        case .upcoming:
            return Build111LiveTVWatchDetails.startsInText(start: program.startDate, now: now)
        case .past:
            return "Ended \(program.endDate.formatted(date: .omitted, time: .shortened))"
        }
    }

    /// Guide focus dock for a tapped / focused programme cell.
    static func guideProgramDetail(
        channel: IPTVChannel,
        program: EPGProgram,
        at now: Date
    ) -> GuideProgramDetail {
        let state = IPTVGuideProgramState(program, at: now)
        let category = channel.category.trimmingCharacters(in: .whitespacesAndNewlines)
        let number = channel.number?.trimmingCharacters(in: .whitespacesAndNewlines)
        let synopsis = program.synopsis?.trimmingCharacters(in: .whitespacesAndNewlines)
        return GuideProgramDetail(
            channelName: channel.name,
            channelNumber: (number?.isEmpty == false) ? number : nil,
            category: category.isEmpty ? nil : category,
            programTitle: program.title,
            eyebrow: guideProgramEyebrow(for: state),
            statusLine: guideProgramStatusLine(for: program, state: state, at: now),
            timeRange: guideFocusTimeRange(start: program.startDate, end: program.endDate),
            synopsis: (synopsis?.isEmpty == false) ? synopsis : nil,
            tunesOnSelect: guideCellTunesOnSelect(program, at: now)
        )
    }

    // MARK: - Guide programme Remind Me (Alerts inbox)

    /// Manual Remind Me is for upcoming listings that have not started.
    static func canRemindProgramme(_ program: EPGProgram, at now: Date = .now) -> Bool {
        IPTVGuideProgramState(program, at: now) == .upcoming
            && program.startDate.timeIntervalSince(now) > 0
    }

    static func programmeReminderSourceKey(channelID: String, programID: String) -> String {
        "live-remind|\(channelID)|\(programID)"
    }

    /// Alerts action payload: `channelID|programID`.
    static func programmeReminderActionValue(channelID: String, programID: String) -> String {
        "\(channelID)|\(programID)"
    }

    static func parseProgrammeReminderActionValue(
        _ value: String
    ) -> (channelID: String, programID: String)? {
        let parts = value.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let channelID = String(parts[0]).trimmingCharacters(in: .whitespacesAndNewlines)
        let programID = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !channelID.isEmpty, !programID.isEmpty else { return nil }
        return (channelID, programID)
    }

    static var programmeRemindButtonTitle: String { "Remind Me" }

    static var programmeRemindedButtonTitle: String { "Reminder Set" }

    static var programmeClearReminderButtonTitle: String { "Clear Reminder" }

    static func programmeReminderTitle(channelName: String, programTitle: String) -> String {
        "\(channelName) · upcoming"
    }

    static func programmeReminderBody(
        channel: IPTVChannel,
        program: EPGProgram,
        at now: Date = .now
    ) -> String {
        var parts = [program.title]
        let starts = Build111LiveTVWatchDetails.startsInText(start: program.startDate, now: now)
        parts.append(starts)
        parts.append(guideFocusTimeRange(start: program.startDate, end: program.endDate))
        if let number = channel.number?.trimmingCharacters(in: .whitespacesAndNewlines),
           !number.isEmpty {
            parts.append("Ch \(number)")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - My Reminders (Live TV Home rail)

    /// Living-room due buckets for pinned programme reminders.
    enum ReminderDueState: String, Equatable, Sendable {
        case upcoming
        case startingSoon
        case due
        case expired
    }

    /// Threshold matching Sports tip-off "SOON" (< 1 hour).
    static var programmeReminderSoonSeconds: TimeInterval { 3_600 }

    static var myRemindersShelfTitle: String { "My Reminders" }

    static var myRemindersEmptySubtitle: String {
        "Remind Me on an upcoming Guide listing to pin it here."
    }

    static func myRemindersShelfSubtitle(count: Int) -> String? {
        guard count > 0 else { return nil }
        return count == 1 ? "1 pinned listing" : "\(count) pinned listings"
    }

    static func programmeReminderDueState(
        start: Date,
        end: Date,
        now: Date = .now,
        soonSeconds: TimeInterval = programmeReminderSoonSeconds
    ) -> ReminderDueState {
        if end <= now { return .expired }
        if start <= now { return .due }
        if start.timeIntervalSince(now) <= soonSeconds { return .startingSoon }
        return .upcoming
    }

    static func programmeReminderBadge(for state: ReminderDueState) -> String? {
        switch state {
        case .upcoming: return nil
        case .startingSoon: return "SOON"
        case .due: return "ON NOW"
        case .expired: return "ENDED"
        }
    }

    /// Primary card action tunes when the listing is currently airing.
    static func programmeReminderTunesOnOpen(_ state: ReminderDueState) -> Bool {
        state == .due
    }

    static func programmeReminderStatusLine(
        start: Date,
        end: Date,
        state: ReminderDueState,
        now: Date = .now
    ) -> String {
        switch state {
        case .due:
            return remainingText(end: end, at: now)
        case .expired:
            return "Ended · \(guideFocusTimeRange(start: start, end: end))"
        case .startingSoon, .upcoming:
            return Build111LiveTVWatchDetails.startsInText(start: start, now: now)
        }
    }

    /// Parse `live-remind|channelID|programID` source keys from Alerts.
    static func parseProgrammeReminderSourceKey(
        _ sourceKey: String
    ) -> (channelID: String, programID: String)? {
        let prefix = "live-remind|"
        guard sourceKey.hasPrefix(prefix) else { return nil }
        return parseProgrammeReminderActionValue(String(sourceKey.dropFirst(prefix.count)))
    }

    /// Focus card for a resolved Live TV programme reminder.
    struct ProgrammeReminderCard: Equatable, Identifiable, Sendable {
        let id: String
        let channelID: String
        let programID: String
        let channelName: String
        let channelNumber: String?
        let programTitle: String
        let statusLine: String
        let badge: String?
        let dueState: ReminderDueState
        let start: Date
        let end: Date

        var tunesOnOpen: Bool { programmeReminderTunesOnOpen(dueState) }

        var accessibilityLabel: String {
            var parts = [programTitle, channelName, statusLine]
            if let badge { parts.insert(badge, at: 0) }
            if let channelNumber { parts.append("Channel \(channelNumber)") }
            return parts.joined(separator: ", ")
        }
    }

    static func programmeReminderCard(
        sourceKey: String,
        channel: IPTVChannel,
        program: EPGProgram,
        now: Date = .now
    ) -> ProgrammeReminderCard {
        let state = programmeReminderDueState(
            start: program.startDate, end: program.endDate, now: now)
        let number = channel.number?.trimmingCharacters(in: .whitespacesAndNewlines)
        return ProgrammeReminderCard(
            id: sourceKey,
            channelID: channel.id,
            programID: program.id,
            channelName: channel.name,
            channelNumber: (number?.isEmpty == false) ? number : nil,
            programTitle: program.title,
            statusLine: programmeReminderStatusLine(
                start: program.startDate, end: program.endDate, state: state, now: now),
            badge: programmeReminderBadge(for: state),
            dueState: state,
            start: program.startDate,
            end: program.endDate
        )
    }

    /// Sort: due → starting soon → upcoming → expired, then by start time.
    static func sortedProgrammeReminderCards(
        _ cards: [ProgrammeReminderCard]
    ) -> [ProgrammeReminderCard] {
        let rank: [ReminderDueState: Int] = [
            .due: 0, .startingSoon: 1, .upcoming: 2, .expired: 3
        ]
        return cards.sorted { lhs, rhs in
            let l = rank[lhs.dueState] ?? 9
            let r = rank[rhs.dueState] ?? 9
            if l != r { return l < r }
            return lhs.start < rhs.start
        }
    }

    /// Universal Home / Top Shelf: drop ended listings so living-room rails stay actionable.
    static func livingRoomProgrammeReminderCards(
        _ cards: [ProgrammeReminderCard],
        limit: Int = 12
    ) -> [ProgrammeReminderCard] {
        Array(
            sortedProgrammeReminderCards(cards.filter { $0.dueState != .expired })
                .prefix(max(0, limit))
        )
    }

    /// Compact badge for Top Shelf tiles (nil when the listing has ended).
    static func topShelfProgrammeReminderBadge(
        for state: ReminderDueState
    ) -> String? {
        switch state {
        case .due: return "ON NOW"
        case .startingSoon: return "SOON"
        case .upcoming: return "REMIND"
        case .expired: return nil
        }
    }

    // MARK: - Guide timeline navigation

    /// Focus-first Earlier / Later step on the living-room guide.
    static var guideTimelineShiftSeconds: TimeInterval { 2 * 60 * 60 }

    /// Local hour for the Tonight preset (7:00 PM).
    static var guideTonightHour: Int { 19 }

    /// Local hour for the Tomorrow morning preset (8:00 AM).
    static var guideTomorrowMorningHour: Int { 8 }

    static var guideEarlierButtonTitle: String { "Earlier" }
    static var guideLaterButtonTitle: String { "Later" }
    static var guideTonightButtonTitle: String { "Tonight" }
    static var guideTomorrowButtonTitle: String { "Tomorrow" }

    /// Named guide window presets. `liveNow` clears any manual anchor.
    enum GuideTimelinePreset: String, CaseIterable, Identifiable, Sendable {
        case liveNow = "Now"
        case tonight = "Tonight"
        case tomorrow = "Tomorrow"

        var id: String { rawValue }
    }

    /// `nil` means the guide follows the live clock (auto-rebuild allowed).
    static func guideTimelineFollowsLiveClock(anchor: Date?) -> Bool {
        anchor == nil
    }

    /// Shift an existing (or live) anchor by a whole-hour step.
    static func guideTimelineAnchor(
        shiftingCurrent anchor: Date?,
        byHours hours: Int,
        now: Date = .now
    ) -> Date {
        let base = anchor ?? now
        return base.addingTimeInterval(TimeInterval(hours) * 3_600)
    }

    /// Resolve a named preset to a timeline anchor. `liveNow` returns nil (follow clock).
    static func guideTimelinePresetAnchor(
        _ preset: GuideTimelinePreset,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> Date? {
        switch preset {
        case .liveNow:
            return nil
        case .tonight:
            return guideClockDate(
                on: now, hour: guideTonightHour, minute: 0, calendar: calendar)
        case .tomorrow:
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now
            return guideClockDate(
                on: tomorrow, hour: guideTomorrowMorningHour, minute: 0, calendar: calendar)
        }
    }

    /// Which preset chip matches the current anchor. `nil` when Earlier/Later left a custom window.
    static func guideTimelineSelectedPreset(
        anchor: Date?,
        now: Date = .now,
        calendar: Calendar = .current,
        tolerance: TimeInterval = 30 * 60
    ) -> GuideTimelinePreset? {
        guard let anchor else { return .liveNow }
        let tonight = guideTimelinePresetAnchor(.tonight, now: now, calendar: calendar)
        let tomorrow = guideTimelinePresetAnchor(.tomorrow, now: now, calendar: calendar)
        if let tonight, abs(anchor.timeIntervalSince(tonight)) <= tolerance {
            return .tonight
        }
        if let tomorrow, abs(anchor.timeIntervalSince(tomorrow)) <= tolerance {
            return .tomorrow
        }
        return nil
    }

    /// Compact window caption under the Guide header.
    static func guideTimelineWindowCaption(
        start: Date,
        end: Date,
        followsLive: Bool,
        now: Date = .now
    ) -> String {
        if followsLive {
            return "Live · \(now.formatted(date: .omitted, time: .shortened))"
        }
        let startText = start.formatted(date: .abbreviated, time: .shortened)
        let endText = end.formatted(date: .omitted, time: .shortened)
        return "Showing \(startText) – \(endText)"
    }

    /// Accessibility label for the Earlier / Later controls.
    static func guideTimelineShiftAccessibilityLabel(hours: Int) -> String {
        if hours < 0 {
            return "Earlier, \(abs(hours)) hours"
        }
        return "Later, \(hours) hours"
    }

    private static func guideClockDate(
        on day: Date,
        hour: Int,
        minute: Int,
        calendar: Calendar
    ) -> Date {
        var components = calendar.dateComponents([.year, .month, .day], from: day)
        components.hour = hour
        components.minute = minute
        components.second = 0
        return calendar.date(from: components) ?? day
    }

    // MARK: - Last channel (swap)

    /// Focus-first Last control title on Guide / player chrome.
    static var lastChannelButtonTitle: String { "Last" }

    /// Settle / peek eyebrow when returning via Last.
    static var lastChannelEyebrow: String { "LAST CHANNEL" }

    static var lastChannelEmptyAccessibilityHint: String {
        "Unavailable until you change channels"
    }

    /// Partner id after leaving `fromID` for `toID`. Nil when there is no swap (same id / missing from).
    static func lastChannelPartnerID(
        afterTuningFrom fromID: String?,
        to toID: String
    ) -> String? {
        guard let fromID else { return nil }
        let from = fromID.trimmingCharacters(in: .whitespacesAndNewlines)
        let to = toID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !from.isEmpty, !to.isEmpty, from != to else { return nil }
        return from
    }

    /// Resolve the stored partner against the catalog, excluding the channel already on screen.
    static func lastChannelPartner(
        currentID: String?,
        partnerID: String?,
        in channels: [IPTVChannel]
    ) -> IPTVChannel? {
        guard let partnerID else { return nil }
        let partner = partnerID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !partner.isEmpty else { return nil }
        if let currentID, currentID == partner { return nil }
        return channels.first { $0.id == partner }
    }

    /// Peek card for a Last-channel return (or preview of the stored partner).
    static func lastChannelPeek(
        channel: IPTVChannel,
        programs: [EPGProgram],
        at now: Date
    ) -> ChannelZapPeek {
        channelZapSettledPeek(
            channel: channel,
            programs: programs,
            direction: .last,
            at: now
        )
    }

    static func lastChannelAccessibilityLabel(
        partnerName: String?,
        available: Bool
    ) -> String {
        guard available, let partnerName, !partnerName.isEmpty else {
            return "\(lastChannelButtonTitle). \(lastChannelEmptyAccessibilityHint)"
        }
        return "\(lastChannelButtonTitle). Return to \(partnerName)"
    }

    // MARK: - Featured hero (Live TV Home)

    /// Living-room Featured rail size (recents first, then favorites, deduped).
    static var featuredLimit: Int { 6 }

    /// Auto-advance interval while Featured stays focused and Reduce Motion is off.
    static var featuredAdvanceSeconds: TimeInterval { 7 }

    static var featuredShelfTitle: String { "Featured" }

    static var featuredShelfSubtitle: String {
        "Continue, recents, and favorites — tune from the hero"
    }

    static var featuredWelcomeTitle: String { "Your lineup starts here" }

    static var featuredWelcomeDetail: String {
        "Watch a channel or star favorites to fill Featured."
    }

    static var featuredWelcomeBrowseTitle: String { "Browse Channels" }

    static var featuredTuneButtonTitle: String { "Watch" }

    static var featuredOpenGuideButtonTitle: String { "Open Guide" }

    static var featuredFavoriteButtonTitle: String { "Favorite" }

    static var featuredUnfavoriteButtonTitle: String { "Unfavorite" }

    static func featuredFavoriteButtonTitle(isFavorite: Bool) -> String {
        isFavorite ? featuredUnfavoriteButtonTitle : featuredFavoriteButtonTitle
    }

    static func featuredFavoriteSystemImage(isFavorite: Bool) -> String {
        isFavorite ? "star.slash" : "star"
    }

    /// Living-room accessibility for the Featured Favorite control.
    static func featuredFavoriteAccessibilityLabel(
        channelName: String,
        isFavorite: Bool
    ) -> String {
        let name = channelName.trimmingCharacters(in: .whitespacesAndNewlines)
        let action = featuredFavoriteButtonTitle(isFavorite: isFavorite)
        if name.isEmpty { return action }
        return "\(action) \(name)"
    }

    /// One Featured hero page projected from a channel + current EPG.
    struct FeaturedHeroCard: Identifiable, Equatable, Sendable {
        let channel: IPTVChannel
        let currentTitle: String?
        let remaining: String?
        let nextTitle: String?
        let progress: Double?

        var id: String { channel.id }

        var channelLabel: String {
            if let number = channel.number?.trimmingCharacters(in: .whitespacesAndNewlines),
               !number.isEmpty {
                return "#\(number) · \(channel.name)"
            }
            return channel.name
        }

        var nowCaption: String? {
            guard let currentTitle, !currentTitle.isEmpty else { return nil }
            return HayReelLiveTVPresentation.nowCaption(
                title: currentTitle,
                remaining: remaining
            )
        }

        var nextCaption: String? {
            guard let nextTitle, !nextTitle.isEmpty else { return nil }
            return "Up next · \(nextTitle)"
        }

        var accessibilityLabel: String {
            featuredCardAccessibilityLabel(isFavorite: false)
        }

        /// Include favorite state so VoiceOver matches the star chrome on the hero.
        func featuredCardAccessibilityLabel(isFavorite: Bool) -> String {
            var parts = ["Featured", channelLabel]
            if isFavorite { parts.append("Favorite") }
            if let nowCaption { parts.append(nowCaption) }
            else if let nextCaption { parts.append(nextCaption) }
            else if !channel.category.isEmpty { parts.append(channel.category) }
            return parts.joined(separator: ". ")
        }
    }

    /// Recents (newest first) then favorites, playable only, capped — Build 111 selection contract.
    static func featuredChannels(
        recents: [IPTVChannel],
        favorites: [IPTVChannel],
        isPlayable: (IPTVChannel) -> Bool = { $0.streamURL != nil },
        limit: Int = featuredLimit
    ) -> [IPTVChannel] {
        let capped = max(0, limit)
        guard capped > 0 else { return [] }
        var seen = Set<String>()
        var rows: [IPTVChannel] = []
        for channel in Build111LiveTVHomeSelection.recents(from: recents) + favorites {
            guard rows.count < capped else { break }
            guard isPlayable(channel), seen.insert(channel.id).inserted else { continue }
            rows.append(channel)
        }
        return rows
    }

    /// Project Featured hero cards with ON NOW / Up next captions from the guide.
    static func featuredHeroCards(
        recents: [IPTVChannel],
        favorites: [IPTVChannel],
        programs: (IPTVChannel) -> [EPGProgram],
        now: Date = .now,
        isPlayable: (IPTVChannel) -> Bool = { $0.streamURL != nil },
        limit: Int = featuredLimit
    ) -> [FeaturedHeroCard] {
        featuredChannels(
            recents: recents,
            favorites: favorites,
            isPlayable: isPlayable,
            limit: limit
        ).map { channel in
            let schedule = programs(channel)
            let current = schedule.first {
                $0.isCurrent(at: now)
                    && !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            let next = schedule
                .filter {
                    $0.startDate > now
                        && $0.endDate > $0.startDate
                        && !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }
                .min { $0.startDate < $1.startDate }
            return FeaturedHeroCard(
                channel: channel,
                currentTitle: current?.title,
                remaining: current.map { IPTVGuideProgramText.remaining($0, at: now) },
                nextTitle: next?.title,
                progress: current.map { IPTVGuideProgramText.progress($0, at: now) }
            )
        }
    }

    /// Keep the focused Featured page when its channel remains in the rail; otherwise page 0.
    static func retainedFeaturedIndex(
        currentID: String?,
        cards: [FeaturedHeroCard]
    ) -> Int {
        guard !cards.isEmpty else { return 0 }
        guard let currentID,
              let index = cards.firstIndex(where: { $0.id == currentID })
        else { return 0 }
        return index
    }

    static func featuredNextIndex(current: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return (current + 1) % count
    }

    /// Auto-advance only with 2+ pages, Reduce Motion off, and no focused interaction pause.
    static func featuredAutoAdvanceEnabled(
        cardCount: Int,
        reduceMotion: Bool,
        isInteracting: Bool
    ) -> Bool {
        cardCount > 1 && !reduceMotion && !isInteracting
    }

    static func featuredShelfSubtitle(count: Int) -> String? {
        guard count > 0 else { return featuredWelcomeDetail }
        if count == 1 { return "1 featured channel" }
        return "\(count) featured channels"
    }

    // MARK: - Categories picker (living-room Guide / Channels)

    static var categoriesPickerTitle: String { "Categories" }

    static var allCategoriesRowTitle: String { "All Categories" }

    static var frequentCategoriesSectionTitle: String { "Frequently used" }

    static var allCategoriesSectionTitle: String { "All categories" }

    static var categoriesSearchPrompt: String { "Search categories" }

    static var categoriesDoneButtonTitle: String { "Done" }

    static var categoriesEmptySearchMessage: String {
        "No categories match that search."
    }

    /// Chip / button label: selected category name, or the generic Categories title.
    static func categoriesButtonTitle(selected: String?) -> String {
        let name = selected?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? categoriesPickerTitle : name
    }

    static func categoriesButtonSystemImage(hasSelection: Bool) -> String {
        hasSelection
            ? "line.3.horizontal.decrease.circle.fill"
            : "line.3.horizontal.decrease.circle"
    }

    /// VoiceOver for the strip control that opens the Categories picker.
    static func categoriesButtonAccessibilityLabel(selected: String?) -> String {
        let name = selected?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if name.isEmpty { return "Browse categories" }
        return "Categories, \(name) selected"
    }

    /// Rank categories by favorites held, then size, then catalog order.
    static func frequentCategoryNames(
        categories: [IPTVCategory],
        channels: [IPTVChannel],
        favoriteIDs: Set<String>,
        limit: Int = 4
    ) -> [String] {
        IPTVGuideCategoryPickerModel.frequentCategories(
            categories: categories,
            channels: channels,
            favoriteIDs: favoriteIDs,
            limit: limit
        )
    }

    /// Searchable frequent + remaining groups for the living-room Categories overlay.
    static func categoryPickerGroups(
        categoryNames: [String],
        query: String,
        frequent: [String]
    ) -> (frequent: [String], remaining: [String]) {
        let projection = IPTVGuideCategoryPickerModel.projection(
            categories: categoryNames,
            query: query,
            frequent: frequent
        )
        return (projection.frequent, projection.remaining)
    }

    /// Accessibility for a single category row in the picker.
    static func categoryRowAccessibilityLabel(
        name: String,
        channelCount: Int?,
        isSelected: Bool
    ) -> String {
        var parts = [name]
        if let channelCount, channelCount > 0 {
            parts.append(
                channelCount == 1 ? "1 channel" : "\(channelCount) channels"
            )
        }
        if isSelected { parts.append("selected") }
        return parts.joined(separator: ", ")
    }
}
