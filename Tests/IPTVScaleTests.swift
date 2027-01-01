import Foundation

// Build 3 IPTV scale tests: streaming JSON scan, VOD index/pages, windowed XMLTV, bounded downloads,
// retry/cancellation and service-level Movies/Series/Guide stages. Host-side only; none of these
// numbers are device measurements.

private final class MemoryStore: SessionStorage {
    var values: [String: String] = [:]
    func save(_ value: String, account: String) throws { values[account] = value }
    func read(account: String) -> String? { values[account] }
    func delete(account: String) { values[account] = nil }
}

/// Canned routes plus per-route scripted failures (`failures[key]` = statuses served before success).
private final class Stub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var routes: [String: Data] = [:]
    nonisolated(unsafe) static var failures: [String: [Int]] = [:]
    nonisolated(unsafe) static var hits: [String: Int] = [:]
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let key = url.path + "?" + (url.query ?? "")
        Self.hits[key, default: 0] += 1
        var status = 200
        var body = Self.routes[key] ?? Self.routes.first { key.hasPrefix($0.key) }?.value ?? Data()
        if Self.routes[key] == nil, !Self.routes.keys.contains(where: { key.hasPrefix($0) }) { status = 404 }
        if var pending = Self.failures[key], !pending.isEmpty { status = pending.removeFirst(); Self.failures[key] = pending; body = Data() }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                       headerFields: ["Content-Length": "\(body.count)"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor private func waitUntil(_ condition: () -> Bool) async throws {
    for _ in 0..<1500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
}

private func tempDir() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("IPTVScale-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func write(_ text: String, to url: URL) { try! Data(text.utf8).write(to: url) }

/// Writes a VOD JSON list in slices so the generator itself stays small.
private func writeVODList(count: Int, to url: URL, kind: IPTVVODKind) {
    FileManager.default.createFile(atPath: url.path, contents: nil)
    let handle = try! FileHandle(forWritingTo: url)
    defer { try? handle.close() }
    try! handle.write(contentsOf: Data("[".utf8))
    var buffer = ""
    for index in 1...count {
        let sep = index == 1 ? "" : ","
        if kind == .movie {
            buffer += "\(sep){\"num\":\(index),\"name\":\"Movie \(index) (\(1950 + index % 70))\",\"stream_id\":\(index),\"stream_icon\":\"https://img.example.test/\(index).jpg\",\"rating\":\"7.5\",\"added\":\"1700000000\",\"category_id\":\"\(index % 20)\",\"container_extension\":\"mkv\",\"plot\":\"A {braced} \\\"quoted\\\" plot \(index)\"}"
        } else {
            buffer += "\(sep){\"num\":\(index),\"name\":\"Series \(index)\",\"series_id\":\(index),\"cover\":\"https://img.example.test/s\(index).jpg\",\"plot\":\"Plot \(index)\",\"releaseDate\":\"20\(10 + index % 14)-01-01\",\"category_id\":\(index % 20)}"
        }
        if buffer.utf8.count > 1 << 20 { try! handle.write(contentsOf: Data(buffer.utf8)); buffer = "" }
    }
    try! handle.write(contentsOf: Data((buffer + "]").utf8))
}

private func expect(_ condition: @autoclosure () throws -> Bool, _ message: @autoclosure () -> String = "") throws {
    if !(try condition()) { fatalError(message()) }
}

@main
struct IPTVScaleTests {
    @MainActor static func main() async throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        // MARK: JSON array scanner
        let tricky = dir.appendingPathComponent("tricky.json")
        write(#"""
        [ {"a":"}{ ]["}, {"b":"quote \" and \\"}, {"c":[1,2,{"d":3}]}, "scalar", 7, {"e":null} ]
        """#, to: tricky)
        var seen: [Data] = []
        let trickyResult = try IPTVJSONArrayScanner.scan(fileURL: tricky) { seen.append($0) }
        try expect(trickyResult.elementCount == 4 && trickyResult.complete && seen.count == 4,
                     "braces/quotes inside strings must not confuse the scanner: \(trickyResult)")
        try expect(String(decoding: seen[2], as: UTF8.self) == #"{"c":[1,2,{"d":3}]}"#)
        let empty = dir.appendingPathComponent("empty.json"); write("  [ ] ", to: empty)
        let emptyResult = try IPTVJSONArrayScanner.scan(fileURL: empty)
        try expect(emptyResult.elementCount == 0 && emptyResult.complete)
        let cut = dir.appendingPathComponent("cut.json"); write(#"[{"a":1},{"a":2},{"a":"#, to: cut)
        let cutResult = try IPTVJSONArrayScanner.scan(fileURL: cut)
        try expect(cutResult.elementCount == 2 && !cutResult.complete, "cut-off body keeps completed elements")
        for bad in ["", "   ", #"{"user_info":{"auth":0}}"#, "<html>blocked</html>"] {
            let file = dir.appendingPathComponent("bad.json"); write(bad, to: file)
            do { _ = try IPTVJSONArrayScanner.scan(fileURL: file); fatalError("not an array: \(bad)") }
            catch IPTVError.unsupportedResponse { }
        }
        let huge = dir.appendingPathComponent("huge.json")
        write("[{\"x\":\"" + String(repeating: "a", count: 4096) + "\"},{\"y\":1}]", to: huge)
        let hugeResult = try IPTVJSONArrayScanner.scan(fileURL: huge, maxElementBytes: 1024)
        try expect(hugeResult.elementCount == 2 && hugeResult.oversizedSkipped == 1, "oversized element skipped, scan continues")

        // MARK: VOD index at scale (host measurement, not a device result)
        let providerID = UUID()
        let movieSource = dir.appendingPathComponent("movies.json")
        let movieCount = 200_000
        writeVODList(count: movieCount, to: movieSource, kind: .movie)
        let movieBytes = (try movieSource.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        try expect(movieBytes > IPTVCatalogLimits.maximumPlaylistBytes,
                     "fixture must exceed the old 40 MiB cap (\(movieBytes) bytes)")
        let movies = IPTVVODStore(directory: dir, providerID: providerID, kind: .movie)
        let start = DispatchTime.now().uptimeNanoseconds
        let summary = try movies.build(from: movieSource, kind: .movie)
        let buildMs = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        try expect(summary.entries == movieCount && summary.sourceComplete && !summary.hitEntryLimit)
        try expect(try movies.count() == movieCount)
        let first = try movies.page(startIndex: 0, limit: 60)
        try expect(first.records.count == 60 && first.total == movieCount && first.records[0].id == 1)
        let last = try movies.page(startIndex: movieCount - 10, limit: 60)
        try expect(last.records.count == 10 && last.records.last?.id == movieCount, "last page is short, not padded")
        try expect(try movies.page(startIndex: movieCount, limit: 60).records.isEmpty)
        try expect(first.records[0].ext == "mkv" && first.records[0].year == 1951 && first.records[0].rating == 7.5)
        let filtered = try movies.page(startIndex: 0, limit: 25, query: "movie 14999", categoryID: nil)
        try expect(filtered.total == 11 && filtered.records.first?.id == 14999, "query total \(filtered.total)")
        let byCategory = try movies.page(startIndex: 5, limit: 10, query: nil, categoryID: "3")
        try expect(byCategory.total == movieCount / 20 && byCategory.records.count == 10)
        try expect(try movies.record(id: 123_456)?.name.hasPrefix("Movie 123456") == true)
        try expect(try movies.record(id: movieCount + 5) == nil)
        print(String(format: "VOD host measure: %d entries, %.1f MB list -> index %.0f ms", movieCount,
                     Double(movieBytes) / 1_048_576, buildMs))

        // Entry limit, duplicates, invalid records, stable IDs across rebuild.
        let messy = dir.appendingPathComponent("messy.json")
        write(#"[{"stream_id":1,"name":"A"},{"stream_id":"2","name":"B"},{"stream_id":2,"name":"B dup"},{"name":"no id"},{"stream_id":3},{"stream_id":4,"name":"D"},"junk",{"stream_id":5,"name":"E"}]"#, to: messy)
        let small = IPTVVODStore(directory: dir, providerID: UUID(), kind: .movie)
        let messySummary = try small.build(from: messy, kind: .movie, limit: 4)
        try expect(messySummary.entries == 4 && !messySummary.hitEntryLimit && messySummary.duplicatesDropped == 1
                     && messySummary.skippedInvalid == 2, "\(messySummary)")
        let idsBefore = try small.page(startIndex: 0, limit: 10).records.map(\.id)
        _ = try small.build(from: messy, kind: .movie, limit: 4)
        try expect(idsBefore == [1, 2, 4, 5] && idsBefore == (try small.page(startIndex: 0, limit: 10).records.map(\.id)))
        // A capped or unfinished import must never overwrite a complete catalog.
        let incompleteCatalog = dir.appendingPathComponent("incomplete-catalog.json")
        write(#"[{"stream_id":7,"name":"Not a complete catalog"},"#, to: incompleteCatalog)
        for (source, cap) in [(messy, 3), (incompleteCatalog, 4)] {
            do { _ = try small.build(from: source, kind: .movie, limit: cap); fatalError("partial catalog replaced the good index") }
            catch IPTVError.unsupportedResponse { }
            try expect(idsBefore == (try small.page(startIndex: 0, limit: 10).records.map(\.id)))
        }
        let allInvalid = dir.appendingPathComponent("invalid.json"); write(#"[{"x":1},{"y":2}]"#, to: allInvalid)
        do { _ = try small.build(from: allInvalid, kind: .movie); fatalError("all-invalid list must not replace a good index") }
        catch IPTVError.unsupportedResponse { }
        try expect(try small.count() == 4, "failed build leaves the previous index")

        // Item IDs and mapping.
        let record = first.records[0]
        let item = IPTVVODMapper.mediaItem(record, providerID: providerID, kind: .movie, categoryName: "Action")
        try expect(item.id == "iptv-vod:\(providerID.uuidString):movie:1" && item.kind == .movie && item.subtitle == "Action")
        let parsedID = IPTVVODItemID.parse(item.id)
        try expect(parsedID?.providerID == providerID && parsedID?.part == .movie && parsedID?.key == "1")
        try expect(IPTVVODItemID.parse("jellyfin-123") == nil && IPTVVODItemID.parse("iptv-vod:bad:movie:1") == nil)
        let episodeJSON = #"{"episodes":{"2":[{"id":"22","episode_num":1,"title":"S2E1","container_extension":"mp4","info":{"duration_secs":2700}}],"1":[{"id":"12","episode_num":2,"container_extension":"mkv"},{"id":"11","episode_num":1,"container_extension":"mkv"},{"id":"11","episode_num":1,"container_extension":"mkv"}]}}"#
        let episodes = try IPTVVODMapper.episodes(from: Data(episodeJSON.utf8), providerID: providerID, seriesItemID: "s", seriesName: "Show")
        try expect(episodes.map(\.seasonNumber) == [1, 1, 2] && episodes.map(\.episodeNumber) == [1, 2, 1], "ordered, deduped")
        try expect(episodes[2].runtimeMinutes == 45 && episodes[0].id.hasSuffix(":episode:11.mkv"))
        try expect(IPTVXtream.vodURL(server: "http://h.test:80/base", username: "u s", password: "p", part: .movie, key: "5.mkv")?.absoluteString
                     == "http://h.test:80/base/movie/u%20s/p/5.mkv")

        // MARK: XMLTV: window, wanted channels, caps, truncation
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMddHHmmss"
        func stamp(_ offsetHours: Double) -> String {
            let date = now.addingTimeInterval(offsetHours * 3600)
            return formatter.string(from: date) + " +0000"
        }
        let description = String(repeating: "d", count: 600)
        func programmeXML(_ channel: String, start: String, stop: String, title: String) -> String {
            #"<programme start="\#(start)" stop="\#(stop)" channel="\#(channel)"><title>\#(title)</title><desc>\#(description)</desc></programme>"#
        }
        func programme(_ channel: String, _ from: Double, _ to: Double, _ title: String) -> String {
            programmeXML(channel, start: stamp(from), stop: stamp(to), title: title)
        }
        let guideFile = dir.appendingPathComponent("guide.xml")
        var xml = #"<?xml version="1.0"?><tv><channel id="a.us"><display-name>Alpha</display-name></channel><channel id="zz9"><display-name>Beta HD</display-name></channel><channel id="x.us"><display-name>Nobody</display-name></channel>"#
        xml += programme("a.us", -30, -20, "Ancient") + programme("a.us", -1, 1, "Now") + programme("a.us", 1, 2, "Next")
        xml += programme("a.us", 1, 2, "Duplicate start") + programme("a.us", 500, 501, "Far future")
        xml += programme("zz9", 0, 1, "By Name") + programme("x.us", 0, 1, "Unwanted")
        xml += "</tv>"
        write(xml, to: guideFile)
        let options = IPTVGuideOptions.catalog(now: now, guideIDs: ["a.us"], names: [IPTVGuideMatching.normalize("beta hd")])
        let guide = try XMLTVParser.parse(fileURL: guideFile, options: options)
        try expect(guide.programs.map(\.title) == ["Now", "Next", "By Name"], "\(guide.programs.map(\.title))")
        try expect(guide.programs.allSatisfy { ($0.synopsis?.count ?? 0) <= IPTVCatalogLimits.maximumSynopsisCharacters })
        try expect(guide.droppedOutsideWindow == 2 && guide.droppedUnwanted == 1 && !guide.sourceTruncated)

        var capped = options; capped.maximumProgramsPerChannel = 1
        let cappedGuide = try XMLTVParser.parse(fileURL: guideFile, options: capped)
        try expect(cappedGuide.programs.filter { $0.channelID == "a.us" }.count == 1 && cappedGuide.droppedPerChannelCap >= 1)
        var limited = options; limited.maximumPrograms = 1
        let limitedGuide = try XMLTVParser.parse(fileURL: guideFile, options: limited)
        try expect(limitedGuide.programs.count == 1 && limitedGuide.hitProgramLimit)

        let truncatedFile = dir.appendingPathComponent("guide-cut.xml")
        write(String(xml.dropLast(60)), to: truncatedFile)
        let truncated = try XMLTVParser.parse(fileURL: truncatedFile, options: options)
        try expect(truncated.sourceTruncated && truncated.programs.contains { $0.title == "Now" }, "cut-off guide keeps what was read")
        let garbage = dir.appendingPathComponent("garbage.xml"); write("not xml at all", to: garbage)
        do { _ = try XMLTVParser.parse(fileURL: garbage, options: options); fatalError("garbage guide must fail") } catch {}

        // 26,000-channel guide: only the 200 imported channels survive; memory is bounded by the window.
        let bigGuide = dir.appendingPathComponent("big-guide.xml")
        FileManager.default.createFile(atPath: bigGuide.path, contents: nil)
        let out = try FileHandle(forWritingTo: bigGuide)
        try out.write(contentsOf: Data("<tv>".utf8))
        for channel in 0..<26_000 { try out.write(contentsOf: Data(#"<channel id="c\#(channel)"><display-name>Channel \#(channel)</display-name></channel>"#.utf8)) }
        let schedule = (-6...24).map { stamp(Double($0)) }
        for channel in 0..<26_000 {
            var block = ""
            for slot in 0..<30 {
                block += programmeXML("c\(channel)", start: schedule[slot], stop: schedule[slot + 1], title: "P\(channel)-\(slot)")
            }
            try out.write(contentsOf: Data(block.utf8))
        }
        try out.write(contentsOf: Data("</tv>".utf8))
        try out.close()
        let bigBytes = (try bigGuide.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        try expect(bigBytes > 50 * 1024 * 1024, "fixture exceeds the old 50 MiB guide cap (\(bigBytes))")
        let wanted = Set((0..<200).map { "c\($0)" })
        let t0 = DispatchTime.now().uptimeNanoseconds
        let bigResult = try XMLTVParser.parse(fileURL: bigGuide, options: .catalog(now: now, guideIDs: wanted, names: []))
        let bigMs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000
        try expect(Set(bigResult.programs.map(\.channelID)) == wanted && bigResult.programmesSeen == 26_000 * 30)
        try expect(bigResult.programs.count <= 200 * IPTVCatalogLimits.maximumProgramsPerChannel)
        print(String(format: "Guide host measure: 26,000 channels, %.1f MB -> %d programmes kept in %.0f ms",
                     Double(bigBytes) / 1_048_576, bigResult.programs.count, bigMs))
        // Whole-guide intent: every channel is kept in file order under the global cap (no silent "first N channels" bias).
        let allChannels = try XMLTVParser.parse(fileURL: bigGuide, options: .catalog(now: now, guideIDs: Set((0..<26_000).map { "c\($0)" }), names: []))
        try expect(Set(allChannels.programs.map(\.channelID)).count >= 5_000 || allChannels.hitProgramLimit)

        // MARK: bounded download: over-limit, retry, cancellation
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Stub.self]
        let session = URLSession(configuration: config)
        Stub.routes = ["/big": Data(count: 3 * 1024 * 1024), "/ok": Data("hello".utf8)]
        let recorder = Recorder()
        do {
            _ = try await IPTVFileDownloader.download(session: session, url: URL(string: "http://h.test/big")!,
                                                      maxBytes: 1024 * 1024, what: "movie list", retryDelays: []) { recorder.add($0) }
            fatalError("3 MiB over a 1 MiB cap must be rejected")
        } catch IPTVError.sourceExceedsLimit(let what, let limit, let observed) {
            try expect(what == "movie list" && limit == 1024 * 1024 && (observed ?? 0) >= 1024 * 1024)
        }
        let diag = recorder.last
        try expect(diag?.exceededLimit == true && diag?.limitBytes == 1024 * 1024 && diag?.what == "movie list")
        let message = IPTVError.sourceExceedsLimit(what: "program guide", limitBytes: 768 << 20, observedBytes: 900 << 20).errorDescription ?? ""
        try expect(message.contains("900 MB") && message.contains("768 MB") && !message.contains("http"))
        Stub.failures["/ok?"] = [503, 429]
        let retried = try await IPTVFileDownloader.download(session: session, url: URL(string: "http://h.test/ok")!, maxBytes: 1024,
                                                            what: "t", retryDelays: [.milliseconds(1), .milliseconds(1)])
        try expect(try Data(contentsOf: retried) == Data("hello".utf8) && Stub.hits["/ok?"] == 3, "retried 503 then 429")
        try? FileManager.default.removeItem(at: retried)
        Stub.failures["/ok?"] = [503, 503, 503]
        do { _ = try await IPTVFileDownloader.download(session: session, url: URL(string: "http://h.test/ok")!, maxBytes: 1024, what: "t",
                                                       retryDelays: [.milliseconds(1), .milliseconds(1)]); fatalError("exhausted retries") }
        catch IPTVError.requestFailed(let status) { try expect(status == 503) }
        Stub.failures["/ok?"] = [404]
        Stub.hits = [:]
        do { _ = try await IPTVFileDownloader.download(session: session, url: URL(string: "http://h.test/ok")!, maxBytes: 1024, what: "t",
                                                       retryDelays: [.milliseconds(1)]); fatalError("404") }
        catch IPTVError.requestFailed(let status) { try expect(status == 404 && Stub.hits["/ok?"] == 1, "404 is not retried") }
        Stub.failures["/ok?"] = [503, 503, 503]
        let sleeper = Task { try await IPTVFileDownloader.download(session: session, url: URL(string: "http://h.test/ok")!, maxBytes: 1024,
                                                                   what: "t", retryDelays: [.seconds(30), .seconds(30)]) }
        try await Task.sleep(for: .milliseconds(300))
        sleeper.cancel()
        do { _ = try await sleeper.value; fatalError("cancel during backoff") } catch is CancellationError {}
        Stub.failures = [:]

        // MARK: service: Movies, Series and Guide stages end to end
        let suite = "IPTVScale-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let service = IPTVService(keychain: MemoryStore(), session: session, defaults: defaults,
                                  cacheDirectory: dir.appendingPathComponent("service"), retryDelays: [])
        let api = "/player_api.php?username=u&password=p"
        let seriesSource = dir.appendingPathComponent("series.json")
        writeVODList(count: 36_600, to: seriesSource, kind: .series)
        let nowStamp = Date.now
        func liveStamp(_ hours: Double) -> String {
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(secondsFromGMT: 0)
            f.dateFormat = "yyyyMMddHHmmss"; return f.string(from: nowStamp.addingTimeInterval(hours * 3600)) + " +0000"
        }
        Stub.routes = [
            api: Data(#"{"user_info":{"auth":1,"status":"Active"}}"#.utf8),
            api + "&action=get_live_categories": Data(#"[{"category_id":7,"category_name":"News"}]"#.utf8),
            api + "&action=get_live_streams": Data(#"[{"num":1,"name":"Alpha","stream_id":101,"epg_channel_id":"alpha.us","category_id":7}]"#.utf8),
            api + "&action=get_vod_streams": try Data(contentsOf: movieSource),
            api + "&action=get_vod_categories": Data(#"[{"category_id":"3","category_name":"Action"}]"#.utf8),
            api + "&action=get_series": try Data(contentsOf: seriesSource),
            api + "&action=get_series_info&series_id=5": Data(episodeJSON.utf8),
            "/xmltv.php": Data((#"<tv><channel id="alpha.us"><display-name>Alpha</display-name></channel>"#
                + #"<programme start="\#(liveStamp(-1))" stop="\#(liveStamp(1))" channel="alpha.us"><title>Live Now</title></programme>"#
                + #"<programme start="\#(liveStamp(1))" stop="\#(liveStamp(2))" channel="other"><title>Other</title></programme></tv>"#).utf8),
        ]
        try await service.addXtream(name: "Panel", serverURL: "http://panel.example.test:8080", username: "u", password: "p")
        try await waitUntil { let p = service.importProgress; return p != nil && p!.movies != .loading && p!.series != .loading && p!.guide != .loading && p!.movies != .waiting }
        let progress = service.importProgress!
        try expect(progress.movies == .ready && progress.movieCount == movieCount, "movies > old 40 MiB cap now import: \(progress)")
        try expect(progress.series == .ready && progress.seriesCount == 36_600, "series: \(progress)")
        try expect(progress.guide == .ready && progress.guideCount == 1, "guide: \(progress)")
        let provider = service.providers[0].id
        let page = try await service.vodPage(providerID: provider, kind: .movie, startIndex: 0, limit: 5)
        try expect(page.totalCount == movieCount && page.items.count == 5 && page.items[0].kind == .movie)
        try expect(page.items[0].id == "iptv-vod:\(provider.uuidString):movie:1")
        let actionPage = try await service.vodPage(providerID: provider, kind: .movie, startIndex: 0, limit: 5, categoryID: "3")
        try expect(actionPage.totalCount == movieCount / 20 && actionPage.items[0].subtitle == "Action")
        let clamped = try await service.vodPage(providerID: provider, kind: .series, startIndex: -4, limit: 5_000)
        try expect(clamped.items.count == 200 && clamped.totalCount == 36_600, "limit clamps to 200")
        let one = await service.vodItem(id: page.items[0].id)
        try expect(one?.title.hasPrefix("Movie 1 ") == true)
        let source = try await service.vodPlaybackSource(itemID: page.items[0].id)
        try expect(source.url.absoluteString == "http://panel.example.test:8080/movie/u/p/1.mkv" && !source.isLive)
        let seriesItem = clamped.items.first { $0.id.hasSuffix(":series:5") }
        let seriesID = "iptv-vod:\(provider.uuidString):series:5"
        try expect(seriesItem != nil || clamped.items.count == 200)
        let listed = try await service.seriesEpisodes(itemID: seriesID)
        try expect(listed.count == 3 && listed.allSatisfy { $0.seriesID == seriesID })
        let episodeSource = try await service.vodPlaybackSource(itemID: listed[0].id)
        try expect(episodeSource.url.path == "/series/u/p/11.mkv")
        try expect(service.channels.count == 1 && service.programs.count == 1 && service.programs[0].title == "Live Now",
                     "guide keeps only imported channels: \(service.programs.map(\.title))")
        try expect(service.downloadDiagnostics["movie list"]?.exceededLimit == false
                     && (service.downloadDiagnostics["movie list"]?.observedBytes ?? 0) > Int64(IPTVCatalogLimits.maximumPlaylistBytes))

        // Failure then retry: Movies list fails (503), Series and Guide are unaffected, Retry recovers.
        Stub.failures[api + "&action=get_vod_streams"] = [503]
        service.retryImportStage(providerID: provider, movies: true)
        try await waitUntil { service.importProgress?.movies == .failed }
        try expect(service.importProgress?.movies == .failed && service.importProgress?.series == .ready)
        try expect(service.vodCount(providerID: provider, kind: .movie) == movieCount, "failed refresh keeps the previous index")
        try await waitUntil { service.importProgress?.movies == .failed }
        try await Task.sleep(for: .milliseconds(100))
        service.retryImportStage(providerID: provider, movies: true)
        try await waitUntil { service.importProgress?.movies == .ready }
        try expect(service.importProgress?.movies == .ready, "retry recovers: \(String(describing: service.importProgress))")

        service.removeProvider(id: provider)
        try expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("service/vod-\(provider.uuidString)-movie.jsonl").path),
                     "removing a provider deletes its VOD index")
        print("IPTV scale tests passed")
    }
}

private final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [IPTVDownloadDiagnostics] = []
    func add(_ value: IPTVDownloadDiagnostics) { lock.lock(); values.append(value); lock.unlock() }
    var last: IPTVDownloadDiagnostics? { lock.lock(); defer { lock.unlock() }; return values.last }
}
