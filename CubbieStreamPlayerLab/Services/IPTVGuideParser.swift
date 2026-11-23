import Foundation

// Kyro X XMLTV guide parser (Workstream A, Build 3; repaired in Build 4 "IPTV EPG repair"). Original Kyro X code.
// The old parser kept the first 100,000 programmes in file order, which for a 26k-channel guide
// covers only the first few thousand channels, and only accepted a fully buffered <=50 MiB body.
// This one streams from disk, keeps a time window for channels the catalog actually has, and
// returns a partial result when the file is cut off.
//
// Build 4 changes (see docs/build4-epg-repair.md): guide IDs are compared by a trimmed, case-folded
// key (an Xtream `epg_channel_id` of "News.US" now matches an XMLTV `<channel id="news.us">`);
// timestamps with a literal UTC/GMT/Z suffix or a short offset are read instead of silently dropped;
// the parse reports what it saw (feed channels, matched channels, time range, root element) so an
// empty result can be explained; and a feed whose root element is not <tv> (an HTML or JSON error
// page that happens to be well-formed) is rejected instead of being reported as an empty guide.

struct IPTVGuideOptions: Sendable {
    var windowStart: Date
    var windowEnd: Date
    var maximumPrograms: Int
    var maximumProgramsPerChannel: Int
    var maximumSynopsisCharacters: Int
    /// nil keeps every channel. Otherwise a programme is kept when its channel id (compared through
    /// `IPTVGuideMatching.key`) is listed, or its XMLTV display-name normalizes to one of `wantedNames`.
    var wantedGuideIDs: Set<String>?
    var wantedNames: Set<String> = []
    /// The instant the window is centred on. With it set, hitting `maximumPrograms` narrows the window
    /// through `shrinkSteps` (dropping the far past and far future of every channel) instead of
    /// stopping the parse, so channels late in the file still get their current and next programmes.
    var focus: Date?
    var shrinkSteps: [(past: TimeInterval, future: TimeInterval)] = []

    static func catalog(now: Date = .now, guideIDs: Set<String>, names: Set<String>) -> IPTVGuideOptions {
        IPTVGuideOptions(windowStart: now.addingTimeInterval(-IPTVCatalogLimits.guideWindowPast),
                         windowEnd: now.addingTimeInterval(IPTVCatalogLimits.guideWindowFuture),
                         maximumPrograms: IPTVCatalogLimits.maximumPrograms,
                         maximumProgramsPerChannel: IPTVCatalogLimits.maximumProgramsPerChannel,
                         maximumSynopsisCharacters: IPTVCatalogLimits.maximumSynopsisCharacters,
                         wantedGuideIDs: guideIDs, wantedNames: names,
                         focus: now, shrinkSteps: IPTVCatalogLimits.guideShrinkSteps)
    }
}

struct IPTVGuideResult: Sendable {
    var programs: [EPGProgram] = []
    var aliases: [String: String] = [:]
    var programmesSeen = 0
    var droppedOutsideWindow = 0
    var droppedUnwanted = 0
    var droppedPerChannelCap = 0
    var hitProgramLimit = false
    /// The XML ended early or broke (cut-off download, illegal character). `programs` holds what was
    /// read before that point.
    var sourceTruncated = false
    /// 1-based line of the XML syntax error that ended the parse early, when there was one.
    var syntaxErrorLine: Int?
    var rootElement: String?
    /// The window was narrowed because the programme budget filled up; `keptWindowFuture` is the
    /// look-ahead (seconds) that every kept channel still has.
    var windowShrunk = false
    var keptWindowFuture: TimeInterval?
    /// `<channel>` entries the feed declares, and how many of them are wanted (by id or by name).
    var feedChannelCount = 0
    var matchedFeedChannelCount = 0
    /// Distinct wanted channels that actually received at least one programme.
    var keptChannelCount = 0
    /// `<programme>` elements whose start/stop could not be read.
    var droppedUnreadableTimes = 0
    /// Range of every readable programme seen, wanted or not (explains an empty window).
    var earliestProgrammeStart: Date?
    var latestProgrammeEnd: Date?
    /// Filled in by `IPTVGuideImporter`.
    var wasCompressed = false
    var repairedCharacters = 0
    var usedRepairedCopy = false
}

