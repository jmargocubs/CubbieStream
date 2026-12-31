import Compression
import Foundation

// HayReel XMLTV feed intake (Build 4 "IPTV EPG repair"). Original HayReel code.
// Concepts follow the read-only donor jmargocubs/Kyro @ ae62d49f LiveTV/EPG/EPGPayloadDecoder.swift
// (magic-byte sniffing of gzip/xz/zip/bzip2 guide payloads, bounded expansion). Nothing is copied:
// this version streams from and to disk in 256 KiB chunks instead of holding the guide in memory, and
// adds an XML sanitizer because Foundation's XMLParser stops at the first illegal character.
//
// Why this exists: a real Xtream `xmltv.php` feed is hundreds of MB and routinely contains control
// characters, bare `&`, invalid UTF-8, a BOM or blank lines before `<?xml`, or arrives gzipped
// (`.xml.gz` guide URLs). XMLParser aborts at the first such byte, so only the programmes before it
// survive; when the error sits in the channel list nothing survives and the old import reported a
// successful, empty guide.

enum IPTVGuideFeedError: LocalizedError, Equatable, Sendable {
    /// The body is not an XMLTV document (`kind` is the root element name, "JSON" or "text").
    case notXMLTV(String)
    /// XML syntax error with no usable guide data before it.
    case malformed(line: Int)
    case emptyBody
    case unsupportedCompression(String)
    case corruptCompressed
    case expandedTooLarge(limitBytes: Int64)

    var errorDescription: String? {
        switch self {
        case .notXMLTV(let kind):
            switch kind.lowercased() {
            case "html", "head", "body": "The provider answered with a web page instead of a program guide."
            case "json": "The provider answered with a data error instead of a program guide."
            default: "The provider's response is not an XMLTV program guide (starts with “\(Self.safe(kind))”)."
            }
        case .malformed(let line): "The program guide could not be read (XML error near line \(max(line, 1)))."
        case .emptyBody: "The provider sent an empty program guide."
        case .unsupportedCompression(let kind): "The program guide is compressed as \(kind), which HayReel cannot open."
        case .corruptCompressed: "The compressed program guide is damaged."
        case .expandedTooLarge(let limit):
            "The program guide expands past HayReel's \(Int((limit + 1_048_575) / 1_048_576)) MB limit."
        }
    }

    /// Element names come from remote data: keep a short printable ASCII slice only.
    private static func safe(_ value: String) -> String {
        String(value.unicodeScalars.filter { $0.isASCII && $0.value >= 0x20 }.prefix(24).map(Character.init))
    }
}

// MARK: - Container sniffing

enum IPTVGuideContainer: Equatable, Sendable {
    case plain, gzip
    case unsupported(String)

    static func sniff(_ head: [UInt8]) -> IPTVGuideContainer {
        if head.starts(with: [0x1F, 0x8B]) { return .gzip }
        if head.starts(with: [0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00]) { return .unsupported("xz") }
        if head.starts(with: [0x50, 0x4B, 0x03, 0x04]) { return .unsupported("zip") }
        if head.starts(with: [0x42, 0x5A, 0x68]) { return .unsupported("bzip2") }
        if head.starts(with: [0x28, 0xB5, 0x2F, 0xFD]) { return .unsupported("zstd") }
        return .plain
    }

    static func sniff(fileURL: URL) throws -> IPTVGuideContainer {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        return sniff([UInt8](try handle.read(upToCount: 8) ?? Data()))
    }
}

// MARK: - Streaming gunzip

/// Inflates a single-member gzip file in bounded chunks. (Concatenated multi-member archives yield
/// their first member: Compression cannot report where a deflate stream ends. XMLTV guides are one member.)
enum IPTVGzipStream {
    struct Report: Equatable, Sendable {
        var outputBytes: Int64 = 0
        /// The archive ended before its final block; output holds what was decoded.
        var truncated = false
    }

    static let chunkSize = 256 * 1024

