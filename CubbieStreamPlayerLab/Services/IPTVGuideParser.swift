import Foundation

// Kyro X XMLTV guide parser (Workstream A, Build 3). Original Kyro X code.
// The old parser kept the first 100,000 programmes in file order, which for a 26k-channel guide
// covers only the first few thousand channels, and only accepted a fully buffered <=50 MiB body.
// This one streams from disk, keeps a time window for channels the catalog actually has, and
// returns a partial result when the file is cut off.

struct IPTVGuideOptions: Sendable {
    var windowStart: Date
    var windowEnd: Date
    var maximumPrograms: Int
    var maximumProgramsPerChannel: Int
    var maximumSynopsisCharacters: Int
    /// nil keeps every channel. Otherwise a programme is kept when its channel id is listed, or its
    /// XMLTV display-name normalizes to one of `wantedNames` (the existing name-match fallback).
    var wantedGuideIDs: Set<String>?
    var wantedNames: Set<String> = []

    static func catalog(now: Date = .now, guideIDs: Set<String>, names: Set<String>) -> IPTVGuideOptions {
        IPTVGuideOptions(windowStart: now.addingTimeInterval(-IPTVCatalogLimits.guideWindowPast),
                         windowEnd: now.addingTimeInterval(IPTVCatalogLimits.guideWindowFuture),
                         maximumPrograms: IPTVCatalogLimits.maximumPrograms,
                         maximumProgramsPerChannel: IPTVCatalogLimits.maximumProgramsPerChannel,
                         maximumSynopsisCharacters: IPTVCatalogLimits.maximumSynopsisCharacters,
                         wantedGuideIDs: guideIDs, wantedNames: names)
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
    /// The XML ended early (cut-off download). `programs` holds what was read before the cut.
    var sourceTruncated = false
}

enum IPTVGuideMatching {
    static func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .filter { $0.isLetter || $0.isNumber }
    }
}

final class XMLTVParser: NSObject, XMLParserDelegate {
    private(set) var result = IPTVGuideResult()
    private let options: IPTVGuideOptions
    private var currentChannelID: String?
    private var currentChannelNames: [String] = []
    private var allowedByName = Set<String>()
    private var currentProgram: (channel: String, start: Date, end: Date, title: String?, synopsis: String?)?
    private var perChannel: [String: Int] = [:]
    private var seen = Set<String>()
    private var text = ""
    private var cancelled = false
    private var limitAbort = false

    init(options: IPTVGuideOptions) { self.options = options }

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
    static func parse(fileURL: URL, options: IPTVGuideOptions) throws -> IPTVGuideResult {
        guard let stream = InputStream(url: fileURL) else { throw IPTVError.invalidSource }
        let delegate = XMLTVParser(options: options)
        let parser = XMLParser(stream: stream)
        parser.delegate = delegate
        let ok = parser.parse()
        if delegate.cancelled { throw CancellationError() }
        if !ok && !delegate.limitAbort {
            // A cut-off or malformed tail still yields the programmes read so far.
            guard !delegate.result.programs.isEmpty || !delegate.result.aliases.isEmpty else {
                throw parser.parserError ?? IPTVError.unsupportedResponse
            }
            delegate.result.sourceTruncated = true
        }
        return delegate.result
    }

    private func isWanted(_ channel: String) -> Bool {
        guard let ids = options.wantedGuideIDs else { return true }
        return ids.contains(channel) || allowedByName.contains(channel)
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        text = ""
        if elementName == "channel" {
            currentChannelID = attributeDict["id"]
            currentChannelNames = []
        } else if elementName == "programme" {
            guard let channel = attributeDict["channel"],
                  let start = Self.date(attributeDict["start"]),
                  let end = Self.date(attributeDict["stop"]) else { return }
            result.programmesSeen += 1
            if result.programmesSeen.isMultiple(of: 512), Task.isCancelled {
                cancelled = true
                parser.abortParsing()
                return
            }
            guard end > options.windowStart, start < options.windowEnd else { result.droppedOutsideWindow += 1; return }
            guard isWanted(channel) else { result.droppedUnwanted += 1; return }
            guard perChannel[channel, default: 0] < options.maximumProgramsPerChannel else {
                result.droppedPerChannelCap += 1
                return
            }
            guard result.programs.count < options.maximumPrograms else {
                result.hitProgramLimit = true
                limitAbort = true
                parser.abortParsing()
                return
            }
            currentProgram = (channel, start, end, nil, nil)
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if currentProgram != nil || currentChannelID != nil { text += string }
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
            if currentProgram != nil { currentProgram?.title = text.trimmingCharacters(in: .whitespacesAndNewlines) }
        case "desc":
            if currentProgram != nil {
                let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
                currentProgram?.synopsis = value.isEmpty ? nil : String(value.prefix(options.maximumSynopsisCharacters))
            }
        case "programme":
            if let item = currentProgram {
                currentProgram = nil
                if let title = item.title, !title.isEmpty {
                    let id = "\(item.channel):\(item.start.timeIntervalSince1970)"
                    if seen.insert(id).inserted {
                        perChannel[item.channel, default: 0] += 1
                        result.programs.append(EPGProgram(id: id, channelID: item.channel, title: title,
                                                          startDate: item.start, endDate: item.end,
                                                          synopsis: item.synopsis))
                    }
                }
            }
        case "channel":
            if let id = currentChannelID,
               currentChannelNames.contains(where: { options.wantedNames.contains(IPTVGuideMatching.normalize($0)) }) {
                allowedByName.insert(id)
            }
            currentChannelID = nil
            currentChannelNames = []
        default: break
        }
        text = ""
    }

    /// `yyyyMMdd[HHmm[ss]][ ±hhmm]`. Parsed by hand: building a `DateFormatter` per timestamp
    /// dominated import time for large guides.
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
        guard let year = digits(4), let month = digits(2), let day = digits(2),
              (1...12).contains(month), (1...31).contains(day) else { return nil }
        let hour = digits(2) ?? 0
        let minute = digits(2) ?? 0
        let second = digits(2) ?? 0
        guard hour < 24, minute < 60, second <= 60 else { return nil }
        while index < bytes.count, bytes[index] == 0x20 { index += 1 }
        var offset = 0
        if index < bytes.count {
            let sign: Int
            switch bytes[index] {
            case 0x2B: sign = 1
            case 0x2D: sign = -1
            default: return nil
            }
            index += 1
            guard let offsetHours = digits(2), let offsetMinutes = digits(2), offsetMinutes < 60 else { return nil }
            offset = sign * (offsetHours * 3600 + offsetMinutes * 60)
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