enum IPTVGuideMatching {
    /// Letters and digits only, case and diacritics folded. Used for display-name matching.
    static func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .filter { $0.isLetter || $0.isNumber }
    }

    /// The comparison key for an XMLTV / `epg_channel_id` / `tvg-id` value: trimmed and case-folded,
    /// nil when blank. Punctuation is kept ("a&e.us" and "ae.us" are different channels).
    static func key(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return trimmed.lowercased()
    }

    private static let qualityTags: Set<String> = ["hd", "fhd", "uhd", "sd", "4k", "8k", "hevc", "h265", "h264",
                                                   "raw", "hq", "lq", "50fps", "60fps", "fps"]

    /// Name keys worth trying for one channel name: the plain normalization first, then the name
    /// without a leading country marker ("US|", "[UK]", "FR:") and without quality tags ("HD", "4K").
    /// Provider channel names routinely carry both while the XMLTV display-name does not.
    static func nameKeys(for name: String) -> [String] {
        let plain = normalize(name)
        var keys: [String] = []
        if !plain.isEmpty { keys.append(plain) }
        let stripped = normalize(strippedName(name))
        if !stripped.isEmpty, stripped != plain { keys.append(stripped) }
        return keys
    }

    static func strippedName(_ name: String) -> String {
        var text = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // Bracketed groups anywhere: "(Backup)", "[RAW]".
        while let open = text.firstIndex(where: { $0 == "(" || $0 == "[" }),
              let close = text[open...].firstIndex(where: { $0 == ")" || $0 == "]" }) {
            // A leading "[US]" is a country marker, handled below; remove only non-leading groups here.
            if open == text.startIndex { break }
            text.removeSubrange(open...close)
        }
        // Leading country marker: "US| ", "|FR| ", "[UK] ", "UK: ", "DE - ".
        var scalars = Substring(text)
        while let first = scalars.first, "|:[( ".contains(first) { scalars = scalars.dropFirst() }
        if let separator = scalars.firstIndex(where: { "|:])-".contains($0) }),
           scalars.distance(from: scalars.startIndex, to: separator) <= 4 {
            let head = scalars[..<separator].filter { !$0.isWhitespace }
            let isMarker = (head.count == 2 && head.allSatisfy { $0.isUppercase && $0.isLetter })
                || ["USA", "GBR", "CAN", "AUS", "UKI"].contains(String(head))
            if isMarker {
                scalars = scalars[scalars.index(after: separator)...]
                while let first = scalars.first, "|:]) -".contains(first) { scalars = scalars.dropFirst() }
            }
        }
        var tokens = scalars.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        while let last = tokens.last, qualityTags.contains(last.lowercased()) { tokens.removeLast() }
        return tokens.joined(separator: " ")
    }
}

final class XMLTVParser: NSObject, XMLParserDelegate {
    private(set) var result = IPTVGuideResult()
    private let options: IPTVGuideOptions
    private let wantedKeys: Set<String>?
    private var currentChannelID: String?
    private var currentChannelNames: [String] = []
    private var allowedByName = Set<String>()
    private var currentProgram: (channel: String, key: String, start: Date, end: Date, title: String?, synopsis: String?)?
    private var perChannel: [String: Int] = [:]
    private var seen = Set<String>()
    /// Raw programme channel id -> its comparison key and whether it is wanted. A 26k-channel feed
    /// repeats each id thousands of times; this keeps lowercasing out of the per-programme path.
    private var keyCache: [String: (key: String, wanted: Bool)] = [:]
    private var text = ""
    private var cancelled = false
    private var limitAbort = false
    private var windowStart: Date
    private var windowEnd: Date
    private var shrinkIndex = 0
    private var rejectedRoot = false
    private var depthZeroSeen = false
    private var elementCount = 0

    init(options: IPTVGuideOptions) {
        self.options = options
        windowStart = options.windowStart
        windowEnd = options.windowEnd
        wantedKeys = options.wantedGuideIDs.map { Set($0.compactMap(IPTVGuideMatching.key)) }
    }

    var programs: [EPGProgram] { result.programs }
    var aliases: [String: String] { result.aliases }

    /// Legacy in-memory entry point: no window, no channel filter, first `limit` programmes.
    static func parse(data: Data, limit: Int) throws -> (programs: [EPGProgram], aliases: [String: String]) {
        let options = IPTVGuideOptions(windowStart: .distantPast, windowEnd: .distantFuture, maximumPrograms: limit,
                                       maximumProgramsPerChannel: Int.max, maximumSynopsisCharacters: Int.max,
                                       wantedGuideIDs: nil)
        let delegate = XMLTVParser(options: options)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() || delegate.limitAbort else { throw parser.parserError ?? IPTVError.invalidSource }
        return (delegate.result.programs, delegate.result.aliases)
    }