    static func decode(fileURL: URL, maximumOutputBytes: Int64,
                       onOutput: (UnsafeBufferPointer<UInt8>) throws -> Void) throws -> Report {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var input: [UInt8] = []
        var pos = 0
        var reachedEOF = false

        func fill() throws -> Bool {
            if reachedEOF { return false }
            guard let data = try handle.read(upToCount: chunkSize), !data.isEmpty else { reachedEOF = true; return false }
            if pos > 0, pos == input.count { input.removeAll(keepingCapacity: true); pos = 0 }
            input.append(contentsOf: data)
            return true
        }
        func ensure(_ count: Int) throws -> Bool {
            while input.count - pos < count { if !(try fill()) { return false } }
            return true
        }

        // RFC 1952 member header.
        guard try ensure(10), input[pos] == 0x1F, input[pos + 1] == 0x8B, input[pos + 2] == 8,
              input[pos + 3] & 0xE0 == 0 else { throw IPTVGuideFeedError.corruptCompressed }
        let flags = input[pos + 3]
        var header = 10
        if flags & 0x04 != 0 {
            guard try ensure(header + 2) else { throw IPTVGuideFeedError.corruptCompressed }
            let extraLength = Int(input[pos + header]) | (Int(input[pos + header + 1]) << 8)
            header += 2 + extraLength
        }
        for flag: UInt8 in [0x08, 0x10] where flags & flag != 0 {
            while true {
                guard try ensure(header + 1) else { throw IPTVGuideFeedError.corruptCompressed }
                header += 1
                if input[pos + header - 1] == 0 { break }
            }
        }
        if flags & 0x02 != 0 { header += 2 }
        guard try ensure(header + 1) else { throw IPTVGuideFeedError.corruptCompressed }
        pos += header

        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw IPTVGuideFeedError.corruptCompressed
        }
        defer { compression_stream_destroy(stream) }
        let outCapacity = chunkSize
        let out = UnsafeMutablePointer<UInt8>.allocate(capacity: outCapacity)
        defer { out.deallocate() }

        var report = Report()
        var chunks = 0
        var stalls = 0
        while true {
            if pos >= input.count { _ = try fill() }
            let isLast = reachedEOF
            var status = COMPRESSION_STATUS_OK
            var consumed = 0
            var produced = 0
            var failure: Error?
            input.withUnsafeBufferPointer { buffer in
                let before = buffer.count - pos
                stream.pointee.src_ptr = buffer.baseAddress.map { UnsafePointer($0 + pos) } ?? UnsafePointer(out)
                stream.pointee.src_size = before
                stream.pointee.dst_ptr = out
                stream.pointee.dst_size = outCapacity
                status = compression_stream_process(stream, isLast ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0)
                consumed = before - stream.pointee.src_size
                produced = outCapacity - stream.pointee.dst_size
                if produced > 0 {
                    do { try onOutput(UnsafeBufferPointer(start: out, count: produced)) } catch { failure = error }
                }
            }
            if let failure { throw failure }
            pos += consumed
            report.outputBytes += Int64(produced)
            if report.outputBytes > maximumOutputBytes { throw IPTVGuideFeedError.expandedTooLarge(limitBytes: maximumOutputBytes) }
            chunks += 1
            if chunks.isMultiple(of: 16), Task.isCancelled { throw CancellationError() }
            switch status {
            case COMPRESSION_STATUS_END:
                return report
            case COMPRESSION_STATUS_OK:
                if produced == 0, consumed == 0 {
                    if isLast { report.truncated = true; return report }
                    stalls += 1
                    if stalls > 3 { throw IPTVGuideFeedError.corruptCompressed }
                } else { stalls = 0 }
            default:
                if report.outputBytes == 0 { throw IPTVGuideFeedError.corruptCompressed }
                report.truncated = true
                return report
            }
        }
    }
}

// MARK: - XML sanitizer

/// Rewrites a guide into XML libxml2 will accept, in one streaming pass:
/// strips a BOM and anything before the first `<`; drops characters XML forbids; replaces invalid
/// UTF-8 with U+FFFD; escapes a bare `&` or `<`; removes references to forbidden code points.
/// Comments, CDATA sections and processing instructions are copied as they are (except forbidden
/// characters). The element structure is never changed.
final class IPTVXMLSanitizer {
    private(set) var repairedCharacters = 0
    private(set) var outputBytes: Int64 = 0

    private enum Mode { case text, tag, comment, cdata, instruction }
    private var mode = Mode.text
    private var quote: UInt8 = 0
    private var started = false
    private var passthrough = false
    private var validateUTF8 = true
    private var carry: [UInt8] = []
    private var out: [UInt8] = []
    private let maximumOutputBytes: Int64
    private let write: ([UInt8]) throws -> Void

    init(maximumOutputBytes: Int64, write: @escaping ([UInt8]) throws -> Void) {
        self.maximumOutputBytes = maximumOutputBytes
        self.write = write
        out.reserveCapacity(1 << 20)
    }

    func feed(_ chunk: UnsafeBufferPointer<UInt8>, isFinal: Bool) throws {
        var buffer = carry
        buffer.append(contentsOf: chunk)
        carry = []
        let consumed = try process(buffer, isFinal: isFinal)
        if consumed < buffer.count { carry = Array(buffer[consumed...]) }
        try flush(force: isFinal)
    }

