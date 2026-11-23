import Foundation

// Kyro X Live TV streaming primitives (Workstream A, Build 3).
// Original Kyro X code. Concepts (bounded downloads, incremental scanning) follow the donor's
// approach in jmargocubs/Kyro @ ae62d49f LiveTV, but no donor or Silo-derived code is copied.

/// What a size-bounded download observed. Never contains a URL or credentials.
struct IPTVDownloadDiagnostics: Equatable, Sendable {
    let what: String
    let limitBytes: Int64
    /// Bytes on disk (or announced by Content-Length when the transfer was cut off early).
    let observedBytes: Int64?
    let attempts: Int
    let exceededLimit: Bool
}

/// Cancels a download as soon as bytes written (or the announced Content-Length) pass the cap, so
/// the cap is enforced on the network, not after the whole body is on disk.
private final class IPTVDownloadCapDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let maxBytes: Int64
    private let lock = NSLock()
    private var observed: Int64?
    private var exceeded = false

    init(maxBytes: Int64) { self.maxBytes = maxBytes }

    var result: (exceeded: Bool, observed: Int64?) {
        lock.lock(); defer { lock.unlock() }
        return (exceeded, observed)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let announced = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : 0
        guard max(totalBytesWritten, announced) > maxBytes else { return }
        lock.lock()
        exceeded = true
        observed = max(totalBytesWritten, announced)
        lock.unlock()
        downloadTask.cancel()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}

enum IPTVFileDownloader {
    static let defaultRetryDelays: [Duration] = [.seconds(1), .seconds(3)]

    static func isRetryable(_ error: Error) -> Bool {
        if let urlError = error as? URLError {
            return [.timedOut, .networkConnectionLost, .cannotConnectToHost, .dnsLookupFailed].contains(urlError.code)
        }
        if case IPTVError.requestFailed(let status) = error {
            return status == 408 || status == 429 || (500...599).contains(status)
        }
        return false
    }

    /// Downloads to a temporary file and returns it; the caller deletes it. Retries transient
    /// failures with `retryDelays`, honours cancellation, and rejects over-limit bodies.
    static func download(session: URLSession, url: URL, maxBytes: Int64, what: String,
                         retryDelays: [Duration] = defaultRetryDelays,
                         request makeRequest: (URL) -> URLRequest = { IPTVRequestPolicy.request(for: $0) },
                         onDiagnostics: (@Sendable (IPTVDownloadDiagnostics) -> Void)? = nil) async throws -> URL {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host != nil else {
            throw IPTVError.invalidSource
        }
        var attempt = 0
        while true {
            attempt += 1
            do {
                try Task.checkCancellation()
                let delegate = IPTVDownloadCapDelegate(maxBytes: maxBytes)
                let file: URL
                let response: URLResponse
                do {
                    (file, response) = try await session.download(for: makeRequest(url), delegate: delegate)
                } catch let error as URLError where error.code == .cancelled {
                    let seen = delegate.result
                    if seen.exceeded {
                        onDiagnostics?(IPTVDownloadDiagnostics(what: what, limitBytes: maxBytes, observedBytes: seen.observed,
                                                               attempts: attempt, exceededLimit: true))
                        throw IPTVError.sourceExceedsLimit(what: what, limitBytes: maxBytes, observedBytes: seen.observed)
                    }
                    throw CancellationError()
                }
                guard let http = response as? HTTPURLResponse else {
                    try? FileManager.default.removeItem(at: file)
                    throw IPTVError.invalidSource
                }
                guard (200..<300).contains(http.statusCode) else {
                    try? FileManager.default.removeItem(at: file)
                    throw IPTVError.requestFailed(http.statusCode)
                }
                let size = Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                let exceeded = size > maxBytes
                onDiagnostics?(IPTVDownloadDiagnostics(what: what, limitBytes: maxBytes, observedBytes: size,
                                                       attempts: attempt, exceededLimit: exceeded))
                if exceeded {
                    try? FileManager.default.removeItem(at: file)
                    throw IPTVError.sourceExceedsLimit(what: what, limitBytes: maxBytes, observedBytes: size)
                }
                return file
            } catch {
                guard isRetryable(error), attempt <= retryDelays.count else { throw error }
                try await Task.sleep(for: retryDelays[attempt - 1])
            }
        }
    }
}

/// Incremental scanner for a top-level JSON array of objects (Xtream `get_vod_streams`,
/// `get_series`). Reads the file in 1 MiB chunks, so memory is bounded by the largest single
/// element, never by the array. It never decodes the document as a whole.
enum IPTVJSONArrayScanner {
    struct Result: Equatable, Sendable {
        /// Completed top-level objects/arrays (including ones skipped as oversized).
        var elementCount = 0
        var oversizedSkipped = 0
        /// False when the file ended before the closing `]` (a cut-off response). Elements seen
        /// before the cut are still reported.
        var complete = false
    }

    static let chunkSize = 1 << 20

    /// `onElement` receives each element's raw JSON bytes. Elements larger than `maxElementBytes`
    /// are counted and skipped. A body that is not an array (empty, or an object such as an auth
    /// failure reply) throws `.unsupportedResponse`.
    static func scan(fileURL: URL, maxElementBytes: Int = 512 * 1024,
                     onElement: (Data) throws -> Void = { _ in }) throws -> Result {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var result = Result()
        var started = false
        var finished = false
        var depth = 0
        var inString = false
        var escaped = false
        var element = Data()
        var overflow = false

        while !finished, let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty {
            if Task.isCancelled { throw CancellationError() }
            var emit: [Data] = []
            chunk.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                for byte in raw {
                    if !started {
                        if byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09
                            || byte == 0xEF || byte == 0xBB || byte == 0xBF { continue }
                        if byte == 0x5B { started = true; depth = 1 } else { finished = true; return }
                        continue
                    }
                    if depth >= 2 {
                        if !overflow {
                            if element.count >= maxElementBytes {
                                overflow = true
                                element.removeAll(keepingCapacity: false)
                            } else { element.append(byte) }
                        }
                        if inString {
                            if escaped { escaped = false }
                            else if byte == 0x5C { escaped = true }
                            else if byte == 0x22 { inString = false }
                        } else {
                            switch byte {
                            case 0x22: inString = true
                            case 0x7B, 0x5B: depth += 1
                            case 0x7D, 0x5D:
                                depth -= 1
                                if depth == 1 {
                                    result.elementCount += 1
                                    if overflow { result.oversizedSkipped += 1 } else { emit.append(element) }
                                    element.removeAll(keepingCapacity: true)
                                    overflow = false
                                }
                            default: break
                            }
                        }
                    } else {
                        switch byte {
                        case 0x7B, 0x5B:
                            depth = 2
                            element.removeAll(keepingCapacity: true)
                            element.append(byte)
                            overflow = false
                        case 0x5D:
                            result.complete = true
                            finished = true
                            return
                        default: break
                        }
                    }
                }
            }
            for item in emit { try onElement(item) }
        }
        guard started else { throw IPTVError.unsupportedResponse }
        return result
    }
}