    /// Streams `fileURL` through libxml2's incremental reader (memory is bounded by the kept window).
    ///
    /// - Throws: `IPTVGuideFeedError.emptyBody`, `.notXMLTV` (root element is not `<tv>`),
    ///   `.malformed(line:)` when nothing usable precedes a syntax error, `CancellationError`.
    ///   A syntax error after usable data returns that data with `sourceTruncated` and `syntaxErrorLine`.
    static func parse(fileURL: URL, options: IPTVGuideOptions) throws -> IPTVGuideResult {
        let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size > 0 else { throw IPTVGuideFeedError.emptyBody }
        guard let stream = InputStream(url: fileURL) else { throw IPTVError.invalidSource }
        let delegate = XMLTVParser(options: options)
        let parser = XMLParser(stream: stream)
        parser.delegate = delegate
        parser.shouldResolveExternalEntities = false
        let ok = parser.parse()
        if delegate.cancelled { throw CancellationError() }
        if delegate.rejectedRoot { throw IPTVGuideFeedError.notXMLTV(delegate.result.rootElement ?? "unknown") }
        delegate.finish()
        if !ok && !delegate.limitAbort {
            // A cut-off or malformed tail still yields the programmes read so far.
            guard !delegate.result.programs.isEmpty || !delegate.result.aliases.isEmpty else {
                throw IPTVGuideFeedError.malformed(line: parser.lineNumber)
            }
            delegate.result.sourceTruncated = true
            delegate.result.syntaxErrorLine = parser.lineNumber
        }
        return delegate.result
    }

    private func finish() {
        result.keptChannelCount = perChannel.count
        if result.windowShrunk { result.keptWindowFuture = windowEnd.timeIntervalSince(options.focus ?? windowStart) }
    }

    /// Narrows the window one step and drops kept programmes that fall outside it. False when no
    /// step is left (or the options carry none), which is the old hard limit.
    private func shrinkWindow() -> Bool {
        guard let focus = options.focus, shrinkIndex < options.shrinkSteps.count else { return false }
        let step = options.shrinkSteps[shrinkIndex]
        shrinkIndex += 1
        let newStart = max(windowStart, focus.addingTimeInterval(-step.past))
        let newEnd = min(windowEnd, focus.addingTimeInterval(step.future))
        guard newStart > windowStart || newEnd < windowEnd else { return shrinkIndex < options.shrinkSteps.count ? shrinkWindow() : false }
        windowStart = newStart
        windowEnd = newEnd
        result.windowShrunk = true
        var kept: [EPGProgram] = []
        kept.reserveCapacity(result.programs.count)
        for program in result.programs {
            if program.endDate > windowStart, program.startDate < windowEnd { kept.append(program); continue }
            if let key = keyCache[program.channelID]?.key, let count = perChannel[key] {
                if count <= 1 { perChannel[key] = nil } else { perChannel[key] = count - 1 }
            }
            result.droppedOutsideWindow += 1
        }
        result.programs = kept
        return true
    }