    private func flush(force: Bool) throws {
        guard force || out.count >= 1 << 20 else { return }
        guard !out.isEmpty else { return }
        outputBytes += Int64(out.count)
        if outputBytes > maximumOutputBytes { throw IPTVGuideFeedError.expandedTooLarge(limitBytes: maximumOutputBytes) }
        try write(out)
        out.removeAll(keepingCapacity: true)
    }

    private func isValidScalar(_ value: UInt32) -> Bool {
        value == 0x9 || value == 0xA || value == 0xD || (0x20...0xD7FF).contains(value)
            || (0xE000...0xFFFD).contains(value) || (0x10000...0x10FFFF).contains(value)
    }

    /// Length of the valid UTF-8 sequence at `index`, 0 when invalid, -1 when more bytes are needed.
    private func utf8Length(_ p: UnsafeBufferPointer<UInt8>, _ index: Int) -> Int {
        let lead = p[index]
        var need = 0
        var low: UInt8 = 0x80
        var high: UInt8 = 0xBF
        switch lead {
        case 0xC2...0xDF: need = 1
        case 0xE0: need = 2; low = 0xA0
        case 0xE1...0xEC, 0xEE...0xEF: need = 2
        case 0xED: need = 2; high = 0x9F
        case 0xF0: need = 3; low = 0x90
        case 0xF1...0xF3: need = 3
        case 0xF4: need = 3; high = 0x8F
        default: return 0
        }
        guard index + need < p.count else { return -1 }
        guard (low...high).contains(p[index + 1]) else { return 0 }
        if need >= 2 { guard (0x80...0xBF).contains(p[index + 2]) else { return 0 } }
        if need >= 3 { guard (0x80...0xBF).contains(p[index + 3]) else { return 0 } }
        // U+FFFE and U+FFFF are not XML characters.
        if lead == 0xEF, p[index + 1] == 0xBF, p[index + 2] >= 0xBE { return 0 }
        return need + 1
    }

    /// - Returns: bytes consumed; the rest is carried to the next chunk (a construct that needs lookahead).
    private func process(_ buffer: [UInt8], isFinal: Bool) throws -> Int {
        try buffer.withUnsafeBufferPointer { p -> Int in
            let n = p.count
            var i = 0
            func matches(_ text: StaticString, at index: Int) -> Bool {
                let count = text.utf8CodeUnitCount
                guard index + count <= n else { return false }
                let base = text.utf8Start
                for offset in 0..<count where p[index + offset] != base[offset] { return false }
                return true
            }
            if passthrough {
                out.append(contentsOf: p)
                return n
            }
            while i < n {
                let b = p[i]
                if !started {
                    if (b == 0xEF || b == 0xFF || b == 0xFE), n - i < 3, !isFinal { return i }
                    if b == 0xEF, matches("\u{FEFF}", at: i) { i += 3; continue }
                    if b == 0xFF || b == 0xFE { passthrough = true; out.append(contentsOf: p[i...]); return n }
                    if b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D { i += 1; continue }
                    if b != 0x3C {
                        throw IPTVGuideFeedError.notXMLTV(b == 0x7B || b == 0x5B ? "JSON" : "text")
                    }
                    if n - i < 120, !isFinal { return i }
                    started = true
                    sniffEncoding(p, from: i)
                }
                // UTF-8 and forbidden control characters, in every mode.
                if b >= 0x80 {
                    guard validateUTF8 else { out.append(b); i += 1; continue }
                    let length = utf8Length(p, i)
                    if length == -1, !isFinal { return i }
                    if length > 0 { out.append(contentsOf: p[i..<i + length]); i += length }
                    else { out.append(contentsOf: [0xEF, 0xBF, 0xBD]); repairedCharacters += 1; i += 1 }
                    continue
                }
                if b < 0x20, b != 0x09, b != 0x0A, b != 0x0D { repairedCharacters += 1; i += 1; continue }

                switch mode {
                case .text:
                    if b == 0x3C { // <
                        if n - i < 9, !isFinal { return i }
                        if matches("<!--", at: i) { mode = .comment; out.append(contentsOf: p[i..<i + 4]); i += 4 }
                        else if matches("<![CDATA[", at: i) { mode = .cdata; out.append(contentsOf: p[i..<i + 9]); i += 9 }
                        else if matches("<?", at: i) { mode = .instruction; out.append(contentsOf: p[i..<i + 2]); i += 2 }
                        else if i + 1 < n, Self.startsName(p[i + 1]) { mode = .tag; quote = 0; out.append(b); i += 1 }
                        else { out.append(contentsOf: Array("&lt;".utf8)); repairedCharacters += 1; i += 1 }
                    } else if b == 0x26 { // &
                        guard let consumed = try entity(p, at: i, isFinal: isFinal) else { return i }
                        i += consumed
                    } else { out.append(b); i += 1 }
                case .tag:
                    if quote != 0 {
                        if b == quote { quote = 0; out.append(b); i += 1 }
                        else if b == 0x3C { out.append(contentsOf: Array("&lt;".utf8)); repairedCharacters += 1; i += 1 }
                        else if b == 0x26 {
                            guard let consumed = try entity(p, at: i, isFinal: isFinal) else { return i }
                            i += consumed
                        } else { out.append(b); i += 1 }
                    } else if b == 0x22 || b == 0x27 { quote = b; out.append(b); i += 1 }
                    else if b == 0x3E { mode = .text; out.append(b); i += 1 }
                    else if b == 0x26 {
                        guard let consumed = try entity(p, at: i, isFinal: isFinal) else { return i }
                        i += consumed
                    } else { out.append(b); i += 1 }
                case .comment:
                    if b == 0x2D {
                        if n - i < 3, !isFinal { return i }
                        if matches("-->", at: i) { mode = .text; out.append(contentsOf: p[i..<i + 3]); i += 3; continue }
                    }
                    out.append(b); i += 1
                case .cdata:
                    if b == 0x5D {
                        if n - i < 3, !isFinal { return i }
                        if matches("]]>", at: i) { mode = .text; out.append(contentsOf: p[i..<i + 3]); i += 3; continue }
                    }
                    out.append(b); i += 1
                case .instruction:
                    if b == 0x3F {
                        if n - i < 2, !isFinal { return i }
                        if matches("?>", at: i) { mode = .text; out.append(contentsOf: p[i..<i + 2]); i += 2; continue }
                    }
                    out.append(b); i += 1
                }
            }
            return n
        }
    }

