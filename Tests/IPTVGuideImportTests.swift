import Compression
import Foundation

// Build 4 "IPTV EPG repair" fixture tests. Each scenario reproduces a way a real Xtream/XMLTV guide
// import used to end in "Program guide unavailable" / "No guide information" (a silently empty,
// reported-as-ready guide) and proves the repaired behaviour. Host-side fixtures only: none of these
// results are a physical-device or live-provider observation.

// MARK: - Harness

nonisolated(unsafe) private var failures: [String] = []

private func check(_ condition: @autoclosure () throws -> Bool, _ message: String) {
    do {
        if try !condition() { failures.append(message); print("FAIL: \(message)") }
    } catch {
        failures.append("\(message) (threw \(error))"); print("FAIL: \(message) (threw \(error))")
    }
}

private final class MemoryStore: SessionStorage {
    var values: [String: String] = [:]
    func save(_ value: String, account: String) throws { values[account] = value }
    func read(account: String) -> String? { values[account] }
    func delete(account: String) { values[account] = nil }
}

/// Canned responses with headers and an optional delivery delay, so a slow `xmltv.php` can be simulated.
private final class StubProtocol: URLProtocol, @unchecked Sendable {
    struct Route {
        var status = 200
        var headers: [String: String] = [:]
        var body = Data()
        var delay: TimeInterval = 0
    }
    nonisolated(unsafe) static var routes: [String: Route] = [:]
    nonisolated(unsafe) static var hits: [String: Int] = [:]
    private let lock = NSLock()
    private var stopped = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let key = url.path + "?" + (url.query ?? "")
        Self.hits[url.path, default: 0] += 1
        // Exact route, else the longest route that prefixes the request (the account route prefixes every API call).
        let route = Self.routes[key] ?? Self.routes.filter { key.hasPrefix($0.key) }.max { $0.key.count < $1.key.count }?.value ?? Route(status: 404)
        let deliver = { [self] in
            lock.lock(); let skip = stopped; lock.unlock()
            guard !skip else { return }
            let response = HTTPURLResponse(url: url, statusCode: route.status, httpVersion: nil, headerFields: route.headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: route.body)
            client?.urlProtocolDidFinishLoading(self)
        }
        if route.delay > 0 { DispatchQueue.global().asyncAfter(deadline: .now() + route.delay, execute: deliver) } else { deliver() }
    }
    override func stopLoading() { lock.lock(); stopped = true; lock.unlock() }
}

@MainActor private func waitUntil(_ timeout: Double = 8, _ condition: () -> Bool) async throws {
    var waited = 0.0
    while !condition(), waited < timeout { try await Task.sleep(for: .milliseconds(10)); waited += 0.01 }
}

private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func stamp(_ date: Date, offsetSeconds: Int = 0, spaced: Bool = true) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(secondsFromGMT: 0); f.dateFormat = "yyyyMMddHHmmss"
    let sign = offsetSeconds < 0 ? "-" : "+"
    let magnitude = abs(offsetSeconds)
    let zone = String(format: "%@%02d%02d", sign, magnitude / 3600, magnitude % 3600 / 60)
    return f.string(from: date.addingTimeInterval(TimeInterval(offsetSeconds))) + (spaced ? " " : "") + zone
}

private struct Show { var channel: String; var from: Double; var to: Double; var title: String }

private func xmltv(channels: [(id: String, name: String)], shows: [Show], at base: Date = .now,
                   offsetSeconds: Int = 0) -> String {
    var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!DOCTYPE tv SYSTEM \"xmltv.dtd\">\n<tv generator-info-name=\"fixture\">\n"
    for channel in channels { xml += "<channel id=\"\(channel.id)\"><display-name>\(channel.name)</display-name></channel>\n" }
    for show in shows {
        xml += "<programme start=\"\(stamp(base.addingTimeInterval(show.from * 3600), offsetSeconds: offsetSeconds))\" "
            + "stop=\"\(stamp(base.addingTimeInterval(show.to * 3600), offsetSeconds: offsetSeconds))\" channel=\"\(show.channel)\">"
            + "<title lang=\"en\">\(show.title)</title><desc>About \(show.title)</desc></programme>\n"
    }
    return xml + "</tv>\n"
}

/// Single-member gzip built with Compression (raw deflate) plus the RFC 1952 header and trailer.
private func gzip(_ data: Data) -> Data {
    var out = Data([0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 3])
    let capacity = data.count + data.count / 8 + 1024
    var buffer = [UInt8](repeating: 0, count: capacity)
    let size = data.withUnsafeBytes { raw in
        compression_encode_buffer(&buffer, capacity, raw.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB)
    }
    out.append(contentsOf: buffer[0..<size])
    var crc: UInt32 = 0xFFFF_FFFF
    for byte in data {
        crc ^= UInt32(byte)
        for _ in 0..<8 { crc = crc & 1 != 0 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1 }
    }
    crc ^= 0xFFFF_FFFF
    withUnsafeBytes(of: crc.littleEndian) { out.append(contentsOf: $0) }
    withUnsafeBytes(of: UInt32(truncatingIfNeeded: data.count).littleEndian) { out.append(contentsOf: $0) }
    return out
}

/// `printf '<?xml ...><tv>...</tv>' | gzip -9 -n` output from the system gzip, to prove interoperability.
private let systemGzipFixture = "H4sIAAAAAAACA1WPTQ6CMBCF95yi6dZgC2xcDGVhonujB2hgxCb9S6kEOb0lEIOzeJnkmzfzBprJaDJiGJSzNS2OnBK0reuU7Wv6uF/yE21EBnEU0L6ktaiJ6mraz8eIQ6QCOjV4LT+5lQbFdVaenNc5YH8I2OYX4IPrgzQGyRBliDUtecV5wYui5KnIYVGaoPM7Vu3ZtmsfJKqoUdxQatIvMZ5qiu+AwFYA7Hc29emf7AtIj9BD/AAAAA=="

private func scratch(_ name: String) -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("IPTVGuideImport-\(name)-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func write(_ data: Data, to dir: URL, name: String = "guide.bin") -> URL {
    let url = dir.appendingPathComponent(name)
    try? data.write(to: url)
    return url
}