    private func isWanted(rawChannel: String) -> (key: String, wanted: Bool) {
        if let cached = keyCache[rawChannel] { return cached }
        let key = IPTVGuideMatching.key(rawChannel) ?? rawChannel
        let wanted = wantedKeys.map { $0.contains(key) } ?? true || allowedByName.contains(key)
        // Only cache a positive answer: a by-name match can still appear after this programme's
        // <channel> if a feed orders its elements loosely.
        let entry = (key: key, wanted: wanted)
        if wanted || wantedKeys == nil { keyCache[rawChannel] = entry }
        return entry
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        text = ""
        elementCount += 1
        if !depthZeroSeen {
            depthZeroSeen = true
            result.rootElement = elementName
            if elementName != "tv" {
                rejectedRoot = true
                parser.abortParsing()
                return
            }
        }
        if elementCount.isMultiple(of: 512), Task.isCancelled {
            cancelled = true
            parser.abortParsing()
            return
        }
        if elementName == "channel" {
            currentChannelID = attributeDict["id"]
            currentChannelNames = []
            result.feedChannelCount += 1
        } else if elementName == "programme" {
            guard let channel = attributeDict["channel"] else { return }
            guard let start = Self.date(attributeDict["start"]),
                  let end = Self.date(attributeDict["stop"] ?? attributeDict["end"]) else {
                result.droppedUnreadableTimes += 1
                return
            }
            result.programmesSeen += 1
            if result.earliestProgrammeStart.map({ start < $0 }) ?? true { result.earliestProgrammeStart = start }
            if result.latestProgrammeEnd.map({ end > $0 }) ?? true { result.latestProgrammeEnd = end }
            guard end > windowStart, start < windowEnd else { result.droppedOutsideWindow += 1; return }
            let resolved = isWanted(rawChannel: channel)
            guard resolved.wanted else { result.droppedUnwanted += 1; return }
            guard perChannel[resolved.key, default: 0] < options.maximumProgramsPerChannel else {
                result.droppedPerChannelCap += 1
                return
            }
            while result.programs.count >= options.maximumPrograms {
                guard shrinkWindow() else {
                    result.hitProgramLimit = true
                    limitAbort = true
                    parser.abortParsing()
                    return
                }
                guard end > windowStart, start < windowEnd else { result.droppedOutsideWindow += 1; return }
            }
            currentProgram = (channel, resolved.key, start, end, nil, nil)
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if currentProgram != nil || currentChannelID != nil { text += string }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if currentProgram != nil || currentChannelID != nil, let value = String(data: CDATABlock, encoding: .utf8) {
            text += value
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        switch elementName {
        case "display-name":
            if let id = currentChannelID {
                let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if result.aliases[id] == nil { result.aliases[id] = value }
                currentChannelNames.append(value)
            }
        case "title":
            if currentProgram != nil, currentProgram?.title == nil {
                currentProgram?.title = text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        case "desc":
            if currentProgram != nil, currentProgram?.synopsis == nil {
                let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
                currentProgram?.synopsis = value.isEmpty ? nil : String(value.prefix(options.maximumSynopsisCharacters))
            }
        case "programme":
            if let item = currentProgram {
                currentProgram = nil
                if let title = item.title, !title.isEmpty {
                    let id = "\(item.channel):\(item.start.timeIntervalSince1970)"
                    if seen.insert(id).inserted {
                        perChannel[item.key, default: 0] += 1
                        result.programs.append(EPGProgram(id: id, channelID: item.channel, title: title,
                                                          startDate: item.start, endDate: item.end,
                                                          synopsis: item.synopsis))
                    }
                }
            }
        case "channel":
            if let id = currentChannelID {
                let key = IPTVGuideMatching.key(id) ?? id
                var matched = wantedKeys.map { $0.contains(key) } ?? true
                if currentChannelNames.contains(where: { name in
                    IPTVGuideMatching.nameKeys(for: name).contains { options.wantedNames.contains($0) }
                }) {
                    allowedByName.insert(key)
                    matched = true
                }
                if matched { result.matchedFeedChannelCount += 1 }
            }
            currentChannelID = nil
            currentChannelNames = []
        default: break
        }
        text = ""
    }

    /// `yyyyMMdd[HHmm[ss]][ ±hh[[:]mm] | Z | UTC | GMT]`. Parsed by hand: building a `DateFormatter`
    /// per timestamp dominated import time for large guides. A missing zone is UTC.
    static func date(_ value: String?) -> Date? {
        guard let value else { return nil }
        let bytes = Array(value.utf8)
        var index = 0
        func digits(_ count: Int) -> Int? {
            guard index + count <= bytes.count else { return nil }
            var number = 0
            for byte in bytes[index..<index + count] {
                guard (48...57).contains(byte) else { return nil }
                number = number * 10 + Int(byte - 48)
            }
            index += count
            return number
        }
        while index < bytes.count, bytes[index] == 0x20 { index += 1 }
        guard let year = digits(4), let month = digits(2), let day = digits(2),
              (1...12).contains(month), (1...31).contains(day) else { return nil }
        let hour = digits(2) ?? 0
        let minute = digits(2) ?? 0
        let second = digits(2) ?? 0
        guard hour < 24, minute < 60, second <= 60 else { return nil }
        while index < bytes.count, bytes[index] == 0x20 { index += 1 }
        var offset = 0
        if index < bytes.count {
            switch bytes[index] {
            case 0x2B, 0x2D:
                let sign = bytes[index] == 0x2B ? 1 : -1
                index += 1
                guard let offsetHours = digits(2), offsetHours < 24 else { return nil }
                if index < bytes.count, bytes[index] == 0x3A { index += 1 }
                let offsetMinutes = digits(2) ?? 0
                guard offsetMinutes < 60 else { return nil }
                offset = sign * (offsetHours * 3600 + offsetMinutes * 60)
            case 0x5A, 0x7A: // Z
                index += 1
            case 0x55, 0x75, 0x47, 0x67: // UTC, GMT
                let word = String(decoding: bytes[index...], as: UTF8.self).uppercased()
                guard word == "UTC" || word == "GMT" else { return nil }
                index = bytes.count
            default: return nil
            }
        }
        // Days since 1970-01-01 for a proleptic Gregorian date (Howard Hinnant's algorithm).
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yearOfEra = y - era * 400
        let dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        let days = era * 146_097 + dayOfEra - 719_468
        return Date(timeIntervalSince1970: TimeInterval(days * 86_400 + hour * 3600 + minute * 60 + second - offset))
    }
}