    private static func startsName(_ b: UInt8) -> Bool {
        (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || b == 0x5F || b == 0x3A || b == 0x2F || b == 0x21 || b == 0x3F
    }

    /// Handles a `&` at `index`. Returns bytes consumed, or nil when more input is needed.
    private func entity(_ p: UnsafeBufferPointer<UInt8>, at index: Int, isFinal: Bool) throws -> Int? {
        let n = p.count
        // Reference body: up to 10 bytes then ';'.
        var end = index + 1
        while end < n, end - index <= 10, p[end] != 0x3B, Self.isReferenceByte(p[end]) { end += 1 }
        if end >= n, !isFinal { return nil }
        guard end < n, p[end] == 0x3B, end > index + 1 else {
            out.append(contentsOf: Array("&amp;".utf8))
            repairedCharacters += 1
            return 1
        }
        let name = String(decoding: p[(index + 1)..<end], as: UTF8.self)
        if ["amp", "lt", "gt", "quot", "apos"].contains(name) {
            out.append(contentsOf: p[index...end])
            return end - index + 1
        }
        if name.hasPrefix("#") {
            let digits = name.dropFirst()
            let value: UInt32? = digits.first == "x" || digits.first == "X"
                ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits, radix: 10)
            if let value, isValidScalar(value) {
                out.append(contentsOf: p[index...end])
            } else {
                repairedCharacters += 1 // a reference to a forbidden code point is dropped
            }
            return end - index + 1
        }
        // An HTML-style named reference (&nbsp;) XML does not define: keep it as literal text.
        out.append(contentsOf: Array("&amp;".utf8))
        repairedCharacters += 1
        return 1
    }

    private static func isReferenceByte(_ b: UInt8) -> Bool {
        (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || b == 0x23
    }

    private func sniffEncoding(_ p: UnsafeBufferPointer<UInt8>, from index: Int) {
        let head = String(decoding: p[index..<min(p.count, index + 120)], as: UTF8.self).lowercased()
        guard head.hasPrefix("<?xml"), let range = head.range(of: "encoding=") else { return }
        let rest = head[range.upperBound...].drop { $0 == "\"" || $0 == "'" }
        let name = rest.prefix { $0 != "\"" && $0 != "'" && $0 != "?" && $0 != " " }
        validateUTF8 = ["utf-8", "utf8", "us-ascii", "ascii"].contains(String(name))
    }
}

// MARK: - Normalizer and importer

enum IPTVGuideFeedNormalizer {
    struct Report: Equatable, Sendable {
        var inputBytes: Int64 = 0
        var outputBytes: Int64 = 0
        var repairedCharacters = 0
        var wasCompressed = false
        /// The compressed archive ended early; the XML holds what was decoded.
        var archiveTruncated = false
    }