private func options(ids: Set<String>?, names: Set<String> = [], window: Bool = true) -> IPTVGuideOptions {
    if window { return .catalog(now: now, guideIDs: ids ?? [], names: names) }
    return IPTVGuideOptions(windowStart: .distantPast, windowEnd: .distantFuture, maximumPrograms: 10_000,
                            maximumProgramsPerChannel: 1_000, maximumSynopsisCharacters: 280, wantedGuideIDs: ids,
                            wantedNames: names)
}

// MARK: - Entry

@main
struct IPTVGuideImportTests {
    @MainActor static func main() async throws {
        matchingKeys()
        timestamps()
        parserDiagnostics()
        try gzipDecoding()
        try sanitizer()
        try await importerOnFiles()
        try adaptiveWindow()
        outcomesAndFailures()
        try await serviceScenarios()
        try await slowAndCancelled()
        if failures.isEmpty { print("IPTV guide import tests passed") } else {
            print("\(failures.count) FAILED"); exit(1)
        }
    }

    // MARK: Matching keys

    static func matchingKeys() {
        check(IPTVGuideMatching.key("  News.US \n") == "news.us", "ids are trimmed and case-folded")
        check(IPTVGuideMatching.key("   ") == nil && IPTVGuideMatching.key(nil) == nil, "blank id has no key")
        check(IPTVGuideMatching.key("A&E.us") != IPTVGuideMatching.key("AE.us"), "punctuation is significant")
        for (raw, expected) in [("US| ESPN HD", "espn"), ("|FR| TF1 FHD", "tf1"), ("[UK] BBC One 4K", "bbcone"), ("DE: Das Erste", "daserste"),
                                ("CNN International (Backup)", "cnninternational"), ("Sky Sports Main Event UHD", "skysportsmainevent"),
                                ("NBA TV", "nbatv")] {
            check(IPTVGuideMatching.nameKeys(for: raw).contains(expected), "\(raw) -> \(IPTVGuideMatching.nameKeys(for: raw)) should contain \(expected)")
        }
        check(IPTVGuideMatching.nameKeys(for: "NBA TV").count == 1, "a 3-letter brand is not a country marker")
    }

    // MARK: Timestamps and timezones

    static func timestamps() {
        let utc = XMLTVParser.date("20261016120000 +0000")
        check(utc != nil, "plain UTC parses")
        check(XMLTVParser.date("20261016120000 UTC") == utc, "literal UTC suffix")
        check(XMLTVParser.date("20261016120000 GMT") == utc, "literal GMT suffix")
        check(XMLTVParser.date("20261016120000Z") == utc && XMLTVParser.date("20261016120000 Z") == utc, "Z suffix")
        check(XMLTVParser.date("20261016120000+0000") == utc, "offset without a space")
        check(XMLTVParser.date("20261016170000 +0500") == utc, "+0500 is five hours ahead of UTC")
        check(XMLTVParser.date("20261016070000 -0500") == utc, "-0500 is five hours behind UTC")
        check(XMLTVParser.date("20261016173000 +05:30") == utc, "+05:30 with a colon")
        check(XMLTVParser.date("20261016170000 +05") == utc, "two-digit offset")
        check(XMLTVParser.date("20261016120000") == utc, "no zone means UTC")
        check(XMLTVParser.date("  20261016120000 +0000") == utc, "leading spaces")
        check(XMLTVParser.date("20261016120000 PST") == nil, "unknown zone names are rejected, not guessed")
        check(XMLTVParser.date("garbage") == nil, "garbage")
        // The window filter is applied to the instant, so an offset cannot push every programme out of it.
        for offset in [-8 * 3600, 0, 5 * 3600 + 1800, 14 * 3600] {
            let local = stamp(now, offsetSeconds: offset)
            check(XMLTVParser.date(local) == now, "\(local) is the same instant as the reference time")
        }
    }

    // MARK: Parser diagnostics

