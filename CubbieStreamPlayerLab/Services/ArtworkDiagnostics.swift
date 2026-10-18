#if DEBUG || ARTWORK_DIAGNOSTICS
import Foundation
import OSLog

/// Console filter: subsystem == "com.cubbiestream.app" AND category == "Artwork".
/// Events keep short process-local asset hashes and truncated media IDs.
/// They never store credentials, tokens, or full server URLs.
enum ArtworkDiagnostics {
    static let didChangeNotification = Notification.Name("KyroArtworkDiagnosticsDidChange")
    private static let logger = Logger(subsystem: "com.cubbiestream.app", category: "Artwork")
    private static let lock = NSLock()
    private static var buffer: [String] = []
    private static let limit = 400

    static var isEnabled: Bool { true }

    static func asset(_ url: URL) -> String {
        String(format: "%08X", UInt(bitPattern: url.hashValue) & 0xFFFF_FFFF)
    }

    /// Truncated media identifier for correlation (first UUID segment when possible).
    static func media(_ id: String) -> String {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "none" }
        if let dash = trimmed.firstIndex(of: "-") {
            return String(trimmed[..<dash])
        }
        return String(trimmed.prefix(8))
    }

    static func kind(_ url: URL) -> String {
        let parts = url.pathComponents
        guard let index = parts.firstIndex(of: "Images"), index + 1 < parts.count else { return "other" }
        return parts[index + 1].lowercased()
    }

    static func milliseconds(since start: TimeInterval) -> Int {
        Int((ProcessInfo.processInfo.systemUptime - start) * 1_000)
    }

    static func record(_ event: String) {
        let stamp = Int(ProcessInfo.processInfo.systemUptime * 1_000)
        let line = "t=\(stamp) \(event)"
        logger.debug("\(line, privacy: .public)")
        lock.lock()
        buffer.append(line)
        if buffer.count > limit {
            buffer.removeFirst(buffer.count - limit)
        }
        lock.unlock()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: didChangeNotification, object: nil)
        }
    }

    static func response(url: URL, http: HTTPURLResponse?, bytes: Int, since start: TimeInterval) {
        let control = http?.value(forHTTPHeaderField: "Cache-Control")?.lowercased() ?? ""
        let maxAge = control.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.hasPrefix("max-age=") }
            .flatMap { Int($0.dropFirst("max-age=".count)) } ?? -1
        record("http asset=\(asset(url)) kind=\(kind(url)) status=\(http?.statusCode ?? 0) bytes=\(bytes) expectedBytes=\(http?.expectedContentLength ?? -1) ms=\(milliseconds(since: start)) noStore=\(control.contains("no-store")) noCache=\(control.contains("no-cache")) private=\(control.contains("private")) maxAge=\(maxAge) hasETag=\(http?.value(forHTTPHeaderField: "ETag") != nil)")
    }

    static func snapshot() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return buffer
    }

    static func exportText() -> String {
        let header = [
            "Kyro artwork diagnostics",
            "build=\(buildLabel)",
            "events=\(snapshot().count)",
            "note=no credentials, tokens, or full URLs",
            "---"
        ]
        return (header + snapshot()).joined(separator: "\n")
    }

    static func clear() {
        lock.lock()
        buffer.removeAll(keepingCapacity: true)
        lock.unlock()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: didChangeNotification, object: nil)
        }
    }

    private static var buildLabel: String {
#if ARTWORK_DIAGNOSTICS
        "artwork-diagnostics"
#elseif DEBUG
        "debug"
#else
        "unknown"
#endif
    }
}
#endif