    /// Decompresses (gzip) and sanitizes `input` into `output`. Memory use is a few chunks regardless
    /// of the feed size. Cancellation is honoured between chunks.
    static func normalize(from input: URL, to output: URL, maximumOutputBytes: Int64) throws -> Report {
        FileManager.default.createFile(atPath: output.path, contents: nil)
        let handle = try FileHandle(forWritingTo: output)
        defer { try? handle.close() }
        let sanitizer = IPTVXMLSanitizer(maximumOutputBytes: maximumOutputBytes) { try handle.write(contentsOf: Data($0)) }
        var report = Report()
        report.inputBytes = Int64((try? input.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        switch try IPTVGuideContainer.sniff(fileURL: input) {
        case .unsupported(let kind):
            throw IPTVGuideFeedError.unsupportedCompression(kind)
        case .gzip:
            report.wasCompressed = true
            let gzip = try IPTVGzipStream.decode(fileURL: input, maximumOutputBytes: maximumOutputBytes) { chunk in
                try sanitizer.feed(chunk, isFinal: false)
            }
            report.archiveTruncated = gzip.truncated
            try sanitizer.feed(UnsafeBufferPointer(start: nil, count: 0), isFinal: true)
        case .plain:
            let source = try FileHandle(forReadingFrom: input)
            defer { try? source.close() }
            var chunks = 0
            while let data = try source.read(upToCount: IPTVGzipStream.chunkSize), !data.isEmpty {
                chunks += 1
                if chunks.isMultiple(of: 16), Task.isCancelled { throw CancellationError() }
                try data.withUnsafeBytes { try sanitizer.feed($0.bindMemory(to: UInt8.self), isFinal: false) }
            }
            try sanitizer.feed(UnsafeBufferPointer(start: nil, count: 0), isFinal: true)
        }
        report.outputBytes = sanitizer.outputBytes
        report.repairedCharacters = sanitizer.repairedCharacters
        return report
    }
}

enum IPTVGuideImporter {
    /// Parses a downloaded guide, repairing it when the direct parse fails or stops early.
    ///
    /// 1. A compressed file is always decompressed (and sanitized) first.
    /// 2. A plain file is parsed as it is, the fast path for a clean feed.
    /// 3. If that throws a syntax error, or stops at one, the file is sanitized into `workDirectory`
    ///    and parsed again; the better result wins.
    static func run(file: URL, options: IPTVGuideOptions, workDirectory: URL,
                    maximumExpandedBytes: Int64) throws -> IPTVGuideResult {
        try FileManager.default.createDirectory(at: workDirectory, withIntermediateDirectories: true)
        let container = try IPTVGuideContainer.sniff(fileURL: file)
        if case .unsupported(let kind) = container { throw IPTVGuideFeedError.unsupportedCompression(kind) }

        func repairedParse() throws -> IPTVGuideResult {
            let copy = workDirectory.appendingPathComponent("guide-\(UUID().uuidString).xml")
            defer { try? FileManager.default.removeItem(at: copy) }
            let report = try IPTVGuideFeedNormalizer.normalize(from: file, to: copy, maximumOutputBytes: maximumExpandedBytes)
            try Task.checkCancellation()
            var result = try XMLTVParser.parse(fileURL: copy, options: options)
            result.wasCompressed = report.wasCompressed
            result.repairedCharacters = report.repairedCharacters
            result.usedRepairedCopy = true
            if report.archiveTruncated, !result.sourceTruncated { result.sourceTruncated = true }
            return result
        }

        if container == .gzip { return try repairedParse() }
        let direct: Result<IPTVGuideResult, Error> = Result { try XMLTVParser.parse(fileURL: file, options: options) }
        switch direct {
        case .success(let result) where !result.sourceTruncated:
            return result
        case .failure(let error) where error is CancellationError:
            throw error
        case .failure(IPTVGuideFeedError.emptyBody):
            throw IPTVGuideFeedError.emptyBody
        case .failure(IPTVGuideFeedError.notXMLTV(let root)) where ["html", "head", "body"].contains(root.lowercased()):
            // A well-formed web page: sanitizing cannot turn it into a guide.
            throw IPTVGuideFeedError.notXMLTV(root)
        default:
            do {
                let repaired = try repairedParse()
                if case .success(let original) = direct,
                   original.programs.count >= repaired.programs.count, repaired.sourceTruncated {
                    return original
                }
                return repaired
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Keep a partial direct result; otherwise report the repaired attempt's diagnosis,
                // which saw clean XML or a precise failure.
                if case .success(let original) = direct { return original }
                throw error
            }
        }
    }
}