    static func parserDiagnostics() {
        let dir = scratch("parser"); defer { try? FileManager.default.removeItem(at: dir) }
        let feed = xmltv(channels: [("News.US", "News Live"), ("sport.uk", "Sport"), ("other", "Other")],
                         shows: [Show(channel: "News.US", from: -1, to: 1, title: "Now"), Show(channel: "NEWS.us", from: 1, to: 2, title: "Later"),
                                 Show(channel: "other", from: 0, to: 1, title: "Unwanted"), Show(channel: "sport.uk", from: -40, to: -39, title: "Old")],
                         at: now)
        let file = write(Data(feed.utf8), to: dir)
        do {
            let result = try XMLTVParser.parse(fileURL: file, options: options(ids: ["news.us"]))
            check(result.programs.map(\.title) == ["Now", "Later"], "case-insensitive id match keeps both spellings: \(result.programs.map(\.title))")
            check(result.feedChannelCount == 3 && result.matchedFeedChannelCount == 1 && result.keptChannelCount == 1, "channel counters")
            check(result.programmesSeen == 4 && result.droppedUnwanted == 1 && result.droppedOutsideWindow == 1, "programme counters")
            check(result.rootElement == "tv", "root element recorded")
            check(result.latestProgrammeEnd == now.addingTimeInterval(2 * 3600) && result.earliestProgrammeStart == now.addingTimeInterval(-40 * 3600),
                  "programme range recorded for empty-window diagnosis")
        } catch { check(false, "parse threw \(error)") }

        // An Xtream epg_channel_id with stray case/whitespace, matched against a differently cased feed.
        let wanted = options(ids: [" NEWS.US "])
        check((try? XMLTVParser.parse(fileURL: file, options: wanted))?.programs.count == 2, "wanted ids are compared by key too")

        // A name match: the XMLTV display-name has no country marker or quality tag.
        let byName = options(ids: [], names: Set(IPTVGuideMatching.nameKeys(for: "US| Sport HD")))
        check((try? XMLTVParser.parse(fileURL: file, options: byName))?.keptChannelCount == 0, "old programme is outside the window")
        let byNameFeed = xmltv(channels: [("zz", "Sport")], shows: [Show(channel: "zz", from: 0, to: 1, title: "Match")], at: now)
        check((try? XMLTVParser.parse(fileURL: write(Data(byNameFeed.utf8), to: dir, name: "n.xml"), options: byName))?.programs.map(\.title) == ["Match"],
              "channel name match ignores country marker and quality tag")

        // CDATA titles and multiple <title> elements (first wins).
        let cdata = #"<tv><channel id="c"><display-name>C</display-name></channel><programme start="\#(stamp(now))" stop="\#(stamp(now.addingTimeInterval(3600)))" channel="c"><title><![CDATA[Tom & Jerry]]></title><title lang="fr">Autre</title></programme></tv>"#
        check((try? XMLTVParser.parse(fileURL: write(Data(cdata.utf8), to: dir, name: "c.xml"), options: options(ids: ["c"])))?.programs.first?.title == "Tom & Jerry", "CDATA title")

        // Not a guide: a well-formed web page or JSON must not look like an empty guide.
        for (body, kind) in [("<html><body>Please log in</body></html>", "html"), (#"{"user_info":{"auth":0}}"#, "JSON")] {
            let page = write(Data(body.utf8), to: dir, name: "page.xml")
            do { _ = try XMLTVParser.parse(fileURL: page, options: options(ids: ["c"])); check(false, "\(kind) body must throw") }
            catch let error as IPTVGuideFeedError {
                if kind == "html" { check(error == .notXMLTV("html"), "html root: \(error)") } else { check({ if case .malformed = error { return true }; return false }(), "json: \(error)") }
            } catch { check(false, "unexpected \(error)") }
        }
        do { _ = try XMLTVParser.parse(fileURL: write(Data(), to: dir, name: "empty.xml"), options: options(ids: nil)); check(false, "empty body must throw") }
        catch { check((error as? IPTVGuideFeedError) == .emptyBody, "empty body: \(error)") }
    }

    // MARK: gzip

    static func gzipDecoding() throws {
        let dir = scratch("gzip"); defer { try? FileManager.default.removeItem(at: dir) }
        let real = Data(base64Encoded: systemGzipFixture)!
        let realFile = write(real, to: dir, name: "system.gz")
        check(try IPTVGuideContainer.sniff(fileURL: realFile) == .gzip, "gzip magic is recognised")
        var plain = Data()
        let report = try IPTVGzipStream.decode(fileURL: realFile, maximumOutputBytes: 1 << 20) { plain.append(Data(buffer: $0)) }
        let text = String(decoding: plain, as: UTF8.self)
        check(text.hasPrefix("<?xml") && text.contains("Real gzip fixture") && !report.truncated, "system gzip output decodes: \(text.prefix(40))")

        // Multi-chunk round trip: 3 MB of XML is far larger than the 256 KiB read and write chunks.
        var big = "<tv>"
        for index in 0..<30_000 { big += "<programme start=\"20300101000000 +0000\" stop=\"20300101010000 +0000\" channel=\"c\(index % 50)\"><title>Show number \(index)</title></programme>\n" }
        big += "</tv>"
        let bigFile = write(gzip(Data(big.utf8)), to: dir, name: "big.gz")
        var out = Data()
        _ = try IPTVGzipStream.decode(fileURL: bigFile, maximumOutputBytes: 64 << 20) { out.append(Data(buffer: $0)) }
        check(out == Data(big.utf8), "multi-chunk gzip round trip is byte-exact (\(out.count) vs \(big.utf8.count))")

        // Expansion bound and truncation.
        do { _ = try IPTVGzipStream.decode(fileURL: bigFile, maximumOutputBytes: 1024) { _ in }; check(false, "expansion cap") }
        catch { check((error as? IPTVGuideFeedError) == .expandedTooLarge(limitBytes: 1024), "expansion cap error: \(error)") }
        let cut = write(gzip(Data(big.utf8)).prefix(40_000), to: dir, name: "cut.gz")
        var partial = Data()
        let cutReport = try IPTVGzipStream.decode(fileURL: cut, maximumOutputBytes: 64 << 20) { partial.append(Data(buffer: $0)) }
        check(cutReport.truncated && partial.count > 0 && big.utf8.starts(with: partial), "a cut-off archive yields its decoded prefix")
        do { _ = try IPTVGzipStream.decode(fileURL: write(Data([0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 3, 0xFF, 0xFF, 0xFF, 0xFF]), to: dir, name: "bad.gz"),
                                           maximumOutputBytes: 1 << 20) { _ in }; check(false, "corrupt deflate stream") }
        catch { check((error as? IPTVGuideFeedError) == .corruptCompressed, "corrupt archive: \(error)") }
        check(IPTVGuideContainer.sniff([0x50, 0x4B, 3, 4]) == .unsupported("zip") && IPTVGuideContainer.sniff([0x42, 0x5A, 0x68, 0x39]) == .unsupported("bzip2")
              && IPTVGuideContainer.sniff([0xFD, 0x37, 0x7A, 0x58, 0x5A, 0]) == .unsupported("xz") && IPTVGuideContainer.sniff(Array("<?xml".utf8)) == .plain, "container sniffing")
    }

    // MARK: sanitizer

    private static func sanitize(_ input: Data, chunk: Int, maximum: Int64 = 64 << 20) throws -> (String, Int) {
        let (data, repaired) = try sanitizeData(input, chunk: chunk, maximum: maximum)
        return (String(decoding: data, as: UTF8.self), repaired)
    }

    private static func sanitizeData(_ input: Data, chunk: Int, maximum: Int64 = 64 << 20) throws -> (Data, Int) {
        var output = Data()
        let sanitizer = IPTVXMLSanitizer(maximumOutputBytes: maximum) { output.append(contentsOf: $0) }
        var offset = 0
        while offset < input.count {
            let end = min(input.count, offset + chunk)
            try input[offset..<end].withUnsafeBytes { try sanitizer.feed($0.bindMemory(to: UInt8.self), isFinal: false) }
            offset = end
        }
        try sanitizer.feed(UnsafeBufferPointer(start: nil, count: 0), isFinal: true)
        return (output, sanitizer.repairedCharacters)
    }

    static func sanitizer() throws {
        var dirty = Data([0xEF, 0xBB, 0xBF]) + Data("\n\n  ".utf8)
        dirty += Data("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!DOCTYPE tv SYSTEM \"xmltv.dtd\">\n<tv>\n".utf8)
        dirty += Data("<channel id=\"A&E.us\"><display-name>A&E &amp; Friends &nbsp;HD</display-name></channel>\n".utf8)
        dirty += Data("<!-- a < b & c -->\n<programme start=\"20300101000000 +0000\" stop=\"20300101010000 +0000\" channel=\"A&E.us\">".utf8)
        dirty += Data("<title>Caf\u{E9} \u{1}del\u{8} \u{B}</title><desc>x < y &#1; &#x41; &#0; &unknown; <![CDATA[raw & <b>]]></desc>".utf8)
        dirty += Data([0x3C, 0x62, 0x3E, 0xFF, 0xC3, 0x28, 0xE2, 0x82, 0x3C, 0x2F, 0x62, 0x3E]) // <b> FF, C3 28, E2 82 truncated, </b>
        dirty += Data("</programme>\n</tv>\n".utf8)
        let (whole, repaired) = try sanitize(dirty, chunk: dirty.count)
        check(whole.hasPrefix("<?xml"), "BOM and blank lines before the declaration are removed")
        check(whole.contains("channel id=\"A&amp;E.us\"") && whole.contains("A&amp;E &amp; Friends &amp;nbsp;HD"), "bare & in attributes and text is escaped; valid &amp; is kept: \(whole)")
        check(whole.contains("<!-- a < b & c -->"), "comment content is untouched")
        check(whole.contains("Caf\u{E9} del "), "control characters are dropped, UTF-8 kept: \(whole)")
        check(whole.contains("x &lt; y") && whole.contains("&#x41;") && !whole.contains("&#1;") && !whole.contains("&#0;"), "stray < escaped, valid reference kept, forbidden references dropped")
        check(whole.contains("&amp;unknown;"), "undefined named references become literal text")
        check(whole.contains("<![CDATA[raw & <b>]]>"), "CDATA is copied verbatim")
        check(whole.contains("\u{FFFD}"), "invalid UTF-8 is replaced")
        check(repaired >= 8, "repairs are counted (\(repaired))")
        // The output is what the strict parser needs.
        let dir = scratch("sanitizer"); defer { try? FileManager.default.removeItem(at: dir) }
        let rawFile = write(dirty, to: dir, name: "dirty.xml")
        var strictFailed = false
        do { _ = try XMLTVParser.parse(fileURL: rawFile, options: options(ids: nil, window: false)) } catch { strictFailed = true }
        check(strictFailed, "the unrepaired fixture really does break the strict parser")
        let fixedFile = write(Data(whole.utf8), to: dir, name: "fixed.xml")
        let fixed = try XMLTVParser.parse(fileURL: fixedFile, options: options(ids: nil, window: false))
        check(fixed.programs.count == 1 && fixed.programs[0].title.hasPrefix("Caf"), "repaired fixture parses")

        // Chunk boundaries never change the result, even one byte at a time.
        for chunk in [1, 2, 3, 7, 11, 64] {
            let (pieces, _) = try sanitize(dirty, chunk: chunk)
            check(pieces == whole, "chunk size \(chunk) gives the same output")
        }
        // A declared non-UTF-8 encoding is not UTF-8 validated.
        let latin = Data("<?xml version=\"1.0\" encoding=\"ISO-8859-1\"?><tv><title>".utf8) + Data([0xE9]) + Data("</title></tv>".utf8)
        check(try sanitizeData(latin, chunk: 5).0.contains(0xE9), "ISO-8859-1 bytes pass through")
        // Not XML at all.
        do { _ = try sanitize(Data("{\"a\":1}".utf8), chunk: 3); check(false, "JSON") } catch { check((error as? IPTVGuideFeedError) == .notXMLTV("JSON"), "json is rejected: \(error)") }
        do { _ = try sanitize(Data(repeating: 0x3C, count: 50) + Data("&".utf8), chunk: 10, maximum: 10); check(false, "output cap") }
        catch { check((error as? IPTVGuideFeedError) == .expandedTooLarge(limitBytes: 10), "output cap: \(error)") }
    }

    // MARK: importer on files

    static func importerOnFiles() async throws {
        let dir = scratch("importer"); defer { try? FileManager.default.removeItem(at: dir) }
        let work = dir.appendingPathComponent("work")
        let channels = [(id: "News.US", name: "News Live"), (id: "sport.uk", name: "Sport")]
        let shows = [Show(channel: "News.US", from: -1, to: 1, title: "Now"), Show(channel: "sport.uk", from: 0, to: 2, title: "Match"),
                     Show(channel: "News.US", from: 1, to: 2, title: "Next")]
        let clean = xmltv(channels: channels, shows: shows, at: now)
        let wanted = options(ids: ["news.us", "sport.uk"])
        func run(_ data: Data, name: String = "g.bin") throws -> IPTVGuideResult {
            try IPTVGuideImporter.run(file: write(data, to: dir, name: name), options: wanted, workDirectory: work, maximumExpandedBytes: 64 << 20)
        }

        let direct = try run(Data(clean.utf8))
        check(direct.programs.count == 3 && !direct.usedRepairedCopy && !direct.wasCompressed, "a clean feed takes the fast path")

        let gz = try run(gzip(Data(clean.utf8)))
        check(gz.programs.count == 3 && gz.wasCompressed && gz.usedRepairedCopy, "a gzipped feed (no Content-Encoding) is decompressed")
        check(try run(Data(base64Encoded: systemGzipFixture)!, name: "sys.gz").feedChannelCount == 1, "system gzip file")

        // Illegal characters / bare ampersands in the middle of a feed no longer cost the rest of it.
        var broken = xmltv(channels: channels, shows: shows, at: now)
        broken = broken.replacingOccurrences(of: "About Match", with: "About \u{1}Match \u{B}& co")
        let repaired = try run(Data(broken.utf8))
        check(repaired.programs.count == 3 && repaired.usedRepairedCopy && !repaired.sourceTruncated && repaired.repairedCharacters >= 3,
              "a control character and a bare & mid-feed: kept \(repaired.programs.count) of 3, repaired \(repaired.repairedCharacters)")
        // ...whereas the strict parser alone stops at the first one.
        let strict = try? XMLTVParser.parse(fileURL: write(Data(broken.utf8), to: dir, name: "strict.xml"), options: wanted)
        check((strict?.programs.count ?? 0) < 3, "unrepaired, the strict parser loses programmes (\(strict?.programs.count ?? -1) of 3)")

        // The error sits in the channel list, before any programme: used to be a silent empty guide.
        let early = clean.replacingOccurrences(of: "<display-name>News Live", with: "<display-name>News \u{2} & Live")
        check(try run(Data(early.utf8)).programs.count == 3, "an error in the channel list does not empty the guide")

        // Leading junk before the declaration.
        check(try run(Data(("\u{FEFF}\n\n" + clean).utf8)).programs.count == 3, "BOM and blank lines before <?xml")

        // Truncated plain XML: partial, flagged.
        let cut = try run(Data(clean.dropLast(120).utf8))
        check(cut.sourceTruncated && cut.programs.count >= 1, "cut-off feed keeps what was read and is flagged")

        let rejected: [(String, Data, IPTVGuideFeedError)] = [("html", Data("<html><body>Login</body></html>".utf8), IPTVGuideFeedError.notXMLTV("html")),
                                       ("empty", Data(), .emptyBody), ("zip", Data([0x50, 0x4B, 3, 4, 0, 0]), .unsupportedCompression("zip"))]
        for (name, data, expected) in rejected {
            do { _ = try run(data, name: name); check(false, "\(name) must throw") }
            catch { check((error as? IPTVGuideFeedError) == expected, "\(name): \(error)") }
        }
        do { _ = try run(Data("plain text, not xml".utf8)); check(false, "text must throw") }
        catch { check((error as? IPTVGuideFeedError) == .notXMLTV("text"), "text body: \(error)") }
        check((try? FileManager.default.contentsOfDirectory(atPath: work.path))?.isEmpty ?? true, "repair copies are deleted")

        // Cancellation: a cancelled task stops a repair mid-file.
        let task = Task.detached { () -> Bool in
            withUnsafeCurrentTask { $0?.cancel() }
            do { _ = try IPTVGuideImporter.run(file: write(gzip(Data(clean.utf8)), to: dir, name: "c.gz"), options: wanted, workDirectory: work, maximumExpandedBytes: 1 << 20); return false }
            catch is CancellationError { return true } catch { return false }
        }
        let cancelledImport = await task.value
        check(cancelledImport, "a cancelled import throws CancellationError")
    }

    // MARK: adaptive window (large guides)

    /// A guide with more programmes than the budget used to be cut off in file order: the channels
    /// listed first got everything, the rest got nothing, and nothing said so.
    static func adaptiveWindow() throws {
        let dir = scratch("adaptive"); defer { try? FileManager.default.removeItem(at: dir) }
        let channelCount = 400
        var xml = "<tv>"
        for c in 0..<channelCount { xml += "<channel id=\"ch\(c)\"><display-name>Channel \(c)</display-name></channel>" }
        for c in 0..<channelCount {
            for slot in -6..<34 {
                xml += "<programme start=\"\(stamp(now.addingTimeInterval(Double(slot) * 3600)))\" stop=\"\(stamp(now.addingTimeInterval(Double(slot + 1) * 3600)))\" channel=\"ch\(c)\"><title>P\(c)/\(slot)</title></programme>"
            }
        }
        xml += "</tv>"
        let file = write(Data(xml.utf8), to: dir, name: "adaptive.xml")
        var tight = IPTVGuideOptions.catalog(now: now, guideIDs: Set((0..<channelCount).map { "ch\($0)" }), names: [])
        tight.maximumPrograms = 4_000
        let result = try XMLTVParser.parse(fileURL: file, options: tight)
        check(result.windowShrunk && !result.hitProgramLimit, "a budget overflow narrows the window instead of stopping (shrunk \(result.windowShrunk), limit \(result.hitProgramLimit))")
        check(result.keptChannelCount == channelCount, "every channel keeps listings: \(result.keptChannelCount) of \(channelCount)")
        check(result.programs.count <= 4_000, "the budget is respected: \(result.programs.count)")
        let airing = Set(result.programs.filter { $0.isCurrent(at: now) }.map(\.channelID))
        check(airing.count == channelCount, "every channel has its current programme: \(airing.count)")
        check((result.keptWindowFuture ?? 0) >= 4 * 3600 && (result.keptWindowFuture ?? 0) <= 24 * 3600, "the kept look-ahead is reported: \(String(describing: result.keptWindowFuture))")
        check(result.programs.allSatisfy { $0.endDate > now.addingTimeInterval(-3 * 3600) && $0.startDate < now.addingTimeInterval(24 * 3600) },
              "programmes outside the narrowed window are dropped")
        let status = IPTVGuideOutcome.status(for: result, channelCount: channelCount, now: now)
        check(status.state == .ready, "a narrowed but complete guide is ready")
        // A budget even the narrowest window cannot meet is still reported as a limit.
        var starved = tight; starved.maximumPrograms = 100
        let capped = try XMLTVParser.parse(fileURL: file, options: starved)
        check(capped.hitProgramLimit && capped.programs.count <= 100, "an impossible budget is reported as a limit")
        check(IPTVGuideOutcome.status(for: capped, channelCount: channelCount, now: now).state == .partial, "limit reached is partial")
    }

    // MARK: outcomes and failure messages

    static func outcomesAndFailures() {
        var result = IPTVGuideResult()
        result.feedChannelCount = 12
        result.programmesSeen = 500
        result.droppedUnwanted = 500
        let unmatched = IPTVGuideOutcome.status(for: result, channelCount: 3, now: now)
        check(unmatched.state == .failed && unmatched.reason == .noChannelsMatched && unmatched.message?.contains("12 channels") == true
              && unmatched.message?.contains("3 channels") == true, "zero matched channels: \(unmatched.message ?? "")")
        result.droppedUnwanted = 0; result.droppedOutsideWindow = 500; result.latestProgrammeEnd = now.addingTimeInterval(-72 * 3600)
        check(IPTVGuideOutcome.status(for: result, channelCount: 3, now: now).reason == .emptyWindow, "all programmes outside the window")
        result.programmesSeen = 0; result.droppedOutsideWindow = 0; result.droppedUnreadableTimes = 40
        check(IPTVGuideOutcome.status(for: result, channelCount: 3, now: now).reason == .unreadableTimes, "unreadable times")
        result.droppedUnreadableTimes = 0
        check(IPTVGuideOutcome.status(for: result, channelCount: 3, now: now).reason == .noProgrammes, "no programmes")
        result.programs = [EPGProgram(id: "a", channelID: "c", title: "T", startDate: now, endDate: now.addingTimeInterval(60), synopsis: nil)]
        result.programmesSeen = 1; result.keptChannelCount = 1
        check(IPTVGuideOutcome.status(for: result, channelCount: 3, now: now).state == .ready, "kept programmes are ready")
        result.hitProgramLimit = true
        check(IPTVGuideOutcome.status(for: result, channelCount: 3, now: now).reason == .limitReached
              && IPTVGuideOutcome.status(for: result, channelCount: 3, now: now).state == .partial, "limit reached is partial")
        result.hitProgramLimit = false; result.sourceTruncated = true; result.syntaxErrorLine = 12_345
        check(IPTVGuideOutcome.status(for: result, channelCount: 3, now: now).message?.contains("12345") == true, "damaged guide names the line")

        let secretURL = "http://panel.example.test/xmltv.php?username=us3rName&password=s3cr3tPass"
        let secretError = NSError(domain: "Fixture", code: 7, userInfo: [NSLocalizedDescriptionKey: "failed \(secretURL)"])
        let cases: [(Error, IPTVGuideStatus.Reason)] = [
            (IPTVError.requestFailed(403), .http), (IPTVError.requestFailed(404), .http), (IPTVError.requestFailed(503), .http),
            (URLError(.timedOut), .timeout), (URLError(.notConnectedToInternet), .network), (URLError(.cannotFindHost), .network),
            (URLError(.secureConnectionFailed), .network), (CancellationError(), .cancelled),
            (IPTVGuideFeedError.notXMLTV("html"), .notXMLTV), (IPTVGuideFeedError.malformed(line: 9), .malformedXML),
            (IPTVGuideFeedError.unsupportedCompression("zip"), .unsupportedCompression), (IPTVGuideFeedError.corruptCompressed, .corruptArchive),
            (IPTVError.sourceExceedsLimit(what: "program guide", limitBytes: 10 << 20, observedBytes: 20 << 20), .tooLarge), (secretError, .unknown),
        ]
        for (error, reason) in cases {
            let status = IPTVGuideFailure.status(for: error, now: now)
            check(status.state == .failed && status.reason == reason, "\(error) -> \(status.reason)")
            let message = status.message ?? ""
            check(!message.contains("s3cr3tPass") && !message.contains("us3rName") && !message.contains("://") && !message.isEmpty,
                  "failure message is sanitized and non-empty: \(message)")
        }
        check(IPTVGuideFailure.status(for: IPTVError.requestFailed(404)).httpStatus == 404, "http status is kept as a number")
        check(IPTVGuideFailure.status(for: IPTVError.requestFailed(403)).message?.contains("403") == true, "http status is in the message")
        check(IPTVRequestPolicy.guideRequest(for: URL(string: "http://h.test/xmltv.php")!).timeoutInterval == IPTVRequestPolicy.guideTimeoutInterval
              && IPTVRequestPolicy.guideTimeoutInterval > IPTVRequestPolicy.timeoutInterval && IPTVRequestPolicy.guideTimeoutInterval <= 300,
              "guide requests wait longer than playlists but still finitely")
        var fresh = IPTVGuideStatus(state: .ready, programmeCount: 5); fresh.updatedAt = now
        check(fresh.isFresh(now: now.addingTimeInterval(3600)) && !fresh.isFresh(now: now.addingTimeInterval(7 * 3600)), "freshness window")
    }

    // MARK: service scenarios

    private static let user = "us3rName", password = "s3cr3tPass"
    private static var api: String { "/player_api.php?username=\(user)&password=\(password)" }

    nonisolated(unsafe) private static var session = URLSession.shared
    /// Shared so a second `IPTVService` on the same defaults/cache can read the provider's credentials.
    nonisolated(unsafe) private static var keychain = MemoryStore()

    @MainActor private static func makeService(streams: String, guide: StubProtocol.Route, suite: String, cache: URL,
                                               defaults: UserDefaults) -> IPTVService {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        session = URLSession(configuration: config)
        keychain = MemoryStore()
        StubProtocol.hits = [:]
        StubProtocol.routes = [
            api: .init(body: Data(#"{"user_info":{"auth":1,"status":"Active"}}"#.utf8)),
            api + "&action=get_live_categories": .init(body: Data(#"[{"category_id":7,"category_name":"News"}]"#.utf8)),
            api + "&action=get_live_streams": .init(body: Data(streams.utf8)),
            api + "&action=get_vod_streams": .init(body: Data("[]".utf8)),
            api + "&action=get_series": .init(body: Data("[]".utf8)),
            "/xmltv.php": guide,
        ]
        return IPTVService(keychain: keychain, session: session, defaults: defaults,
                           cacheDirectory: cache, retryDelays: [])
    }

    private static let streams = #"[{"num":1,"name":"News Live","stream_id":101,"epg_channel_id":"News.US","category_id":7},"#
        + #"{"num":2,"name":"US| ESPN HD","stream_id":102,"epg_channel_id":"","category_id":7},"#
        + #"{"num":3,"name":"Nothing On","stream_id":103,"epg_channel_id":"missing.id","category_id":7}]"#

    @MainActor static func serviceScenarios() async throws {
        let suite = "IPTVGuideImport-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let cache = scratch("service"); defer { try? FileManager.default.removeItem(at: cache) }
        let stalePrefix = "S-"

        // 1. Case-different ids, a name-only channel and gzip with no Content-Encoding, all in one import.
        let feed = xmltv(channels: [("news.us", "News Live"), ("espn.zz", "ESPN")],
                         shows: [Show(channel: "news.us", from: -1, to: 1, title: "Now on News"), Show(channel: "news.us", from: 1, to: 2, title: "Next on News"),
                                 Show(channel: "espn.zz", from: -1, to: 1, title: "Sports Now")], at: .now, offsetSeconds: 5 * 3600)
        let service = makeService(streams: streams, guide: .init(headers: ["Content-Type": "application/gzip"], body: gzip(Data(feed.utf8))),
                                  suite: suite, cache: cache, defaults: defaults)
        try await service.addXtream(name: "Panel", serverURL: "http://panel.example.test", username: user, password: password)
        try await waitUntil { service.importProgress?.guide != .loading && service.importProgress?.guide != .waiting }
        check(service.importProgress?.guide == .ready && service.guideStatus(for: service.providers[0].id)?.state == .ready,
              "gzip + case-different id + name fallback imports: \(String(describing: service.importProgress)) \(String(describing: service.guideStatuses))")
        let channels = service.visibleChannels
        check(service.currentProgram(for: channels[0])?.title == "Now on News", "News.US matches news.us")
        check(service.currentProgram(for: channels[1])?.title == "Sports Now", "an Xtream channel with no epg id matches by cleaned name")
        check(service.currentProgram(for: channels[2]) == nil, "a channel the guide does not cover stays empty")
        check(service.programs(for: channels[0]).map(\.title) == ["Now on News", "Next on News"], "schedule is ordered and bounded")
        check(service.guideStatus(for: service.providers[0].id)?.matchedChannelCount == 2, "matched channel count recorded")
        let provider = service.providers[0].id
        let revision = service.guideRevision

        // 2. Refresh after import: the same ids with different content still reach the grid (new revision).
        let changed = feed.replacingOccurrences(of: "Now on News", with: "Now on News Again")
        StubProtocol.routes["/xmltv.php"] = .init(body: Data(changed.utf8))
        await service.importGuide(providerID: provider)
        check(service.guideRevision != revision && service.currentProgram(for: channels[0])?.title == "Now on News Again",
              "a re-import with identical ids/counts is visible (revision \(revision) -> \(service.guideRevision))")

        // 3. Failures are specific, persisted, and never wipe the guide that works.
        for (route, reason, fragment) in [
            (StubProtocol.Route(status: 403), IPTVGuideStatus.Reason.http, "403"),
            (StubProtocol.Route(status: 404), .http, "404"),
            (StubProtocol.Route(body: Data("<html><body>Login</body></html>".utf8)), .notXMLTV, "web page"),
            (StubProtocol.Route(body: Data(#"{"user_info":{"auth":0}}"#.utf8)), .notXMLTV, "data error"),
            (StubProtocol.Route(body: Data()), .emptyBody, "empty"),
            (StubProtocol.Route(body: Data(xmltv(channels: [("other.a", "Other")], shows: [Show(channel: "other.a", from: 0, to: 1, title: "X")], at: .now).utf8)), .noChannelsMatched, "none match"),
            (StubProtocol.Route(body: Data(xmltv(channels: [("news.us", "News")], shows: [Show(channel: "news.us", from: -400, to: -399, title: "Old")], at: .now).utf8)), .emptyWindow, "out of date"),
        ] {
            StubProtocol.routes["/xmltv.php"] = route
            let status = await service.importGuide(providerID: provider)
            check(status.state == .failed && status.reason == reason && status.message?.contains(fragment) == true,
                  "\(reason): \(status.state) \(status.reason) \(status.message ?? "nil")")
            check(service.guideStatus(for: provider) == status && service.importProgress?.guide == .failed
                  && service.importProgress?.guideMessage == status.message, "failure reaches the status and the setup card")
            check(service.currentProgram(for: channels[0])?.title == "Now on News Again", "a failed import keeps the previous guide (\(reason))")
            check(!(status.message ?? "").contains(password) && !(status.message ?? "").contains(user), "no credentials in \(reason) message")
            let notice = IPTVGuideNotice.resolve(errorMessage: nil, catalogNotice: nil, status: status, hasGuide: service.hasGuide(for: provider), isGuideLoading: false)
            check(notice?.offersRetry == true && notice?.offersRefresh == true && notice?.text.hasSuffix("Showing the previous guide.") == true, "notice for \(reason)")
        }

        // 4. Retry works: the guide recovers, the status clears.
        StubProtocol.routes["/xmltv.php"] = .init(body: Data(feed.utf8))
        service.retryImportStage(providerID: provider, guide: true)
        try await waitUntil { service.guideStatus(for: provider)?.state == .ready }
        check(service.guideStatus(for: provider)?.state == .ready && service.importProgress?.guide == .ready, "Retry recovers a failed guide")

        // 5. Persistence and reload: a new service instance sees the guide and the status.
        try await Task.sleep(for: .milliseconds(300))
        let reloaded = IPTVService(keychain: MemoryStore(), defaults: defaults, cacheDirectory: cache)
        try await waitUntil { !reloaded.programs.isEmpty }
        check(reloaded.guideStatus(for: provider)?.state == .ready, "status is persisted")
        check(!reloaded.programs.isEmpty && reloaded.currentProgram(for: channels[0]) != nil, "guide is reloaded from the cache and matches channels")
        check(reloaded.programs.allSatisfy { $0.endDate > Date.now.addingTimeInterval(-6 * 3600) }, "stale programmes are pruned on load")

        // 6. An import interrupted by a relaunch is reported, not forgotten.
        var saved = (try? JSONDecoder().decode([UUID: IPTVGuideStatus].self, from: defaults.data(forKey: "iptv.guideStatus.v1") ?? Data())) ?? [:]
        saved[provider] = .importing()
        defaults.set(try JSONEncoder().encode(saved), forKey: "iptv.guideStatus.v1")
        let interrupted = IPTVService(keychain: MemoryStore(), defaults: defaults, cacheDirectory: cache)
        check(interrupted.guideStatus(for: provider)?.reason == .interrupted && interrupted.guideStatus(for: provider)?.state == .failed, "an interrupted import is reported after relaunch")

        // 7. Removing the provider removes its guide state.
        service.removeProvider(id: provider)
        check(service.guideStatus(for: provider) == nil && service.programs.isEmpty && !service.hasGuide(for: provider), "removal clears guide data and status")
        _ = stalePrefix
    }

    @MainActor static func slowAndCancelled() async throws {
        let suite = "IPTVGuideImportSlow-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let cache = scratch("slow"); defer { try? FileManager.default.removeItem(at: cache) }
        let feed = xmltv(channels: [("news.us", "News Live")], shows: [Show(channel: "news.us", from: -1, to: 1, title: "Slow Show")], at: .now)
        let service = makeService(streams: streams, guide: .init(body: Data(feed.utf8)), suite: suite, cache: cache, defaults: defaults)
        try await service.addXtream(name: "Panel", serverURL: "http://panel.example.test", username: user, password: password)
        try await waitUntil { service.importProgress?.guide == .ready }
        let provider = service.providers[0].id
        let channel = service.visibleChannels[0]

        // Structured-concurrency cancellation: the screen's task is cancelled mid-import, the import is not.
        StubProtocol.routes["/xmltv.php"] = .init(body: Data(feed.replacingOccurrences(of: "Slow Show", with: "Survived").utf8), delay: 0.6)
        StubProtocol.hits = [:]
        let viewTask = Task { @MainActor in await service.importGuide(providerID: provider) }
        try await waitUntil { service.guideStatus(for: provider)?.state == .importing }
        check(service.guideStatus(for: provider)?.state == .importing, "the import reports itself while it runs")
        viewTask.cancel()
        // A second caller joins the running import instead of starting another download.
        let joined = await service.importGuide(providerID: provider)
        check(joined.state == .ready && StubProtocol.hits["/xmltv.php"] == 1, "single flight: one download for two callers (\(StubProtocol.hits["/xmltv.php"] ?? 0))")
        check(service.currentProgram(for: channel)?.title == "Survived", "cancelling the caller (the Guide's .task) does not cancel the import")

        // ensureGuide, part 1: a fresh cached guide that reaches well into the future is not re-downloaded.
        let longFeed = xmltv(channels: [("news.us", "News Live")], shows: [Show(channel: "news.us", from: -1, to: 20, title: "Long")], at: .now)
        StubProtocol.routes["/xmltv.php"] = .init(body: Data(longFeed.utf8))
        await service.importGuide(providerID: provider)
        try await Task.sleep(for: .milliseconds(400))
        let cached = IPTVService(keychain: Self.keychain, session: Self.session, defaults: defaults, cacheDirectory: cache, retryDelays: [])
        try await waitUntil { !cached.channels.isEmpty && !cached.programs.isEmpty }
        StubProtocol.hits = [:]
        cached.ensureGuide(providerID: provider)
        try await Task.sleep(for: .milliseconds(200))
        check(StubProtocol.hits["/xmltv.php"] == nil, "a fresh cached guide is not re-downloaded on open")

        // ensureGuide, part 2: with no guide at all, one automatic attempt per session, then Retry/Refresh only.
        for file in (try? FileManager.default.contentsOfDirectory(atPath: cache.path)) ?? [] where file.hasPrefix("guide-") {
            try? FileManager.default.removeItem(at: cache.appendingPathComponent(file))
        }
        StubProtocol.routes["/xmltv.php"] = .init(status: 404)
        let bare = IPTVService(keychain: Self.keychain, session: Self.session, defaults: defaults, cacheDirectory: cache, retryDelays: [])
        try await waitUntil { !bare.channels.isEmpty }
        check(bare.programs.isEmpty && bare.guideStatus(for: provider)?.state != .importing, "no guide cached")
        bare.ensureGuide(providerID: provider)
        try await waitUntil { bare.guideStatus(for: provider)?.reason == .http }
        check(StubProtocol.hits["/xmltv.php"] == 1 && bare.guideStatus(for: provider)?.httpStatus == 404, "a missing guide is fetched automatically; the 404 is recorded (hits \(StubProtocol.hits["/xmltv.php"] ?? 0), \(String(describing: bare.guideStatus(for: provider))))")
        bare.ensureGuide(providerID: provider)
        try await Task.sleep(for: .milliseconds(200))
        check(StubProtocol.hits["/xmltv.php"] == 1, "automatic attempts happen once per session")
        StubProtocol.routes["/xmltv.php"] = .init(body: Data(longFeed.utf8))
        let manual = await bare.importGuide(providerID: provider)
        check(manual.state == .ready && bare.currentProgram(for: bare.visibleChannels[0])?.title == "Long", "Retry after the automatic attempt works")

        // Provider removal during an import cancels it quietly.
        StubProtocol.routes["/xmltv.php"] = .init(body: Data(feed.utf8), delay: 1.0)
        let doomed = Task { @MainActor in await service.importGuide(providerID: provider) }
        try await waitUntil { service.guideStatus(for: provider)?.state == .importing }
        service.removeProvider(id: provider)
        let outcome = await doomed.value
        check(outcome.state == .notLoaded && service.guideStatus(for: provider) == nil && service.programs.isEmpty,
              "removing the provider mid-import leaves no status behind: \(outcome.state)")

        // Xtream per-channel guide fallback when XMLTV has nothing for the channel.
        let suite2 = "IPTVGuideShort-\(UUID().uuidString)"
        let defaults2 = UserDefaults(suiteName: suite2)!
        defer { defaults2.removePersistentDomain(forName: suite2) }
        let cache2 = scratch("short"); defer { try? FileManager.default.removeItem(at: cache2) }
        let empty = xmltv(channels: [("zzz", "Zzz")], shows: [], at: .now)
        let shortService = makeService(streams: streams, guide: .init(body: Data(empty.utf8)), suite: suite2, cache: cache2, defaults: defaults2)
        try await shortService.addXtream(name: "Panel", serverURL: "http://panel.example.test", username: user, password: password)
        try await waitUntil { shortService.importProgress?.guide == .failed }
        check(shortService.importProgress?.guide == .failed, "guide with no programmes is a failure, not a ready empty guide")
        let target = shortService.visibleChannels[0]
        let title = Data("Short EPG Show".utf8).base64EncodedString()
        let start = Int(Date.now.timeIntervalSince1970) - 600, stop = start + 3600
        StubProtocol.routes[api + "&action=get_short_epg"] = .init(body: Data(#"{"epg_listings":[{"title":"\#(title)","description":"","start_timestamp":"\#(start)","stop_timestamp":"\#(stop)"},{"title":"bad","start_timestamp":"x"}]}"#.utf8))
        check(shortService.currentProgram(for: target) == nil, "no guide before the fallback")
        await shortService.loadShortGuide(for: target)
        check(shortService.currentProgram(for: target)?.title == "Short EPG Show", "get_short_epg fills a channel XMLTV could not")
        check(StubProtocol.hits["/player_api.php"] ?? 0 > 0, "short guide requested through the panel API")
        let countBefore = StubProtocol.hits["/player_api.php"]
        await shortService.loadShortGuide(for: target)
        check(StubProtocol.hits["/player_api.php"] == countBefore, "short guide is requested once per session")
        check(IPTVXtream.shortEPG(from: Data("not json".utf8), channelID: "c").isEmpty, "unparseable short guide is empty")
    }
}
